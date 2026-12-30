# ABOUTME: Types in straight lines and branches, and what happens at an op that has no rule.
# ABOUTME: PROBE(...) marks where a type is asked for.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

is_types 'my $x = "007"; PROBE($x); $x = {};' . "\n" . 'PROBE($x);', { 2 => 'Str', 3 => 'HashRef' }, 'an assignment replaces';
is_types 'my $x; PROBE($x);', { 2 => 'Undef' }, 'a new variable is undef';
is_types 'my $x = my $y = 1.5; PROBE($x, $y, "a", undef);', { 2 => 'Num, Num, Str, Undef' }, 'several arguments';
is_types 'my $x = 1; if (@ARGV) { $x = [] } else { $x = "s" }' . "\nPROBE(\$x);", { 3 => 'ArrayRef | Str' }, 'both arms write';
is_types 'my $x = 1; unless (@ARGV) { $x = [] }' . "\nPROBE(\$x);", { 3 => 'ArrayRef | Int' }, 'one arm writes';
is_types 'my $x = 1; if (@ARGV) { $x = "s" } elsif ($x) { $x = {} } else { $x = [] }' . "\nPROBE(\$x);", { 3 => 'ArrayRef | HashRef | Str' }, 'three arms';
is_types 'my $x = 1; my $y = @ARGV ? $x : {}; PROBE($y);', { 2 => 'HashRef | Int' }, 'a choice of two values';
is_types 'my $x = @ARGV ? 1 : @ARGV > 1 ? [] : "s"; my $y = @ARGV ? "s" : @ARGV > 1 ? [] : 1; PROBE($x); $x = {};' . "\nPROBE(\$y);",
    { 2 => 'Str', 3 => 'Str' }, 'a choice of three, where the order does not matter';
is_types 'my $x; $x = [] if @ARGV; my $y = $x || "none"; PROBE($y);', { 2 => 'ArrayRef | Str' }, 'what || leaves';
is_types 'my $x; $x = 1 if @ARGV; my $y = $x // "none"; PROBE($y);', { 2 => 'Str' }, 'a member under another is not shown';
is_types 'my $x; $x = 0 if @ARGV; my $y = $x // []; PROBE($y);', { 2 => 'ArrayRef | Int' }, 'what // leaves';
is_types 'my $x; $x = [] if @ARGV; my $y = $x && 1; PROBE($y);', { 2 => 'Int | Undef' }, 'what && leaves';
is_types 'my $x; $x = [] if @ARGV; $x ||= 1; PROBE($x);' . "\n" . '$x &&= "s"; PROBE($x);', { 2 => 'ArrayRef | Int', 3 => 'Str' }, '||= and &&=';
is_types 'my $x; $x //= {}; PROBE($x);', { 2 => 'HashRef' }, '//=';
is_types 'my $x; $x = [] if @ARGV; if ($x) { PROBE($x) }' . "\nelse { PROBE(\$x) }", { 2 => 'ArrayRef', 3 => 'Undef' }, 'a test tells its arms apart';
is_types 'my $x; $x = [] if @ARGV; if (!$x) { PROBE($x) }' . "\nelse { PROBE(\$x) }", { 2 => 'Undef', 3 => 'ArrayRef' }, 'so does its opposite';
is_types 'my $x = []; if ($x) { PROBE($x) } else {' . "\n" . 'PROBE($x) }', { 2 => 'ArrayRef', 3 => 'None' }, 'an arm that is never reached';
is_types 'my $x = 1; { my $x = []; PROBE($x) }' . "\nPROBE(\$x);", { 2 => 'ArrayRef', 3 => 'Int' }, 'a variable of the same name inside';
is_types 'my $s = sub { 1 }; my $a = [1, 2]; my $h = { a => 1 }; PROBE($s, $a, $h);', { 2 => 'CodeRef, ArrayRef, HashRef' }, 'kinds of reference';
is_types 'our $g; PROBE($g); $g = 1;' . "\nPROBE(\$g, \$@);", { 2 => 'Undef', 3 => 'Int, Scalar' }, 'package variables, and those perl fills';
is_types 'my $x = do { my $y = []; $y }; PROBE($x);', { 2 => 'ArrayRef' }, 'a block that gives a value';

# Each literal, and the type of its value.
is_types "PROBE(42, '42', 1.5, '1.5', '', 'cat', !!1, !!0, undef);", { 2 => 'Int, Int, Num, Num, Str, Str, True, False, Undef' }, 'literals';
is_types "PROBE('007', '3.0', '1e3', ' 3', '+3', '-0', 'Inf', 'NaN', \"3\\n\", '0x10');", { 2 => join ', ', ('Str') x 10 }, 'a string that is not how perl prints a number';
is_types 'PROBE(9**9**9, -sin(9**9**9), 10**300, -3, "-3", 18446744073709551615, "18446744073709551615");', { 2 => 'Inf, NaN, Int, Int, Int, Int, Int' }, 'large and strange numbers';

# Operators
is_types 'my $x = 1; my $y = $x + 1; my $z = $x / 2; PROBE($y, $z);', { 2 => 'Inf | Int, Inf | NaN | Num' }, 'arithmetic';
is_types 'my $x = 1; my $y = 1.5; my $z = $x * $y; PROBE($z, $x < $y, $x <=> $y, $x % 2);', { 2 => 'Inf | NaN | Num, False | True, Int | Undef, Int' }, 'and more of it';
is_types 'my $x = 1; my $s = "a$x"; my $t = $s . $x; $t .= "z"; PROBE($s, $t, $s eq $t, $s cmp $t);', { 2 => 'Str, Str, False | True, Int' }, 'strings';
is_types 'my $x = 1; $x++; my $y = $x--; my $s = "az"; $s++; my $n; my $o = $n++; PROBE($x, $y, $s, $n, $o);', { 2 => 'Int, Int, Str, Int, Int' }, '++ and --';
is_types 'my $x; $x += 1.5; our $g; $g .= "a"; $g = $g . "b" . $x; PROBE($x, $g);', { 2 => 'Inf | NaN | Num, Str' }, 'an operator that writes to its variable';
is_types 'my $x = []; my $y = !$x; my $z = !$y; PROBE($y, $z);', { 2 => 'False, True' }, 'not';
is_types 'my $x = 1; my $y = "$x"; my $z = -$x; PROBE($y);', { 2 => 'Str' }, 'quotes and minus';

# An op without a rule may write, jump or make an alias, so there are no types at all.
gives_up "my \$x = 1; PROBE(\$x);\nmy \$r = setpgrp 0, \$x;", 'no rule for setpgrp at FILE line 3', 'an op without a rule';
is_types "my \$x = 1;\nBEGIN { \$x = [] }\nPROBE(\$x);", { 4 => 'Int' }, 'a BEGIN block that is no use line';
is_types "my \$x = 1;\nINIT { \$x = [] }\nPROBE(\$x);", { 4 => 'Int' }, 'an INIT block';
gives_up "PROBE(1);\nsub f { goto G }", 'no rule for goto at FILE line 3', 'a sub that nothing calls';
is_types 'state $x = 1; PROBE($x);', { 2 => 'Int' }, 'a state variable';
is_types "use constant LIST => [];\nmy \$x = LIST; PROBE(\$x);", { 3 => 'ArrayRef' }, 'a constant that is a reference';
gives_up "PROBE(1);\nformat STDOUT =\n.\n", '.*at FILE line \d+', 'a format';
gives_up "my \$x = 1; my \$y =\n" . '-(' x 3000 . '$x' . ')' x 3000 . ";\n", 'it is nested too deeply at FILE line \d+', 'a program too deep to follow';
gives_up "\$; = 'name';", 'a write to \$; at FILE line 2', 'a write to a variable of perl';

# A `use` line runs code of a module. That code is no part of the program.
is_types "use Carp; use feature 'defer'; no warnings;\nmy \$x = 1; PROBE(\$x);", { 3 => 'Int' }, 'what is in a module does not count';
is_types "use constant FIVE => 5; use constant { A => 'a' };\nPROBE(FIVE, A);", { 3 => 'Int, Str' }, 'constants';

{
    my ( $out, $err ) = run_perl( "use v5.44;\nmy \$x = 1; eval { PROBE(\$x) }; say STDERR 'running'; say 'ran';", '-MDevel::Rhei=PROBE' );
    like $err, qr/PROBE\(Int\).*running/s, 'it runs before the program';
    is( () = $err =~ /PROBE\(/g, 1, 'and once' );
    is $out, "ran\n", 'and then the program runs';
}

is_types <<~'P', { 3 => 'Int, Str', 5 => 'Int, Str, Str' }, 'bits of numbers and of strings';
    my $flags; $flags |= 4; $flags <<= 1; my $name = "9"; { no feature 'bitwise'; $name |= "6" }
    PROBE($flags, $name);
    no feature 'bitwise'; my $n = 1; my $s = "9";
    PROBE($n | 2, $s | "6", $s ^ $s);
    P
gives_up join( "\n", map { my $n = $_; "sub f$n (\$x) { if (\$x == 0) { return 0 } " . join( ' ', map {"elsif (\$x == $_) { return $_ }"} 1 .. 200 ) . ' else { return f' . ( $n + 1 ) . '($x) } }' } 1 .. 150 )
    . "\nsub f151 { 1 } f1(-1);", 'it is nested too deeply at FILE line \d+', 'subs that call one another, with much in each';

done_testing;
