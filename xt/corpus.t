# ABOUTME: Holds the module to perl on small programs that other people wrote, in the directories that RHEI_CORPUS gives.
# ABOUTME: It puts a PROBE of each variable after each statement, and runs the program. RHEI_JOBS processes do the work.
use v5.44;
use Test2::V0;
use Cwd 'abs_path';
use File::Find;
use File::Temp 'tempdir';
BEGIN { @INC = map { abs_path($_) // $_ } 't/lib', @INC }
use Run;

my $lib = abs_path('xt/lib');
skip_all 'RHEI_CORPUS gives no directory of programs' if !$ENV{RHEI_CORPUS};
my ( @files, %count );
find( { no_chdir => 1, wanted => sub { push @files, $_ if -f && /\.(?:pl|t)\z/ } }, map { abs_path($_) } split /:/, $ENV{RHEI_CORPUS} );
@files = sort @files;
my $every = $ENV{RHEI_EVERY} // 1;    # only each so many-th of them
@files = @files[ grep { !( $_ % $every ) } keys @files ];

# The program with each statement on a line of its own, and PROBEs after it of the last variables that its text shows so far.
# A `;` in a string cuts it too. That gives another program, but it is the same one for perl and for the module.
my $MOST = 8;    # variables at a place
sub with_probes ($code) {
    my ( @open, @names );
    my @scopes = [];
    my $new = "main::PROBE();\n";
    while ( $code =~ /\G( \\. | \b(?:my|our|state|field)\s*(?:\([^()]*\)|[\$\@%]\w+) | \bsub\b\s*\w*\s*\([^()]*\)(?=\s*\{) | [\$\@%&]?\w+ | [(){}\[\];] | . )/gxs ) {
        my $part = $1;
        $new .= $part;
        if ( $part =~ /^(?:my|our|state|field|sub)\b/ ) {
            for my $name ( $part =~ /[\$\@%]\w+/g ) { push $scopes[-1]->@*, $name if !grep { $_ eq $name } map { @$_ } @scopes }
        }
        elsif ( $part =~ /^[(\[{]$/ ) { push @open, $part; push @scopes, [] if $part eq '{' }
        elsif ( $part =~ /^[)\]}]$/ ) { pop @open; pop @scopes if $part eq '}' && @scopes > 1 }
        elsif ( $part eq ';' && ( $open[-1] // '{' ) eq '{' ) {
            $new .= "\n" . join '', map {"main::PROBE($_);\n"} grep { defined } ( map { @$_ } @scopes )[ -$MOST .. -1 ], '$_', '';
        }
    }
    return $new;
}

# The certain lines that perl got to in both ways, and said nothing at. LOOK: a test on that line may be the cause.
sub unsaid ( $code, $typed ) {
    my @unsaid;
    while ( $typed =~ /^certain: (?!Reference)(.*) at FILE line (\d+)\.$/mg ) {
        my ( $what, $line ) = ( $1, $2 );
        next if $what =~ /^(?:Use|Arg|Odd)/ && $code =~ /__WARN__/;    # which then goes to the program
        my $start = $what =~ /^(Use of uninitialized value|Argument|Can't call method)/ ? $1 : $what;
        for my $said (@Run::SAID) {
            next if $said !~ /^real @{[ $line - 1 ]}:/m;
            next if $said =~ /^(Undefined subroutine \S+ called at FILE line $line\.)$/m && $typed =~ /^possible: \Q$1\E$/m;    # and so it came no further
            push @unsaid, ( ( split /\n/, $code )[ $line - 1 ] =~ /\?|&&|\|\||\/\/|\b(?:and|or|if|unless|for)\b/ ? 'LOOK' : 'WRONG' ) . ": line $line: certain, but perl does not say: $what" if $said !~ /^\Q$start\E.* at FILE line $line\b/m;
        }
    }
    return @unsaid;
}

sub result_of ($file) {
    open my $in, '<', $file or die "$file: $!";
    my $code  = do { local $/; <$in> };
    return 'has lines of its own' if $code =~ /^#\s*line\b/m;
    my $types = length $code > 50_000 ? '' : types_in( with_probes($code) );
    if ( !ref $types && $types !~ /not checked/ ) {    # not a program that can have them everywhere
        $types = types_in( $code =~ s/(?=^__(?:END|DATA)__$)|\z/\n;main::PROBE(\$_);\n/mr );
        return "types not checked: $1" if !ref $types && $types =~ /types not checked: (.*?)(?: at FILE.*)?\.$/m;
        if ( !ref $types ) {
            my ( undef, $said ) = run_perl( $code =~ s/(?=^__(?:END|DATA)__$)|\z/\n;main::PROBE(\$_);\n/mr, '-c' );
            return $said =~ /syntax OK$/ ? "WRONG: no answer: $types" : 'does not compile';
        }
        $code =~ s/(?=^__(?:END|DATA)__$)|\z/\n;main::PROBE(\$_);\n/m;
    }
    elsif ( !ref $types ) { return "types not checked: " . ( $types =~ /types not checked: (.*?)(?: at FILE.*)?\.$/m )[0] }
    else                  { $code = with_probes($code) }
    my $typed = $Run::TYPED;
    # (one line may be read as more than one sub: its types join)
    my %all;
    while ( $typed =~ m{^PROBE\((.*)\) at FILE line (\d+)\.$}mg ) { $all{$2} = exists $all{$2} ? "$all{$2} | $1" : $1 }
    local $Run::limit = 5;     # (some never end)
    local $Run::size  = 1_000;
    local @ENV{qw(PERL5OPT RHEI_SAY_ALL)} = ( '-W', 1 );    # (-W: with the warnings that the program does not ask for)
    my @wrong = ( ( map {"WRONG: $_"} missing( $code, \%all ) ), unsaid( $code, $typed ) );
    return ( sort { $b cmp $a } @wrong )[0] if @wrong;
    return $typed =~ /^(?:certain|possible): /m ? 'findings' : 'types OK';
}

my $jobs = $ENV{RHEI_JOBS} // 4;
my $dir  = tempdir( CLEANUP => 1 );
for my $job ( 1 .. $jobs ) {
    next if fork // die "fork: $!";
    $Run::dir = "$dir/$job";
    mkdir $_ or die $! for $Run::dir, "$dir/in$job";
    chdir "$dir/in$job" or die $!;    # some of them write files
    unshift @INC, $lib;               # with a Test::More that the module can read
    open my $out, '>', "$dir/said$job" or die $!;
    $out->autoflush;
    for my $n ( grep { $_ % $jobs == $job - 1 } keys @files ) { say $out join "\t", $files[$n], result_of( $files[$n] ) =~ s/\n/ /gr }
    close $out or die $!;
    require POSIX;
    POSIX::_exit(0);
}
1 while wait() > 0;

my $done = 0;
for my $job ( 1 .. $jobs ) {
    open my $in, '<', "$dir/said$job" or die $!;
    while ( my $line = <$in> ) {
        chomp $line;
        my ( $file, $result ) = split /\t/, $line, 2;
        $done++;
        if ( $result =~ /^WRONG/ ) { fail("$file: $result"); $result = 'wrong' }
        if ( $result =~ /^LOOK/ ) { diag "$file: $result"; $result = 'to look at' }
        $count{$result}++;
    }
}
is $done, scalar @files, 'each program has a result';
diag "$count{$_} $_" for sort { $count{$b} <=> $count{$a} || $a cmp $b } keys %count;
done_testing;
