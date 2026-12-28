# ABOUTME: Types that a call gives, and what a call may write; local; and list assignment.
# ABOUTME: PROBE(...) marks where a type is asked for.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

is_types 'sub f { return [] if @ARGV; 1 } my $x = f(); PROBE($x);', { 2 => 'ArrayRef | Int' }, 'what a sub gives';
is_types 'sub f { return (1, [], undef) } my ($x, $y, $z, $w) = f(); my $last = f(); PROBE($x, $y, $z, $w, $last);', { 2 => 'Int, ArrayRef, Undef, Undef, Undef' }, 'a list, and its last value';
is_types 'sub f { return @ARGV } my ($x) = f(); my $n = f(); PROBE($x, $n);', { 2 => 'Str | Undef, Int' }, 'the arguments, and their count';
is_types 'sub f { return @ARGV ? (1, []) : () } my ($x, $y) = (f(), {}); PROBE($x, $y);', { 2 => 'HashRef | Int, ArrayRef | HashRef | Undef' }, 'a list of unknown length moves what follows';
is_types 'sub f { if (@ARGV) { [] } } my $x = f(); PROBE($x);', { 2 => 'ArrayRef | Int' }, 'a sub that ends in an if gives the test';
is_types 'sub f { return @ARGV ? undef : 1 } if ((my ($x) = f())) { PROBE($x) }', { 2 => 'Int | Undef' }, 'a list assignment as a test';
is_types 'my ($x, $y); my ($z) = (($x, $y, $x) = ("w", 1)); PROBE($z);', { 2 => 'Undef' }, 'a list assignment gives its variables, as they are at the end';
is_types 'my ($x, $y); my ($z) = ((($x, $y) = ("w", 1)), $x = {}); PROBE($z);', { 2 => 'HashRef | Str' }, 'and a later write to one is seen';
is_types 'g(); my $y; PROBE($y); sub g { $y = "s" }', { 2 => 'Str | Undef' }, 'a my leaves what a sub wrote before it ran';
is_types 'sub f { my $y; sub g { $y = "s" } PROBE($y) } g(); f();', { 2 => 'Str | Undef' }, 'and so in a sub';
is_types 'my $x = 1; PROBE($x, $x = "s");', { 2 => 'Str, Str' }, 'an argument is the variable, read when the call begins';
is_types "sub f { return ('a', 1) }\nPROBE(f());\nPROBE(\@ARGV);", { 3 => 'Str', 4 => 'Str' }, 'an argument that is a list has the types of all its items';
is_types 'use integer; my $x = 9**9**9; my $y = -$x; PROBE($y);', { 2 => 'Int' }, 'a minus gives a whole number under use integer';
gives_up 'sub f { 1 } INIT { main->f }', 'an INIT block at FILE line 2', 'a block that runs after the answer';
gives_up 'my $x; sub f { $x = "s" } BEGIN { main->f } PROBE($x);', 'a BEGIN block at FILE line 2', 'a BEGIN block that calls the program';
gives_up 'my $x; sub Foo::import { $x = "s" } use Carp; PROBE($x);', 'a sub named import, which a `use` line may call at FILE line 2', 'a sub that a use line may call';
gives_up 'use English; $_ = 1; $English::ARG = "s"; PROBE($_);', '\$English::ARG, which has another name too at FILE line 2', 'one variable with two names';
is_types 'sub f { } my $x = f(); my ($y) = f(); PROBE($x, $y);', { 2 => 'Undef, Undef' }, 'an empty sub';

is_types 'my $x = 1; sub f { $x = [] if @ARGV } f(); PROBE($x);', { 2 => 'ArrayRef | Int' }, 'a call may write a captured variable';
is_types 'our $g = 1; sub f { h() } sub h { $g = {} } f();' . "\nPROBE(\$g);", { 3 => 'HashRef | Int' }, 'and so may a sub that it calls';
is_types 'my $x = 1; sub f { PROBE($x) } $x = []; f();', { 2 => 'ArrayRef | Int | Undef' }, 'a sub sees all that a variable may hold';
is_types 'my $x = 1; my $y = 1; sub f { $x = [] } f(); PROBE($y);', { 2 => 'Int' }, 'a variable that no other sub names is safe';
is_types 'my $n = 0; sub f { $n++; if ($n < 3) { return f() } return [] } my $x = f(); PROBE($x);', { 2 => 'ArrayRef' }, 'a sub that calls itself';
is_types 'my $n = 0; sub f { $n++; $n > 3 ? 1 : h() } sub h { $n++; $n > 3 ? "s" : f() } my $x = f(); PROBE($x);', { 2 => 'Str' }, 'two subs that call each other';
is_types 'sub f { my $y = 1; if (@ARGV) { $y = [] } $y } sub h { my $y = f(); PROBE($y) } h();', { 2 => 'ArrayRef | Int' }, 'a name that two subs have';
is_types 'my $x = 1; sub f { $x = []; die "a\n" } eval { f(); $x = "never" };' . "\nPROBE(\$x);", { 3 => 'ArrayRef | Int' }, 'a call that writes and dies';
is_types 'my $x = 1; sub f { die "a\n" } eval { $x = f();' . "\nPROBE(\$x) };\nPROBE(\$x);", { 3 => 'None', 4 => 'Int' }, 'a call that never comes back';
is_types 'my $x = 1; sub f { return 1 } f($x); PROBE($x);', { 2 => 'Int' }, 'a variable passed to a sub that does not look';
is_types 'my $x = 1; my $f = sub { $x = [] }; PROBE($x);', { 2 => 'Int' }, 'a sub that is made and not called';

is_types 'our $g = 1; sub f { PROBE($g) } { local $g = []; f() } f();' . "\nPROBE(\$g);", { 2 => 'ArrayRef | Int | Undef', 3 => 'Int' }, 'local is seen in calls, and undone';
is_types 'our $g = 1; for my $i (1) { local $g; PROBE($g); $g = {}; last }' . "\nPROBE(\$g);", { 2 => 'Undef', 3 => 'Int' }, 'local without a value';
is_types 'our $g = 1; { local $g = $g; $g .= "a"; }' . "\nPROBE(\$g);", { 3 => 'Int' }, 'local of its own old value';
is_types 'our $g = 1; sub f { local $g = []; return $g } my $x = f(); PROBE($x);', { 2 => 'ArrayRef' }, 'a value is read before local is undone';

is_types 'my ($x, undef, $y) = (1, 2, []); PROBE($x, $y);', { 2 => 'Int, ArrayRef' }, 'a place that is left out';
is_types 'my ($x, $y) = (1, []); ($x, $y) = ($y, $x); PROBE($x, $y);', { 2 => 'ArrayRef, Int' }, 'a swap';
is_types 'my $x = 1; my ($a, $b) = ($x, $x = {}); PROBE($a, $b);', { 2 => 'HashRef, HashRef' }, 'a variable is read when the list is used';
is_types 'my $x = 1; my ($a) = (($x || 2), $x = []); PROBE($a);', { 2 => 'ArrayRef | Int' }, 'also one that || gives';
is_types 'my $x = 1; my ($a) = (($x || 2), $x = @ARGV ? 1 : undef); PROBE($a);', { 2 => 'Int | Undef' }, 'and with a type that it could have had before';
is_types 'my $x = 1; my $y = $x . do { $x = "s"; "" }; PROBE($y);', { 2 => 'Str' }, 'an operator reads late too';
is_types 'our $g = 1; my ($a) = ($g, local $g = []); PROBE($a);', { 2 => 'ArrayRef | Int | Undef' }, 'a value that local hides before it is read';
is_types 'our $g = 1; my ($a) = ($g, $g = {}, local $g = []); PROBE($a);', { 2 => 'ArrayRef | HashRef | Int | Undef' }, 'and that is written before that';
is_types 'my $n = (my ($x, $y) = (1, 2, 3)); PROBE($n);', { 2 => 'Int' }, 'the count of a list assignment';
is_types 'my ($a, $b, $c, $d, $e, $f, $g, $h, $i, $j) = (1, 1, 1, 1, 1, 1, 1, 1, [], "s"); PROBE($h, $i, $j);', { 2 => 'Int, ArrayRef | Str | Undef, ArrayRef | Str | Undef' }, 'positions after the eighth';

gives_up "sub f { my \$x = shift } f(1);", 'no rule for shift at FILE line 2', 'a sub that reads its arguments';
gives_up "use List::Util 'max';\nmy \$x = max(1, 2);", 'a call of List::Util::max, .* at FILE line 3', 'a sub of a module';
gives_up "my \$f = sub { 1 };\n\$f->();", 'a call of .* at FILE line 3', 'a call through a variable';
gives_up "nope();", 'a call of main::nope, .* at FILE line 2', 'a sub that is not there';
gives_up "our \$g = 1; local \$g = 2 if \@ARGV;", '.*local.* at FILE line \d+', 'a local that may not happen';
gives_up "local \$, = 1;", 'local \$, at FILE line 2', 'local of a variable of perl';

done_testing;
