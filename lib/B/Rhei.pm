# ABOUTME: The front door: takes each sub from the hook, and prints the types at the calls it is asked about.
# ABOUTME: Use it as -MO=Rhei,NAME to check only, or -MB::Rhei=NAME to check and then run.
package B::Rhei;
use v5.44;
use B::Rhei::Optree ();
use XSLoader;

our $VERSION = '0.001';

# The hook in Rhei.xs calls this with each sub, and at last with the main program.
our @captured;
sub _captured ( $cv, $kind ) {
    push @captured, B::Rhei::Optree::copy( $cv, $kind );
    return;
}

# For -MO=Rhei. By the time O.pm calls this, the program has compiled.
sub compile (@names) {
    return sub { };
}

XSLoader::load( __PACKAGE__, $VERSION );

1;

__END__

=encoding utf8

=head1 NAME

B::Rhei - find the types in a program before it runs

=cut
