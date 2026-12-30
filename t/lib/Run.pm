# ABOUTME: Runs a small program in a perl of its own, with or without Devel::Rhei.
# ABOUTME: Holds each type to the values that perl has at the same line.
package Run;
use v5.44;
use Exporter 'import';
use File::Temp 'tempdir';
use Test2::V0 ();
our @EXPORT = qw(run_perl types_in is_types gives_up finds missing);
our @ARGS;    # for the program
our @SAID;    # what perl said in the runs for missing

our $limit = 30;   # seconds of processor time for a program; it may have 1 GB
our $size = 20_000;  # and write 10 MB, in parts of 512 bytes
our $dir = tempdir( CLEANUP => 1 );

# What the program printed, what it said on STDERR, and its exit status. Its path is shown as FILE.
our $TYPED;    # all that the last types_in said
sub run_perl ( $code, @options ) {
    my $file = "$dir/program.pl";
    open my $fh, '>', $file or die "$file: $!";
    print $fh $code;
    close $fh or die "$file: $!";
    my $said = "$dir/said";
    open my $save, '>&', \*STDERR or die $!;
    open STDERR, '>', $said or die $!;
    local $ENV{PERL_USE_UNSAFE_INC} = 0;    # prove puts a dot into @INC
    local $ENV{PERL5LIB};                 # what is in it is in @INC here, and -I gives it that
    open my $out, q{-|}, qw(sh -c), qq{ulimit -t $limit; ulimit -v 1000000; ulimit -f $size; exec "\$@" </dev/null}, q{sh}, $^X, ( map {"-I$_"} grep { $_ ne q{.} } @INC ), @options, $file, @ARGS or die $!;
    read $out, my $printed, 512 * $size;    # (perl stops at the next print)
    $printed //= '';
    close $out;
    my $status = $?;
    open STDERR, '>&', $save or die $!;
    open my $in, '<', $said or die $!;
    my $err = do { local $/; <$in> } // '';
    s/\Q$file\E/FILE/g for $printed, $err;
    return ( $printed, $err, $status );
}

# The types at each call of PROBE, by line, as { 3 => "Int" }, or a string that says why there are none.
sub types_in ($code) {
    my ( undef, $err ) = run_perl( $code, '-c', '-MDevel::Rhei=PROBE' );
    $TYPED = $err;
    return $err if $err !~ /types OK|^(?:certain|possible): /m || $err =~ /not checked/;
    return { reverse $err =~ m{^PROBE\((.*)\) at FILE line (\d+)\.$}mg };
}

# ($code: with the text of the files that it reads.)
# The values that perl has at a PROBE and the types leave out, in a run with no argument and in one with an argument.
sub missing ( $code, $types, $run = $code ) {
    my @missing;
    @SAID = ();
    for my $args ( [], ['a'] ) {
        local @ARGS = @$args;
        my ( $out, $err ) = run_perl( $run, '-It/lib', '-MReal' );
        next if $err =~ /Out of memory/;    # perl then ends the program at any place, and runs its defer blocks
        push @SAID, $err;
        for ( $err =~ /^(real \d+: .*)\n/mg ) {    # (the last line may be cut)
            my ( $line, $kinds ) = /^real (\d+): (.*)$/;
            # caller gives the line of the `if` for a lone statement in its block, where a warning gives that of the statement
            $line++ while !$types->{$line} && grep { $_ > $line } keys %$types;
            my @types = grep { $_ ne 'None' } split /, /, $types->{$line} // '';     # (None: it gave an empty list there)
            @types = 'None' if !@types;
            @types = join ' ', @types if ( ( split /\n/, $code )[ $line - 1 ] // q{} ) =~ /PROBE\(.*[\@%]\w+,/;    # a list before the last may have any length
            for my $kind ( split /, /, $kinds ) {
                my $type = ( @types > 1 ? shift @types : $types[0] ) // 'None';    # (the last may be a list)
                push @missing, "line $line has $kind and not $type" if !grep { " $type " =~ / \Q$_\E / } split( /\|/, $kind ), 'Scalar';
            }
        }
    }
    return @missing;
}

# The types are these, and perl has no value there that they leave out.
sub is_types ( $code, $want, $name ) {
    my $ctx = Test2::V0::context();
    $code = "use v5.44;\n$code";
    my $got = types_in($code);
    my $ok = Test2::V0::is( $got, $want, $name );
    Test2::V0::is( [ ref $got ? missing( $code, $got ) : () ], [], "$name: perl agrees" );
    $ctx->release;
    return $ok;
}

sub gives_up ( $code, $why, $name ) {
    my $ctx = Test2::V0::context();
    my ( undef, $err, $status ) = run_perl( "use v5.44;\n$code", '-c', '-MDevel::Rhei=PROBE' );
    Test2::V0::like( $err, qr/^FILE types not checked: $why\.$/m, $name );
    Test2::V0::unlike( $err, qr/types OK|PROBE\(|syntax OK/, "$name: and nothing else is said" );
    Test2::V0::is( $status >> 8, 2, "$name: status 2" );
    $ctx->release;
    return;
}

# The findings in a program, without the names of the types.
sub finds ( $code, $want, $name ) {
    my ( undef, $err ) = run_perl( "use v5.44;\n$code", '-c', '-MDevel::Rhei' );
    Test2::V0::is( [ $err =~ /^((?:certain|possible): .*|FILE types not checked: .*)$/mg ], [ split /\n/, $want ], $name );
}

1;
