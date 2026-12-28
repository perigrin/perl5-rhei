# ABOUTME: Types in straight lines and branches, and what happens at an op that has no rule.
# ABOUTME: PROBE(...) marks where a type is asked for.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

sub is_types ( $code, $want, $name ) { is types_in("use v5.44;\n$code"), $want, $name }

is_types 'my $x = "007"; PROBE($x); $x = {};' . "\n" . 'PROBE($x);', { 2 => 'Str', 3 => 'HashRef' }, 'an assignment replaces';
is_types 'my $x; PROBE($x);', { 2 => 'Undef' }, 'a new variable is undef';
is_types 'my $x = my $y = 1.5; PROBE($x, $y, "a", undef);', { 2 => 'Num, Num, Str, Undef' }, 'several arguments';
is_types 'my $x = 1; if (@ARGV) { $x = [] } else { $x = "s" }' . "\nPROBE(\$x);", { 3 => 'ArrayRef | Str' }, 'both arms write';
is_types 'my $x = 1; unless (@ARGV) { $x = [] }' . "\nPROBE(\$x);", { 3 => 'ArrayRef | Int' }, 'one arm writes';
is_types 'my $x = 1; my $y = @ARGV ? $x : {}; PROBE($y);', { 2 => 'HashRef | Int' }, 'a choice of two values';
is_types 'my $x; $x = 1 if @ARGV; my $y = $x || "none"; PROBE($y);', { 2 => 'Str' }, 'what || leaves';
is_types 'my $x; $x = [] if @ARGV; if ($x) { PROBE($x) }' . "\nelse { PROBE(\$x) }", { 2 => 'ArrayRef', 3 => 'Undef' }, 'a test tells its arms apart';
is_types 'my $x = []; if ($x) { PROBE($x) } else {' . "\n" . 'PROBE($x) }', { 2 => 'ArrayRef', 3 => 'None' }, 'an arm that is never reached';
is_types 'my $x = 1; { my $x = []; PROBE($x) }' . "\nPROBE(\$x);", { 2 => 'ArrayRef', 3 => 'Int' }, 'a variable of the same name inside';
is_types 'my $x = 1; my ($first) = (($x || 2), $x = []); PROBE($first);', { 2 => 'ArrayRef | Int' }, 'a write after a choice was made joins it';
is_types 'my $s = sub { 1 }; my $a = [1, 2]; my $h = { a => 1 }; PROBE($s, $a, $h);', { 2 => 'CodeRef, ArrayRef, HashRef' }, 'kinds of reference';
is_types 'our $g; PROBE($g); $g = 1;' . "\nPROBE(\$g, \$@);", { 2 => 'Int | Undef', 3 => 'Int, Scalar' }, 'package variables, and those perl fills';

# An op without a rule may do anything, so it is an op without a rule for the whole program.
like types_in("use v5.44;\nmy \$x = 1; PROBE(\$x);\nmy \$r = \\\$x;"), qr/^FILE not checked: line 3: no rule for \w+\n/m, 'an op without a rule gives up, and is named';
like types_in("use v5.44;\nmy \$x = 1; PROBE(\$x);\n\$x = [] while rand() > .5;"), qr/not checked: line 3/, 'a loop without a block is not taken for an if';
like types_in("use v5.44;\nmy \$x = 1; BEGIN { \$x = [] }\nPROBE(\$x);"), qr/not checked: line 2: a BEGIN block/, 'a BEGIN block that is no use';
like types_in("use v5.44;\nsub f { goto &g } PROBE(1);"), qr/not checked: line 2/, 'a sub that nothing calls is read too';
like types_in("use v5.44;\nstate \$x = 1; PROBE(\$x);"), qr/not checked/, 'a state variable';
like types_in("use v5.44;\nuse constant LIST => [];\nmy \$x = LIST; PROBE(\$x);"), qr/not checked: line 3/, 'a constant that is a reference';
is_types "use feature 'defer'; no warnings;\nmy \$x = 1; PROBE(\$x);", { 3 => 'Int' }, 'what is in a module does not count';

{
    my ( $out, $err ) = run_perl( "use v5.44;\nmy \$x = 1; eval { PROBE(\$x) }; say STDERR 'running'; say 'ran';", '-MB::Rhei=PROBE' );
    like $err, qr/PROBE\(Int\).*running/s, 'it runs before the program';
    is( () = $err =~ /PROBE/g, 1, 'and once' );
    is $out, "ran\n", 'and then the program runs';
}

done_testing;
