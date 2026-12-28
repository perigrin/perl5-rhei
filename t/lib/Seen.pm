# ABOUTME: Prints the name of each sub that B::Rhei's hook hands over.
# ABOUTME: For t/hook.t.
package Seen;
use v5.44;
use B ();
use B::Rhei ();

my $real = \&B::Rhei::_captured;
no warnings 'redefine';
*B::Rhei::_captured = sub ( $cv, $kind ) {
    my $gv = B::svref_2object($cv)->GV;
    say STDERR "seen: ", $kind eq 'sub' && $gv->can('NAME') ? 'sub:' . $gv->NAME : $kind;
    $real->( $cv, $kind );
};
1;
