# ABOUTME: Signatures and @_: what each parameter gets, defaults, slurpy and named ones, and the aliases that @_ makes.
# ABOUTME: And calls with too few or too many arguments.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

is_types <<~'P', { 2 => 'Int, ArrayRef' }, 'two parameters';
    sub f ($x, $y) { PROBE($x, $y) } f(1, []);
    P

is_types <<~'P', { 3 => 'Int, Int', 4 => 'Str, Int' }, 'a parameter is a copy';
    my $v = 1;
    sub f ($x) { PROBE($x, $v); $x = "a";
    PROBE($x, $_[0]) } f($v); $v = 2;
    P

is_types <<~'P', { 2 => 'Int, Str', 3 => 'Int' }, 'a default runs where there is no argument';
    sub f ($x, $y = "a") { PROBE($x, $y) } f(1);
    sub g ($x = 1) { PROBE($x) } g();
    P

is_types <<~'P', { 3 => 'Int, ArrayRef', 5 => 'ArrayRef | Str' }, 'and not where there is one';
    our $ran = 1;
    sub f ($x, $y = ($ran = "no")) { PROBE($ran, $y) } f(1, []);
    sub g ($x = "a") {
    PROBE($x) } g(@ARGV ? [] : ()) ; g([]);
    P

is_types <<~'P', { 2 => 'Int, Int', 3 => 'Int, ArrayRef' }, 'a default may use the ones before it';
    sub f ($x, $y = $x) { PROBE($x, $y) } f(1);
    sub g ($x, $y = do { $x = 2; [] }) { PROBE($x, $y) } g("a");
    P

is_types <<~'P', { 2 => 'Str', 3 => 'Int', 4 => 'Str', 5 => 'True' }, 'defaults for undef and for false';
    sub f ($x //= "a") { PROBE($x) } f(undef); f();
    sub g ($x //= "a") { PROBE($x) } g(0);
    sub h ($x ||= "a") { PROBE($x) } h(0); h(""); h(undef); h();
    sub i ($x ||= "a") { PROBE($x) } i(!!1);
    P

is_types <<~'P', { 2 => 'Int, Str, Undef, Int', 3 => 'Int', 4 => 'Undef, Int' }, 'the rest in an array';
    sub f ($x, @r) { PROBE($r[0], $r[1], $r[2], scalar @r) } f([], 1, "a");
    sub g (@r) { $r[0] = "a"; } my $v = 1; g($v); PROBE($v);
    sub h ($x, @r) { PROBE($r[0], scalar @r) } h(1);
    P

is_types <<~'P', { 2 => 'Int, Str, Undef', 4 => 'Int' }, 'the rest in a hash';
    sub f ($x, %h) { PROBE($h{a}, $h{b}, $h{c}) } f([], a => 1, b => "a");
    sub g (%h) {
    PROBE($h{a}) } g(a => 1); g(a => 2, b => []);
    P

is_types <<~'P', { 2 => 'Int, ArrayRef' }, 'parameters without a name';
    sub f ($, $x, $=, @) { PROBE($_[0], $x) } f(1, []); f(1, [], 2, 3);
    P

is_types <<~'P', { 3 => 'Str, Int', 4 => 'Int, ArrayRef', 5 => 'Undef' }, 'named parameters';
    no warnings;
    sub f ($x, :$name, :$age = 3) { PROBE($name, $age) } f(1, name => "a"); f(1, age => 4, name => "b");
    sub g (:$x, %rest) { PROBE($x, $rest{y}); 
    PROBE($rest{x}) } g(x => 1, y => []);
    P

is_types <<~'P', { 3 => 'Int', 4 => 'Str | Undef' }, 'the last of two with one name';
    no warnings;
    sub f (:$x) { PROBE($x) } f(x => "a", x => 1);
    sub g (:$x) { PROBE($x) } g(x => (@ARGV ? "a" : undef));
    P

is_types <<~'P', { 3 => 'Str, Int', 4 => 'Str', 7 => 'Str' }, 'a write to an element of @_ is one to the argument';
    my ($x, $y) = (1, 2);
    sub f { $_[0] = "a"; PROBE($_[0], $_[1]) } f($x, $y);
    PROBE($x);
    my @a = (1, 2);
    sub g { $_ = "a" for @_ } g(@a);
    PROBE($a[1]);
    P

is_types <<~'P', { 3 => 'Str', 6 => 'Int' }, 'and through two calls, and for a copy not';
    my $x = 1; sub in { $_[0] = "a" } sub out { in(@_) } out($x);
    PROBE($x);
    my $y = 1; sub cp { my ($c) = @_; $c = "a"; @_ = ("b"); $_[0] = "c" }
    cp($y);
    PROBE($y);
    P

is_types <<~'P', { 3 => 'Str', 5 => 'Int, Str', 6 => 'Str | Undef' }, '&f; has the arguments of the sub around it';
    my $x = 1; sub in { $_[0] = "a"; shift; $_[0] = "b" } sub out { &in; } my $z = 1; out($x, $z);
    PROBE($x);
    my $w = 1; my %h;
    sub key { PROBE($w, $h{a} = "a") } key();
    sub el { $_[0] = "a" } el($h{b}); PROBE($h{b});
    P

is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Str | Undef' }, 'an element that is not there until the sub writes to it';
    my %h; sub f { $_[0] = "a" if $_[1] }
    f($h{a}, 1); PROBE($h{a});
    f($h{b}, 0); PROBE($h{b});
    P

is_types <<~'P', { 2 => 'Str' }, 'a closure with a signature';
    my $f = sub ($x, $y = 1) { PROBE($x) }; $f->(1); $f->("a");
    P

is_types <<~'P', { 2 => 'Int, Int', 3 => 'Int' }, 'recursion';
    sub fact ($n, $acc = 1) { PROBE($n + 0 ? 1 : 2, 1); return $acc if $n < 2; return fact(1, 2) }
    PROBE(fact(3));
    P

finds 'sub f ($x, $y) { }' . "\nf(1);", q{certain: Too few arguments for subroutine 'main::f' (got 1; expected 2) at FILE line 3.}, 'too few';
finds 'sub f ($x, $y = 1) { }' . "\nf();", q{certain: Too few arguments for subroutine 'main::f' (got 0; expected at least 1) at FILE line 3.}, 'too few where some have defaults';
finds 'sub f ($x) { }' . "\nf(1, 2);", q{certain: Too many arguments for subroutine 'main::f' (got 2; expected 1) at FILE line 3.}, 'too many';
finds 'sub f ($x, $y = 1) { }' . "\nf(1, 2, 3);", q{certain: Too many arguments for subroutine 'main::f' (got 3; expected at most 2) at FILE line 3.}, 'too many where some have defaults';
finds 'sub f ($x, %h) { }' . "\nf(1, 2);", q{certain: Odd name/value argument for subroutine 'main::f' at FILE line 3.}, 'an odd list for a hash';
finds 'my $f = sub ($x) { };' . "\n\$f->();", q{certain: Too few arguments for subroutine 'main::__ANON__' (got 0; expected 1) at FILE line 3.}, 'of a sub without a name';
finds 'no warnings; sub f (:$x) { }' . "\nf();", q{certain: Missing required named parameter 'x' to subroutine 'main::f' at FILE line 3.}, 'a named one that is not there';
finds 'no warnings; sub f (:$x = 1) { }' . "\nf(y => 1);", q{certain: Unrecognized named parameter 'y' to subroutine 'main::f' at FILE line 3.}, 'a name that is not known';
finds 'sub f ($x, $y) { }' . "\nf(\@ARGV);", '', 'as many as nobody knows';
finds 'sub f ($x) { }' . "\nsub g { f(\@_) }\ng(1); eval { g() };", '', 'a call that is right for one caller';

is_types <<~'P', { 4 => 'Int' }, 'nothing runs after a call with too few';
    my $x = 1; sub f ($p) { }
    if (@ARGV) { $x = "a"; f(); }
    PROBE($x);
    P

# What cannot be followed.
is_types q{no strict "refs"; sub g { return [] } sub f { return $_[0]->(1) } my $x = f("main::g"); PROBE($x);}, { 2 => 'ArrayRef' }, "an argument that names a sub";
gives_up q{our $v; sub g { PROBE($_[0]) } sub f { local $v = 1; goto &g } f(1);}, "goto &sub after local at FILE line 2", "@_ that goto hands on after local";

is_types <<~'P', { 3 => 'Undef, Int', 4 => 'Undef', 5 => 'Int | Undef' }, 'an element that is not there, out of a list';
    my (%h, @l); $h{b} = 1; $l[1] = 1 if @ARGV;
    sub named ($x, $y) { PROBE($x, $y) } named(($h{a})[0], (1, $l[3])[0]);
    sub any { PROBE($_[0]) } any(($h{a})[0]);
    sub one ($x) { PROBE($x) } one((@l[0, 1])[1]);
    P

done_testing;
