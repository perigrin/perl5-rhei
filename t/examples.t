# ABOUTME: Runs each example of the README and the POD: the programs that `cat -n` shows, and the commands after them.
# ABOUTME: The output must be what is written there.
use v5.44;
use Test2::V0;
use File::Temp 'tempdir';
use Cwd 'getcwd';

my $home = getcwd();
my $dir  = tempdir( CLEANUP => 1 );
my $lib  = "$^X -I$home/blib/lib -I$home/blib/arch";

for my $doc (qw(README.md lib/Devel/Rhei.pm)) {
    open my $fh, '<:utf8', $doc or die "$doc: $!";
    my ( @runs, $to, $file );
    while (<$fh>) {
        if    (/^    \$ cat -n (\S+)$/) { $file = $1; open $to, '>', "$dir/$file" or die $! }
        elsif (/^    \$ (.*)$/)         { undef $to; push @runs, [ $1, '' ] }
        elsif ( $to && /^ +\d+(?:  (.*))?$/ ) { print $to $1 // '', "\n" }
        elsif ( /^    (.*)$/ && @runs && !$to && !$runs[-1][2] ) { $runs[-1][1] .= "$1\n" }
        elsif (@runs) { $runs[-1][2] = 1 }
    }
    ok scalar(@runs), "$doc has examples";
    for (@runs) {
        my ( $command, $want ) = @$_;
        my $real = $command =~ s/^perl /$lib /r;
        is scalar(`cd $dir && $real 2>&1 </dev/null`), $want, "$doc: $command";
    }
}

done_testing;
