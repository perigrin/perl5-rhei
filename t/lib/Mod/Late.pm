# ABOUTME: A module with blocks that perl runs after it has compiled the program.
# ABOUTME: For t/called.t.
package Mod::Late;
use v5.44;
our ( $x, $y );
CHECK { $x = [] }
INIT  { $y = {} }
1;
