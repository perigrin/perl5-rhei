# ABOUTME: What reviews found: programs for which the types were once too narrow, or a finding was once untrue.
# ABOUTME: is_types holds each to what perl does. A wider type than perl shows is no error.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

# ---- arrays and hashes

is_types <<~'P', { 3 => 'Str | Undef' }, 'a recursive sub that gives its arguments on in another order';
    sub hanoi { return if !$_[0];
    PROBE($_[1]); hanoi($_[0]-1, $_[1], $_[3], $_[2]); hanoi($_[0]-1, $_[3], $_[2], $_[1]); return }
    hanoi(3, "a", "b", "c");
    my $d = 0; sub f { return if $d++ > 3; f($_[0]); f($_[1]); return } f(1,2);
    sub g { my $n = shift; return if !$n; g($n-1, $_[0]); g($n-1, $_[1]); return } g(2,1);
    P

is_types <<~'P', { 3 => 'Int | Undef', 4 => 'Int | Undef', 5 => 'Int | Undef', 7 => 'Int | Undef' }, 'a gap in an array that is tested or copied';
    no warnings; my @a = (1,2); delete $a[0];
    if (@a) { PROBE($a[0]) }
    if (my ($x) = @a) { PROBE($x) }
    my %h = @a; PROBE($h{""});
    our @l; { local $l[1] = 1;
    PROBE(@l) }
    P

is_types <<~'P', { 3 => 'Str', 5 => 'Int', 6 => 'False | True' }, 'exists of a gap';
    my (@a, $n); $a[2] = 1; $n = exists $a[0] ? 1 : "no";
    PROBE($n);
    $#a = 4;
    if (exists $a[3]) { PROBE(1) } else { PROBE(2) }
    PROBE(!exists $a[4]);
    P

is_types <<~'P', { 3 => 'Int | Undef', 5 => 'Str | Undef', 7 => 'Str | Undef', 8 => 'Str | Undef, Str' }, 'a key that changes while its element is written or read';
    no warnings; my %h=(a=>undef,b=>undef); my $k="a"; $k="b" if @ARGV;
    ($k, $h{$k}) = ($k eq "a" ? "b" : "a", 1); PROBE($h{$k});
    %h=(a=>undef,b=>undef);
    $h{$k} .= $k = $k eq "a" ? "b" : "a"; PROBE($h{$k});
    %h=(a=>undef,b=>undef);
    $h{$k} //= $k = $k eq "a" ? "b" : "a"; PROBE($h{$k});
    %h=(a=>undef,b=>undef); PROBE($h{$k}, do { $k = $k eq "a" ? "b" : "a"; $h{$k} = "s" });
    P

is_types <<~'P', { 2 => 'ArrayRef | Int', 3 => 'ArrayRef | Int', 4 => 'ArrayRef | Int' }, 'an element that is made again while a list holds the old one';
    my %h=(a=>1); my @b = ($h{a}, delete $h{a}, $h{a} = []); PROBE($b[0]);
    my @q=(1); @b = ($q[0], shift(@q), push(@q, [])); PROBE($b[0]);
    @q=(1); @b = ($q[0], shift(@q), unshift(@q, [])); PROBE($b[0]);
    P

is_types <<~'P', { 2 => 'Int | Undef', 3 => 'Int | Undef', 4 => 'Int' }, 'an argument that is made while its sub runs';
    my %h; sub f { if (!defined $_[0]) { $h{x} = 1; PROBE($_[0]) } } f($h{x});
    my @a; sub g { if (!defined $_[0]) { push @a, 1; PROBE($_[0]);
    if (defined $_[0]) { PROBE(1) } } } g($a[0]);
    P

is_types <<~'P', { 3 => 'Int | Undef' }, 'a write to an argument forgets what a test showed of the element';
    our %h; our $k = @ARGV ? "b" : "a";
    sub f { $h{a}=1; $h{b}=1; if (defined $h{$k}) { $_[0] = $_[1] = undef; PROBE($h{$k}) } }
    f($h{a}, $h{b});
    P

is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Str | Undef', 6 => 'Str', 7 => 'Str' }, 'the environment';
    use v5.44;
    if (defined $ENV{PATH}) { %ENV = (); PROBE($ENV{PATH}) }
    if (defined $ENV{HOME}) { undef %ENV; PROBE($ENV{HOME}) }
    no warnings;
    $ENV{X} = []; PROBE($ENV{X});
    $ENV{X} = 1 == 2; PROBE($ENV{X});
    P

is_types <<~'P', { 3 => 'ArrayRef | Int', 5 => 'ArrayRef | Int' }, 'a write to a constant dies';
    my $n = 1; eval { for my $x (1) { $n = []; $x = 5; $n = 2 } };
    PROBE($n);
    $n = 1; my @x = eval { map { $n = []; $_ = 5; $n = 2 } 1, 2 };
    PROBE($n);
    P

is_types <<~'P', { 3 => 'False', 4 => 'False', 5 => 'False | Str' }, 'what ref gives when it is false';
    sub e { if (ref $_[0]) { 1 } }
    my $x = ref(1) && 5; PROBE($x);
    my $y = e(1); PROBE($y);
    my $z = ref($ARGV[0] ? [] : 1) && "a"; PROBE($z);
    P

is_types <<~'P', { 3 => 'Str', 4 => 'Str', 6 => 'ArrayRef | Int', 7 => 'ArrayRef' }, 'scalar $x is $x, and a block may give a copy';
    my $x = 1; sub f { $_[0] = "s" } f(scalar $x);
    PROBE($x);
    my @a = (1); for (scalar $a[0]) { $_ = "s" } PROBE($a[0]);
    $x = 1; for (do { 1; $x }) { $_ = [] }
    PROBE($x);
    $x = 1; for ($x) { $_ = [] } PROBE($x);
    P

is_types <<~'P', { 4 => 'Int | Undef' }, 'what is read before the place that it goes to is found';
    our %h=(a=>1,b=>1); my $k=@ARGV?"a":"b"; my %g;
    sub n { $_ = undef for values %h; return "z" }
    if (defined $h{$k}) { $g{n()} = $h{$k}; PROBE($g{z}) }
    P

is_types <<~'P', { 2 => 'Int', 3 => 'Int' }, 'undef among the targets of a list';
    my ($x, @r); @r = ((undef, $x) = (1, 2)); PROBE($r[0]);
    sub f { (undef, $x) = (1, 2) } my ($p) = f(); PROBE($p);
    P

is_types <<~'P', { 2 => 'Int | Undef', 3 => 'Int | Undef' }, 'a write to $#a by another name';
    my @a=(1); $_ = -1 for $#a; PROBE($a[0]);
    my @b=(1); sub f { $_[0] = -1 } f($#b); PROBE($b[0]);
    P

is_types <<~'P', { 2 => 'Undef', 3 => 'ArrayRef | Str | Undef' }, 'an empty list at the end, and an index with many digits';
    sub f { return (5, ()) } my $y = f(); PROBE($y);
    no warnings; my @a=(1,2,"s",[]); PROBE($a[2.9999999999999996]);
    P

is_types <<~'P', { 3 => 'Int' }, 'a very long list';
    my @e; my @a = (@e) x 1000000000; my @b; @b = (1,2) x 9223372036854775807 if @ARGV > 5;
    my @c = (1, 2) x 3; PROBE($c[5]);
    P

is_types <<~'P', { 3 => 'Str', 4 => 'Str', 5 => 'False | Str', 7 => 'Int | Undef' }, 'chomp, chop, and shift in defined';
    my %h = (a => "x\n"); my $x = "a\n"; chomp $x; chomp($x); chomp $h{a}; chop $x;
    PROBE($x);
    PROBE($h{a});
    my $f = 1 == 2; chomp $f; PROBE($f);
    my @q = (1, 2); my $x2;
    while (defined(my $v = shift @q)) { $x2 = $v } PROBE($x2);
    P

is_types <<~'P', { 2 => 'CodeRef | Str | Undef', 3 => 'Str' }, 'the list that an assignment to a hash gives has the keys as they were';
    no warnings; my %h; my ($x) = (%h = (sub { }, 1)); PROBE($x);
    my ($y) = (%h = ("a", "b")); PROBE($y);
    P

for my $use (
    'my $s = join ",", @u', 'my $s = "@u"', 'my $s = sprintf "%%", @u', 'my @s = sort @u', 'my %h; my @s = @h{@u}', 'my @l = (1); my @s = @l[@u]',
    'my @s = (1,2)[@u]', 'my %h; delete @h{@u}', 'my %h; my %s = %h{@u}', q{my $u; my $s = sprintf '%2$s', $u, 1},
    )
{
    my ( undef, $err ) = run_perl( "use v5.44; no warnings 'void';\nmy \@u = \@ARGV ? (undef) : ();\n$use;\n", '-c', '-MDevel::Rhei' );
    unlike $err, qr/certain:|not checked/, "maybe nothing: $use";
}

for my $first ( 'my $r = sprintf "%d", $w', 'my $r = "a" x $w', 'my @l = ($w, 1); my @s = sort { $a <=> $b } $w, 1', 'my @l = (1); my $r = $l[$w]', 'my $r = (1,2)[$w]',
    'my @l = (1); delete $l[$w]', 'for (0..$w) { }', 'my $t = "abc"; substr($t,$w,1) = "z"' )
{
    my ( undef, $err ) = run_perl( "use v5.44;\nmy \$w = 'w';\n$first;\nmy \$n = \$w + 1;", '-c', '-MDevel::Rhei' );
    unlike $err, qr/certain:.* line 4\.|not checked/, "perl warns of a word once: $first";
}
{
    my ( undef, $err ) = run_perl( <<~'P', '-c', '-MDevel::Rhei' );
        use v5.44; my %h = (a => 'w', b => 'w'); my $k = @ARGV ? "a" : "b"; my $r;
        if (defined $h{$k}) { $r = $h{$k} + 1;
        $r = $h{$k} + 1 }
        P
    unlike $err, qr/certain:.* line 3\.|not checked/, 'and of an element';
}

# ---- references and closures

is_types <<~'P', { 4 => 'Int', 7 => 'Int' }, 'a closure that calls the sub that made it keeps its variables';
    sub outer { my $x = shift; return sub { outer([]) if @_; return $x } }
    my $c = outer(1); my $v = $c->(1);
    PROBE($v);
    sub other { my @x = @_; return sub { other([]) if @_; return $x[0] } }
    my $d = other(1); my $w = $d->(1);
    PROBE($w);
    P
is_types <<~'P', { 4 => 'Int', 7 => 'Int' }, 'a named sub in a sub keeps the first of its variables';
    no warnings; sub outer { my $x = shift; sub inner { return $x } return inner() }
    outer(1); my $r = outer([]);
    PROBE($r);
    sub f { my $x = shift; state sub g { return $x } return g() }
    f(1); my $s = f([]);
    PROBE($s);
    P
is_types <<~'P', { 3 => 'ArrayRef | Undef, ArrayRef | Undef', 5 => 'HashRef | Undef, HashRef | Undef', 7 => 'ArrayRef' }, 'a condition gives the variable that a reference is made in';
    my ($p, $q); push @{ @ARGV ? $p : $q }, 1;
    PROBE($p, $q);
    my ($m, $n); (@ARGV ? $m : $n)->{k} = 1;
    PROBE($m, $n);
    my $x; for (@{ @ARGV ? $x : $x }) { }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int | Undef', 5 => 'Int | Undef' }, 'a loop in a loop over the same array has other elements';
    my $l = [1, undef]; for (@$l) { if (defined $_) { for (@$l) {
    PROBE($_); } } }
    my @a = (1, undef); my @m = map { if (defined $_) { map {
    PROBE($_); 1 } @a } } @a;
    P
is_types <<~'P', { 3 => 'Int', 5 => 'ArrayRef | Int', 7 => 'Int | Undef', 9 => 'Int', 12 => 'ArrayRef | Str | Undef' }, 'what a path named before it was changed';
    my ($p, $q) = ({ x => 1 }, { x => 2 }); my $r = @ARGV ? $p : $q; my @l = ($r->{x}, do { $r = @ARGV ? $q : $p; $r->{x} = 3; 1 });
    PROBE($l[0]);
    ($r, $r->{x}) = (@ARGV ? $q : $p, []);
    PROBE($r->{x});
    my ($s, $t) = ({ x => undef }, { x => undef }); my $u = @ARGV ? $s : $t; $u->{x} //= do { $u = @ARGV ? $t : $s; 5 };
    PROBE($u->{x});
    my $h = { a => 1, b => 2 }; my $k = @ARGV ? 'a' : 'b'; my @m = ($h->{$k}, do { $k = @ARGV ? 'b' : 'a'; $h->{$k} = 1; 1 });
    PROBE($m[0]);
    no warnings;
    my $i = { a => 'a', b => 'b' }; for my $k (values %$i) { $i->{$k} = [];
    PROBE($i->{$k}); }
    P
is_types <<~'P', { 3 => 'ArrayRef | Int', 5 => 'ArrayRef | Int' }, 'a do block with statements gives a copy, or not';
    my $x = 1; my $r = \do { my $z; $x }; $$r = [];
    PROBE($x);
    my $y = 1; for (do { 1; $y }) { $_ = [] }
    PROBE($y);
    P
is_types <<~'P', { 3 => 'ArrayRef | Undef', 5 => 'ArrayRef | Undef' }, 'a reference to the last index cuts the array';
    my @a = (1, []); my $r = \$#a; $$r = 0;
    PROBE($a[1]);
    my @b = (1, []); for ($#b) { $_ = 0 }
    PROBE($b[1]);
    P
is_types "PROBE(__SUB__);", { 2 => 'Undef' }, 'the program is no sub to __SUB__';

is_types 'sub foo { 5 } my $n = "foo"; my $r = \&$n; PROBE($r, $r->());', { 2 => 'CodeRef, Int' }, 'strict refs lets \&$name by';
gives_up 'our $linux = 1; no strict "refs"; my $n = $^O; $$n = []; PROBE($linux);', 'a name that is made at run time at FILE line 2', 'any value may be a name without strict refs';
gives_up 'use feature "refaliasing"; no warnings; my $y = 1; foreach \my $g (\$y) { $g = [] } PROBE($y);', 'a foreach that aliases by reference at FILE line 2', 'a foreach that aliases by reference';
gives_up 'my $x;' . '$x=[$x];' x 20_000, 'it takes too much memory to read at FILE line 2', 'a chain of references without end';
finds 'sub f { my %h = @_; return } f([]); f(1);', '', 'two calls with two complaints';
finds 'sub f { my @x = @{$_[0]}; return } eval { f("abc") }; eval { f("$0") };', 'certain: Can\'t use a string as an ARRAY ref at FILE line 2.', 'two calls with two texts';

# ---- arguments

is_types <<~'P', { 4 => 'Int | Undef', 6 => 'Int | Undef', 7 => 'Str | Undef' }, 'a reference to an argument makes the element';
    no warnings; my (@a, %h, $n);
    sub f { my @r = \(@_); ${$r[0]} = 1 if @ARGV; return }
    f($a[0]); PROBE($a[0]) if !@ARGV;
    f($h{x});
    PROBE($h{x});
    for (@a) { $n = 'one' } PROBE($n);
    P

is_types <<~'P', { 3 => 'Undef, Undef', 4 => 'Undef', 5 => 'Undef, Int', 6 => 'Int | Undef' }, 'what an empty array gives is an argument too';
    my (%h, @l); sub f ($p = 1, $q = 2) {
        PROBE($p, $q) } f(shift @l, pop @l); sub g {
        PROBE(@_) } g(delete $h{x}, delete @h{"y"}); sub h ($p = 1, $q = 2) {
        PROBE($p, $q) } h(pop @l); @l = 1 if @ARGV; sub i ($p = "a") {
        PROBE($p) } i(pop @l);
    P

# ---- the review of arguments and signatures

ok ref types_in( "use v5.44;\n" . join( '', map { my $v = $_; "my \$v$v;\n" . join( '', map { "\$v$v = [] if \$ARGV[$_];\n" } 1 .. 18 ) . join '', map { "\$v$v = \"a${v}x$_\" if \$ARGV[$_];\n" } 1 .. 15 } 1 .. 100 ) . "PROBE(\$v1);\n" ), 'many sets of many members';

is_types <<~'P', { 3 => 'ArrayRef', 6 => 'ArrayRef', 8 => 'HashRef' }, 'a list in scalar context is its last item';
    sub h :prototype($) ($p) { return $p } my ($x, $y) = ([], 1); no warnings; my $r = h(($y, $x));
    PROBE($r);
    no feature 'signatures'; sub i ($) { return $_[0] }
    my $z = []; $r = i((undef, $z));
    PROBE($r);
    $r = \(scalar(($y, $x))); $$r = {};
    PROBE($x);
    P
finds 'sub h :prototype($) ($p) { return $p } no warnings; my $r = h((1, 2));', '', 'and counts as one argument';
is_types <<~'P', { 4 => 'Int, ArrayRef', 6 => 'ArrayRef, ArrayRef' }, 'and so is one of a list slice';
    no feature 'signatures'; sub h ($) { $_[0] = []; return }
    my ($x, $y) = (1, 2); h(($x, $y)[1]);
    PROBE($x, $y);
    my $r = \(scalar(($x, 2)[0])); $$r = [];
    PROBE($x, $y);
    P
is_types <<~'P', { 3 => 'ArrayRef', 5 => 'HashRef', 7 => 'ArrayRef | Int', 9 => 'ArrayRef | Int, ArrayRef | Int' }, 'x repeats the variables themselves';
    my $x = 1; sub f { $_[0] = [] } f(($x) x 2);
    PROBE($x);
    $_ = {} for ($x) x 2;
    PROBE($x);
    my @a = (1, 2); $_ = [] for (@a) x 2; $x = $a[0];
    PROBE($x);
    my @b = map { $_ = 3 } ($x) x @a; my @c = ($x) x 2;
    PROBE($x, $c[1]);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int', 5 => 'ArrayRef | Int', 7 => 'Int | Undef' }, 'a sort block is a place of its own';
    my $m = 1; my @a = sort { $m = []; return 0 } 2, 1;
    PROBE($m);
    no warnings; for (1) { my $n = 1; eval { my @b = sort { $n = []; next } 2, 1 };
        PROBE($n) }
    my $w = 5; sub f { my @a = sort { $w = wantarray; 0 } 1, 2; return } my $x = f();
    PROBE($w);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int | Undef', 5 => 'ArrayRef | Int | Undef', 7 => 'ArrayRef | Int | Undef' }, 'an argument that was read when it was there stays that one';
    our %h; sub f { $h{a} = 1; my $s = $_[0]; delete $h{a}; $h{a} = []; return $_[0] } my $r = f($h{a});
    PROBE($r);
    our @a; sub g { $a[0] = 1; my $s = $_[0]; shift @a; push @a, []; return $_[0] } $r = g($a[0]);
    PROBE($r);
    sub i { $h{b} = 1; my $s = defined $_[0]; delete $h{b}; $h{b} = []; return $_[0] } $r = i($h{b});
    PROBE($r);
    P
is_types <<~'P', { 3 => 'ArrayRef', 5 => 'ArrayRef', 7 => 'Int' }, 'local in the list of a loop lasts longer than the loop';
    no warnings; our $g = 3; for (local $g = []) { }
    PROBE($g);
    sub f { our $h = 1; 1 for local $h = []; return $h } my $x = f();
    PROBE($x);
    $_ = 5 for (my $q = []);
    PROBE($q);
    P
is_types <<~'P', { 3 => 'ArrayRef', 5 => 'HashRef', 7 => 'Int' }, 'undef $x gives $x';
    my $x = 1; $_ = [] for undef $x;
    PROBE($x);
    no feature 'signatures'; sub f { $_[0] = {} } f(undef($x));
    PROBE($x);
    my $r = \undef($x); $$r = 1;
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Undef, Undef', 5 => 'ArrayRef' }, 'sort in scalar context';
    no warnings; my @a = (2, 1); sub f { return sort @a } my $s = f(); my $t = sort @a;
    PROBE($s, $t);
    $s = f() // [];
    PROBE($s);
    P
{
    my $chain = "sub f0 { return \$_[0] }\n" . join '', map { "sub f$_ { f${\($_-1)}(\$_[0]); return f${\($_-1)}(\@_) }\n" } 1 .. 24;
    my $start = time;
    types_in("use v5.44; no feature 'signatures';\n${chain}my \$x = f40(1);\nPROBE(\$x);\n");
    ok time - $start < 60, 'a deep chain of calls ends';
}
finds "sub f (\$x) { return }\nif (\@ARGV < 1) {\n    f();\n}", q(certain: Too few arguments for subroutine 'main::f' (got 0; expected 1) at FILE line 3.), 'the line that perl gives a call which is alone in its block';
finds 'sub f (:$a, :$b, :$c, :$d, :$e, :$g) { return } f();', q(certain: Missing required named parameters 'a', 'b', 'c', 'd', 'e', ... to subroutine 'main::f' at FILE line 2.), 'at most five names';

# Found by the review of the objects
is_types <<~'P', { 4 => 'Blessed[Ref[Hash]]', 5 => 'Blessed[Ref[Hash]]', 6 => 'ArrayRef | Int' }, 'isa knows what an object is made of';
    use builtin 'blessed'; no warnings; my $o = bless {}, "Dog";
    my $x = @ARGV ? bless({ a => [] }, "Dog") : { a => 1 }; my $r = blessed $x && $x->isa("HASH") ? $x->{a} : 1;
    if ($o->isa("HASH")) { PROBE($o) }
    if ($o isa HASH) { PROBE($o) }
    PROBE($r);
    P
is_types <<~'P', { 3 => 'Blessed[Ref[Hash]]', 4 => 'Blessed[Ref[Hash]]', 5 => 'Blessed[Ref[Hash]]', 6 => 'Blessed[Ref[Hash]]' }, 'isa with a class that has no package, and with UNIVERSAL';
    no warnings; package Dog { our @ISA = ("Role") } my $o = bless {}, "Dog";
    if ($o->isa("Role")) { PROBE($o) }
    if ($o isa Role) { PROBE($o) }
    if ($o->isa("UNIVERSAL")) { PROBE($o) }
    if ($o isa UNIVERSAL) { PROBE($o) }
    P
gives_up 'package Mock { sub isa { return 1 } } my $o = bless {}, "Mock"; if ($o isa Dog) { PROBE($o) }', 'isa, where a class has an isa method of its own at FILE line 2', 'an isa method of its own';
is_types <<~'P', { 5 => 'ArrayRef', 7 => 'Blessed[Ref]' }, 'a sub that captures nothing is one thing';
    package A1 { sub m { return 1 } } package B1 { sub m { return [] } }
    sub mk { return bless sub { 1 }, $_[0] } sub mk2 { return sub { 1 } }
    my $p = mk("A1"); my $q = mk("B1");
    PROBE($p->m);
    $p = mk2(); $q = mk2(); bless $p, "X";
    PROBE($q);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Int', 5 => 'Blessed[Ref[Hash]]' }, 'main:: before the name of a class';
    package Dog { sub new { return bless {}, shift } sub m { return ref $_[0] eq "Dog" ? 1 : [] } } package main;
    PROBE("main::Dog"->new->m);
    PROBE("::Dog"->new->m);
    my $o = "main::Dog"->new; if (ref($o) eq "Dog") { PROBE($o) }
    P
gives_up 'my $g = 1; sub a { $g = [] } my $f = main->can($ARGV[0] // "none"); $f->() if $f; PROBE($g);', 'a name that is made at run time at FILE line 2', 'can with an unknown name';
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'can on an unknown class';
    package a { my $g = 1; sub foo { $g = []; return } sub g { return $g } } package main; if (@ARGV) { my $f = $ARGV[0]->can("foo"); $f->() }
    PROBE(scalar a::g());
    P
is_types 'package Dog { sub run; } my $f = Dog->can("run"); PROBE($f);', { 2 => 'Scalar' }, 'can of a sub that is only declared';
is_types <<~'P', { 3 => 'Blessed[Ref[Hash]]' }, 'a test with can of a sub that is only declared';
    package Dog { sub run; } my $d = bless {}, "Dog";
    if ($d->can("run")) { PROBE($d) }
    P
is_types <<~'P', { 3 => 'Str' }, '$AUTOLOAD when the class is unknown';
    package a { our $AUTOLOAD; sub DESTROY { } sub AUTOLOAD { return $AUTOLOAD } } package main; my $r = @ARGV ? $ARGV[0]->foo : 1;
    PROBE($r);
    P
is_types <<~'P', { 4 => 'ArrayRef' }, '$AUTOLOAD in a call of SUPER';
    package Base { our $AUTOLOAD; sub DESTROY { } sub AUTOLOAD { return $AUTOLOAD eq "Dog::foo" ? 1 : [] } }
    package Dog { our @ISA = "Base"; sub foo { return $_[0]->SUPER::foo } } package main;
    PROBE(scalar Dog->foo);
    P
finds "package K { sub m (\$s, \$x) { return 1 } } package main;\nsub t {\n    return K->m(\@_) }\neval { t() }; eval { t(1, 2) };", '', 'a line that dies in two ways';
finds "use feature 'class'; no warnings; class P { field \$r :param; field \$s :param; }\nsub mk {\n    return P->new(\@_) }\neval { mk(r => 1) }; eval { mk(s => 1) };", '', 'and an object that lacks one or another';
finds "use feature 'class'; no warnings; class P { } P->new(a => 1, b => 2);", '', 'perl gives several names in any order';
finds 'package Dog { sub run; } Dog->run;', q(certain: Undefined subroutine &Dog::run called at FILE line 2.), 'a method that is only declared';
finds "use feature 'class'; no warnings; class A { method m { 1 } } class B { }\nA::m(B->new);", q(certain: Cannot invoke a method of "A" on an instance of "B" at FILE line 3.), 'a method and an object of another class';
finds "use feature 'class'; no warnings; class A 1.2 { } class B :isa(A 1.0) { }\nB->new;", q(certain: Cannot invoke a method of "A" on an instance of "B" at FILE line 3.), 'a parent with a version';
finds 'my $u; my $o = bless {}, $u;', q(certain: Use of uninitialized value $u in bless at FILE line 2.), 'an undefined class';

# from the review of the patterns
is_types <<~'P', { 4 => 'Str', 5 => 'Str | Undef' }, 'a match in elsif';
    my $x = "za" . @ARGV; my $y = @ARGV ? 1 : undef;
    if ($x =~ /(y)/) { print 1 }
    elsif ($x =~ /(z)/) { print "got $1"; PROBE($1) }
    PROBE($1);
    P
is_types <<~'P', { 2 => 'Int', 3 => 'Str', 4 => 'Str, Str', 6 => 'Int' }, 'a variable in elsif';
    if (@ARGV > 3) { } elsif (my $k = 5) { PROBE($k) }
    if (@ARGV > 3) { } elsif ((my @k = (5, "a")) > 1) { PROBE(@k) }
    if (@ARGV > 3) { } elsif (my ($k) = "za" =~ /(z)/) { PROBE($k, $1) }
    my $y = @ARGV ? 1 : undef;
    if (@ARGV > 3) { } elsif (defined $y) { PROBE($y) }
    P
is_types <<~'P', { 3 => 'Str | Undef', 6 => 'Str | Undef', 10 => 'Undef', 14 => 'Str | Undef' }, 'a match in the turn before';
    my $i = 0; my $x = "z"; while ($i++ < 3) {
        PROBE($1);
        $x =~ /(z)/ }
    for my $n (1 .. 3) {
        PROBE($1);
        $x =~ /(z)/ }
    $i = 0;
    for (; $i < 3; $i++) {
        PROBE($1);
        $x =~ /(z)/ }
    $i = 0;
    while ($i++ < 3) {
        PROBE($1);
        "k" =~ /(k)/; if ("a" =~ /(a)/) { next } }
    P
is_types <<~'P', { 2 => 'Str | Undef', 3 => 'Str | Undef' }, 'a match in a while modifier';
    my $x = "aab"; 1 while $x =~ s/(a)/c/; PROBE($1);
    my $i = 0; { PROBE($1), "a" =~ /(a)/ while $i++ < 2; }
    P
is_types <<~'P', { 2 => 'Str | Undef', 3 => 'Str | Undef', 4 => 'Str | Undef', 5 => 'Str | Undef' }, 'groups that may be missing';
    for my $s ("a\c[", "x]") { if ($s =~ /(a)\c[|x]/) { PROBE($1) } }
    for my $s ("a", "b") { if ($s =~ /(a)(?#c)?/) { PROBE($1) } }
    for my $s ("a", "b") { if ($s =~ /(a)(?#c)*b?/) { PROBE($1) } }
    for my $s ("ab#", "c\n") { if ($s =~ /(?^:(a)b#|c\n)/x) { PROBE($1) } }
    P
is_types <<~'P', { 3 => 'Str | Undef', 5 => 'Str | Undef' }, 'a match in the string of a match, or on the left of it';
    my $x = "b"; my $y = "q"; my @a;
    if (my ($p) = ($x =~ s/(b)/c/r) =~ /(zz)/) { } else { PROBE($1) }
    $x = "za";
    if (($a[$y =~ /zz(z)|q/ ? 1 : 2]) = $x =~ /(z)/) { PROBE($1) }
    P
is_types <<~'P', { 2 => 'Str | Undef', 4 => 'ArrayRef' }, 'the array that split fills, as a list';
    undef $_ for my @z = split(/,/, "a,b"); PROBE($z[0]);
    sub ch { $_[0] = [1]; return } ch(my @q = split /,/, "a,b");
    PROBE($q[0]) if ref $q[0];
    P
finds 'my $x = "z"; $x =~ s/(z)/$1/; $x =~ s/(z)/$&/g; $x =~ s/(z)/$1/e; my $y = $x =~ s/(z)/$1/r;', '', 'a replacement is read after the match';
finds 'my $x = "z"; my $u; $x =~ s/q/$u/;', 'possible: Use of uninitialized value $u in substitution (s///) at FILE line 2.', 'and only if there is one';
finds 'my $re = qr/(z)/; my $s = $$re; my $n = length $re;', '', 'the string of a pattern';
finds 'my $u; my $s = sprintf "a%sb", $u;', 'certain: Use of uninitialized value $u in sprintf at FILE line 2.', 'sprintf that perl makes a concatenation';
finds "use feature 'class'; no warnings; class Pt {\nmethod m (\$p = 1) { return 5 }\n}\nPt->m;", 'certain: Cannot invoke method "m" on a non-instance at FILE line 3.', 'perl names the line of a method that has a signature';

is_types 'my $x; if (($x, $x) = "w" =~ /(w)/) { PROBE($x) }', { 2 => 'Undef' }, 'the same variable twice in a list, with a match as a test';

is_types <<~'P', { 3 => 'ArrayRef | Int | Undef', 5 => 'ArrayRef | Int | Undef', 7 => 'ArrayRef | HashRef | Int | Undef' }, 'local of an element with an unknown key, and other writes before it ends';
    my %h = (a => 1); my $k = $ARGV[0] // 'a';
    { local $h{$k}; $h{a} = []; } PROBE($h{a});

    { local $h{$k}; delete $h{a}; } PROBE($h{a});

    { local $h{$k}; %h = (a => {}); } PROBE($h{a});
    P

is_types <<~'P', { 5 => 'ArrayRef | Int, HashRef | Undef', 7 => 'ArrayRef | Int | Undef, HashRef | Undef', 9 => 'ArrayRef | Int' }, 'local of a slice, and a local that depends on a test';
    our (%h, $x); %h = (a => 1); $x = 1;
    sub f {
        local @h{'a', 'b'} = ([], {}) if @ARGV; local $x = [] if @ARGV;
        PROBE($h{a}, $h{b}); return PROBE($x) }
    f();
    PROBE($h{a}, $h{b}); my @k = grep { exists $h{$_} } @ARGV; { local @h{@k}; } PROBE(1);

    $x = []; $x = 1 if @ARGV; PROBE($x);
    P

# ---- the review of version 4

is_types 'no warnings; sub f ($p = g(), $q = 1) { sub g { $q } PROBE($p) } f();', { 2 => 'Undef' }, 'a default that sees a later parameter';
is_types 'no warnings; sub f ($p = 1) { PROBE($p) } f(); f(my $x);', { 2 => 'Int | Undef' }, 'a default and an argument that is undef';
is_types <<~'P', { 3 => 'ArrayRef | Str | Undef, ArrayRef | Str | Undef' }, 'local of the last element, when the length changes';
    our @a = (1); { local $a[-1] = []; push @a, "s" }
    PROBE($a[0], $a[1]);
    P

# (all calls of a method share one reading if the class is not known)
is_types <<~'P', { 3 => 'Int' }, 'an element that was removed, and that a call makes again';
    my %h; sub A::m { $h{a} = 5; return } my $o = bless {}, $ENV{NOPE} // "A";
    %h = (a => []); %h = (); $o->m; PROBE($h{a});
    P
is_types <<~'P', { 3 => 'Int' }, 'a write in a call that is no news for the other calls';
    my %h; sub A::f { %h = (($_[1] ? 'b' : 'a') => 5); return } my $o = bless {}, $ENV{NOPE} // "A"; my $r = \$h{a};
    $h{a} = 5; $o->f(0); $h{a} = []; $o->f(0); if (exists $h{a}) { PROBE($h{a}) }
    P
is_types <<~'P', { 3 => 'Str | Undef' }, 'and one that splice makes';
    my @a; sub A::f { splice @a, 1, 0, undef; return } my $o = bless {}, $ENV{NOPE} // "A";
    @a = map { undef } 1..3; $o->f; @a = map { 's' } 1..3; $o->f; PROBE(@a);
    P
is_types <<~'P', { 3 => 'ArrayRef' }, 'what a call moves in one array is not moved in another';
    my (@h, @g, @k); sub A::f { push @k, \$_[1][0]; shift @{$_[1]}; push @{$_[1]}, 5; return } my $o = bless {}, $ENV{NOPE} // "A";
    @h = (1); @g = (1); $o->f(\@h); @h = ([]); $o->f(\@g); PROBE($h[0]);
    P
is_types 'my %h; $h{a} = "s"; my $r = \$h{a}; %h = ((@ARGV ? "b" : "a") => "x"); $h{a} = 1; PROBE($$r);', { 2 => 'Str' }, 'a list for a hash, with a key that is not known, and a reference to what was there';

done_testing;
