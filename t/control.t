# ABOUTME: Types around loops, and on each way out of a block, a loop, an eval and a sub.
# ABOUTME: PROBE(...) marks where a type is asked for.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

is_types <<~'P', { 3 => 'Str', 4 => 'Str' }, 'a loop with a test';
    my $x = 1; my $n = 0;
    while ($n < 2) { PROBE($x); $x = "s"; $n++ }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'ArrayRef | Undef', 4 => 'ArrayRef | Undef' }, 'a write that only a later turn sees';
    my ($x, $y); my $n = 0;
    until ($n == 3) { if ($n == 0) { PROBE($y) } $y = $x; $x = []; $n++ }
    PROBE($y);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Int' }, 'a loop with three parts';
    my $last;
    for (my $i = 0; $i < 3; $i = 7) { PROBE($i); $last = $i }
    $last //= 1; PROBE($last);
    P
is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Undef' }, 'a foreach over a list, and its variable after it';
    our $g;
    for $g (1, 'a', undef) { PROBE($g) }
    PROBE($g);
    P
is_types <<~'P', { 2 => 'Int', 3 => 'Str' }, 'a range, and the arguments';
    for my $i (1 .. 3) { PROBE($i) }
    for (@ARGV, 'a') { PROBE($_) }
    P
is_types <<~'P', { 3 => 'Str', 4 => 'Str | Undef' }, 'a foreach over the arguments alone';
    my $x;
    for my $i (@ARGV) { PROBE($i); $x = $i }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Undef', 5 => 'Undef', 7 => 'Undef', 8 => 'Int | Undef' }, 'a foreach gives its variable back however it is left';
    my $x; eval { for $x (1, 2) { die "z" } };
    PROBE($x);
    O: for my $i (1, 2) { for $x (1, 2) { next O } }
    PROBE($x);
    our $y; O: { for $y (1, 2) { last O } }
    PROBE($y);
    sub f { for $y (1, 2) { return } } f(); PROBE($y);
    P
is_types <<~'P', { 3 => 'Int' }, 'and not before the continue block';
    my $x; for $x (1, 2) { next if @ARGV; my $z = 1 } continue {
    PROBE($x) }
    P
is_types 'my $x = []; eval { for my $i (1 .. 1e30) { last } $x = 1; }; PROBE($x);', { 2 => 'ArrayRef | Int' }, 'a range may die';
is_types 'use warnings FATAL => "all"; my $u; eval { exit $u }; PROBE(1);', { 2 => 'Int' }, 'a warning at an exit may die';
is_types 'use warnings FATAL => "all"; for my $i (1) { eval { last }; PROBE(1) }', { 2 => 'Int' }, 'and at a last that leaves an eval';
gives_up "use feature 'defer'; no warnings; my \$x = 1; my \$y; {" . 'defer { $y = $x + 1 }' x 6000 . '}',
    'it takes too much memory to read at FILE line 2', 'thousands of defer blocks';
is_types <<~'P', { 4 => 'Inf | Int | NaN' }, 'a product stays whole';
    my $x = 1; my $n = 0;
    while ($n++ < 3) { $x *= 2 }
    PROBE($x);
    P
is_types <<~'P', { 5 => 'ArrayRef | Int' }, 'last with a label leaves the outer loop';
    my $x = 1;
    OUTER: while (1) { while (1) { if (@ARGV) { last OUTER } $x = []; last OUTER } $x = "never" }

    PROBE($x);
    P
is_types <<~'P', { 3 => 'HashRef | Int', 4 => 'HashRef | Int' }, 'next goes to the continue block';
    my $x = 1; my $n = 0;
    while ($n < 2) { PROBE($x); $x = []; next; $x = "never" } continue { $n++; $x = {} }
    PROBE($x);
    P
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'next with a label';
    my $x = 1; my $n = 0;
    A: while ($n++ < 2) { for my $i (1, 2) { $x = []; next A } $x = "never" }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'redo in a bare block';
    my $x = 1;
    { PROBE($x); if ($x == 1) { $x = []; redo } }
    P
is_types <<~'P', { 3 => 'ArrayRef' }, 'last in a bare block';
    my $x = 1; { $x = []; last; $x = "never" }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int' }, 'a loop after its statement';
    my $x = 0; $x++ while $x < 3;
    PROBE($x);
    P
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'a do block before its test';
    my $x = 1; my $n = 0;
    do { $x = [] if @ARGV } while ($n++ < 2);
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Str' }, 'a loop that returns';
    sub f { for my $i (@ARGV) { return "s" } return }
    PROBE(scalar f());
    PROBE(f() // "t");
    P

is_types <<~'P', { 3 => 'ArrayRef | HashRef | Int' }, 'an eval that dies half way';
    my $x = 1; eval { die "a\n" if @ARGV; $x = []; my $n = @ARGV; die "b\n" if $n; $x = {}; 1 };
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int | Undef', 4 => 'Undef' }, 'what an eval gives';
    my $x = eval { die "a\n" if @ARGV; 1 }; my $y = eval { die "b\n" };
    PROBE($x);
    PROBE($y);
    P
is_types <<~'P', { 3 => 'Int, ArrayRef' }, 'an eval inside an eval';
    my ($x, $y) = (1, 1); eval { eval { $y = []; die "a\n" }; die "b\n"; $x = "never" };
    PROBE($x, $y);
    P
is_types <<~'P', { 3 => 'ArrayRef' }, 'last out of an eval';
    my $x = 1; for my $i (1, 2) { no warnings; eval { $x = []; last }; }
    PROBE($x);
    P
is_types <<~'P', { 4 => 'ArrayRef', 5 => 'HashRef' }, 'defer runs at the end, and on the way out';
    use feature 'defer'; no warnings;
    my $x = 1; my $y = 1; { defer { $x = [] } } for my $i (1) { defer { $y = {} } last }
    PROBE($x);
    $y = {} if !$y; PROBE($y);
    P
is_types <<~'P', { 4 => 'Str' }, 'defer blocks run in the opposite order';
    use feature 'defer'; no warnings;
    my $x = 1; { defer { $x = "last" } defer { $x = [] } }
    PROBE($x);
    P

is_types <<~'P', { 4 => 'Int', 5 => 'HashRef | Int' }, 'defer runs when a sub dies too';
    use feature 'defer'; no warnings;
    my $x = 1;
    sub f { my $y = 1; defer { PROBE($y); $x = {} } die "a\n" } eval { f() };
    PROBE($x);
    P
gives_up "use feature 'defer'; no warnings;\nmy \$x = 1;\nif (\$x) { defer { 1 } }",
    'a defer block that perl runs after the block it is in at FILE line 4', 'perl has no scope for such a block, and runs it late';
{
    my $body = 'f(); f(); f(); f();';
    $body = "{ my \$n = 1; defer { $body } f(); f(); f(); f(); }" for 1 .. 12;
    gives_up "use feature 'defer'; no warnings;\nsub f { die if \@ARGV }\n$body",
        'it takes too much memory to read at FILE line 4', 'a program that would take hours ends soon';
}
gives_up "use feature 'defer'; no warnings;\n{ defer { 1 } exit }", 'exit in a program with a defer block at FILE line 3', 'exit runs defer blocks everywhere';
gives_up "sub f { last } for my \$i (1) { f() }", 'last leaves the sub at FILE line 2', 'last out of a sub';
gives_up "my \$l = 'A';\nA: for my \$i (1) { last \$l }", 'no rule for last with a name that is computed at FILE line 3', 'a label that is computed';
gives_up "my \$x = 1;\nfor (\$x) { \$_ = [] }", 'a foreach over variables at FILE line 3', 'a foreach that makes an alias';
gives_up "for my \$x (1) {\n\$x = [] }", 'a write to \$x, .* foreach at FILE line 3', 'a write to the variable of a foreach';
gives_up "for my (\$x, \$y) (1, 2) { }", 'a foreach with several variables at FILE line 2', 'two variables';

done_testing;
