# ABOUTME: The front door: takes each sub from the hook, and prints the types at the calls it is asked about.
# ABOUTME: Use it as -MO=Rhei,NAME to check only, or -MB::Rhei=NAME to check and then run.
package B::Rhei;
use v5.44;
use B::Rhei::Flow;
use B::Rhei::Optree;
use XSLoader;

our $VERSION = '0.001';

my @names;     # from -MB::Rhei=NAME
my $is_asked;
our @captured;

sub import ( $class, @asked ) {
    @names    = @asked;
    $is_asked = 1 if @asked;
    return;
}

# The hook in Rhei.xs calls this with each sub, and at last with the main program.
sub _captured ( $cv, $kind ) {
    push @captured, B::Rhei::Optree::copy( $cv, $kind );
    report(@names) if $kind eq 'main' && $is_asked;
    return;
}

# For -MO=Rhei. By the time O.pm calls this, the program has compiled.
sub compile (@asked) {
    return sub { report(@asked) };
}

sub report (@asked) {
    my $flow = B::Rhei::Flow->new( subs => \@captured, names => \@asked )->run;
    my $file = $flow->file;
    say STDERR "$file not checked: " . $flow->gave_up if defined $flow->gave_up;
    return if defined $flow->gave_up;
    for my $probe ( $flow->probes ) {
        my ( $line, @types ) = @$probe;
        say STDERR "$file line $line: ", join( '/', @asked ), '(', join( ', ', @types ), ')';
    }
    return;
}

XSLoader::load( __PACKAGE__, $VERSION );

1;

__END__

=encoding utf8

=head1 NAME

B::Rhei - find the types in a program before it runs

=cut
