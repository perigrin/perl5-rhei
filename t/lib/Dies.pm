# ABOUTME: Makes B::Rhei's callback leave a mess and die.
# ABOUTME: For t/hook.t: the program must not notice.
package Dies;
use v5.44;
use B::Rhei ();

no warnings 'redefine';
*B::Rhei::_captured = sub { $! = 2; $@ = 'mess'; eval { die 'inner' }; die 'outer' };
1;
