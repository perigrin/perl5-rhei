# ABOUTME: Checks each module and each script that comes with perl, and counts the results and what cannot be read.
# ABOUTME: It takes some minutes. RHEI_ALL says each cause of each script, and each finding.
use v5.44;
use Test2::V0;
use Config;
use File::Find;
use File::Temp;
no warnings 'once';

my ( $lib, $bin ) = @Config{qw(privlibexp installscript)};
my @modules;
find( { no_chdir => 1, wanted => sub { push @modules, $_ if /\.pm\z/ && !m{/unicore/} } }, $lib );
my @scripts = grep { -f && is_perl($_) } glob "$bin/*";
skip_all 'the modules and scripts of this perl are not here' if !@modules || !@scripts;

# Some start with a line that is read by a shell.
sub is_perl ($file) {
    open my $in, '<', $file or return;
    my $start = join '', grep defined, map { scalar <$in> } 1 .. 5;
    return $start =~ /\A#!.*perl|^\s*eval 'exec .*perl/m;
}

# What the module says about each file, from four processes at a time.
sub answers ( $options, @files ) {
    my $dir = File::Temp->newdir;
    my %running;
    for my $i ( keys @files ) {
        delete $running{ wait() } if keys %running == 4;
        my $pid = fork // die "fork: $!";
        if ( !$pid ) {
            open STDOUT, '>', "$dir/$i" or die $!;
            open STDERR, '>&', \*STDOUT or die $!;
            open STDIN, '<', '/dev/null' or die $!;
            $ENV{PERL_HASH_SEED} = 0;    # so that the first cause is always the same one
            alarm( $options ? 1500 : 300 );
            exec $^X, ( map {"-I$_"} grep { !ref } @INC ), "-MDevel::Rhei$options", '-c', $files[$i];
        }
        $running{$pid} = $i;
    }
    1 while wait() > 0;
    my %said;
    for my $i ( keys @files ) {
        open my $in, '<', "$dir/$i" or die $!;
        $said{ $files[$i] } = do { local $/; <$in> } // '';
    }
    return \%said;
}

# The same cause in all files, without its place.
sub kind ($cause) {
    return $cause =~ s/ at \S+ line \d+\z//r =~ s/, which cannot be read: .*/, which cannot be read/r =~ s/^\S+, (?=which|a var)/a thing, /r =~ s/(a call of|an object of) (?!Time::HiRes|mro)[\w:]+/$1 .../r;
}

for ( [ modules => @modules ], [ scripts => @scripts ] ) {
    my ( $what, @files ) = @$_;
    my %count = ( OK => 0, findings => 0, 'not checked' => 0, 'does not compile' => 0 );
    my ( %first, %in );
    my $said = answers( '', @files );
    my @unread;
    for my $file (@files) {
        my $err    = $said->{$file};
        my $result = $err =~ /^\Q$file\E types OK$/m ? 'OK' : $err =~ /^\Q$file\E types not checked: (.*)\.$/m ? 'not checked' : $err =~ /^(?:certain|possible): /m ? 'findings' : 'does not compile';
        $count{$result}++;
        if ( $result eq 'not checked' ) { $first{ kind($1) }++; push @unread, $file }
        elsif ( $result eq 'does not compile' ) {
            my $alone = `$^X -c $file 2>&1 </dev/null`;
            ok $alone !~ /syntax OK$/, "$file: perl itself does not compile it" or diag $err;
        }
        elsif ( $ENV{RHEI_ALL} ) { diag "$1" =~ s/\Q$lib\E\///gr while $err =~ /^((?:certain|possible): .*)$/mg }
    }
    diag "$what: ", join ', ', map {"$count{$_} $_"} sort keys %count;
    diag "  $first{$_} first: $_" for sort { $first{$b} <=> $first{$a} || $a cmp $b } keys %first;

    next if $what ne 'scripts';    # all the causes of the modules take too long
    my $all = answers( '=-causes', @unread );
    for my $file (@unread) {
        my %seen = map { kind($_) => 1 } $all->{$file} =~ /^\Q$file\E types not checked: (.*)\.$/mg;
        ok %seen, "$file: all its causes" or diag $all->{$file};
        $in{$_}++ for keys %seen;
        diag "  $file: ", join '; ', sort keys %seen if $ENV{RHEI_ALL};
    }
    diag "  $in{$_} have: $_" for sort { $in{$b} <=> $in{$a} || $a cmp $b } keys %in;
}

done_testing;
