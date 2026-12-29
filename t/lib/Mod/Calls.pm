# ABOUTME: A module that calls a sub of the program, for t/coerce.t.
# ABOUTME: And one sub with warnings and one without.
package Mod::Calls;
use strict;
sub go    { return main::f(undef) }
sub quiet { return $_[0] + 1 }
use warnings;
sub loud { return $_[0] + 1 }
1;
