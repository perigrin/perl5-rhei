# ABOUTME: Runs a small program in a perl of its own, with or without B::Rhei.
# ABOUTME: Gives what it printed, what it said on STDERR, and its exit status.
package Run;
use v5.44;
use Exporter 'import';
use File::Temp 'tempdir';
our @EXPORT = qw(run_perl types_in);

my $dir = tempdir( CLEANUP => 1 );
my $count = 0;

sub run_perl ( $code, @options ) {
    my $file = "$dir/program.pl";
    open my $fh, '>', $file or die "$file: $!";
    print $fh $code;
    close $fh or die "$file: $!";
    my $said = "$dir/said";
    open my $save, '>&', \*STDERR or die $!;
    open STDERR, '>', $said or die $!;
    open my $out, '-|', $^X, ( map {"-I$_"} @INC ), @options, $file or die $!;
    my $printed = do { local $/; <$out> } // '';
    close $out;
    my $status = $?;
    open STDERR, '>&', $save or die $!;
    open my $in, '<', $said or die $!;
    my $err = do { local $/; <$in> } // '';
    s/\Q$file\E/FILE/g for $printed, $err;
    return ( $printed, $err, $status );
}

1;
