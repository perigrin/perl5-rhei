# ABOUTME: Objects: bless, method calls, inheritance, AUTOLOAD, and classes with fields.
# ABOUTME: is_types holds each to what perl does.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

# ---- bless and what it gives

is_types 'my $o = bless {}, "Dog"; PROBE($o, bless([], "Dog"), ref $o);', { 2 => 'Blessed[Ref[Hash]], Blessed[Ref[Array]], Str' }, 'a blessed reference';
is_types 'my $r = {}; my $o = bless $r; PROBE($r, bless(\my $x), bless(sub { 1 }, "Code"));', { 2 => 'Blessed[Ref[Hash]], Blessed[Ref], Blessed[Ref]' }, 'bless changes the thing and not the reference';
is_types 'my $r = {}; bless $r, "Dog" if @ARGV; PROBE($r);', { 2 => 'Blessed[Ref[Hash]] | HashRef' }, 'or it may not be blessed';
is_types 'my $o = bless { a => 1 }, "Dog"; $o->{b} = []; PROBE($o->{a}, $o->{b}, scalar @{[%$o]});', { 2 => 'Int, ArrayRef, Int' }, 'an object is a hash still';
is_types 'my $o = bless {}, "Dog"; my $n = ref($o) eq "Dog" ? 1 : "no"; PROBE($n);', { 2 => 'Int' }, 'ref gives the class';
finds 'my $x = bless 1, "Dog";', "certain: Can't bless non-reference value at FILE line 2.", 'bless of a number';
finds 'my $x = bless {}, [];', 'certain: Attempt to bless into a reference at FILE line 2.', 'bless into a reference';
finds 'my $o = bless {}, "Dog"; my $n = $o + 1; my $s = "$o";', <<~'E', 'an object as a number';
    certain: Reference $o used as a number in addition (+) at FILE line 2.
    certain: Reference $o used as a string in string at FILE line 2.
    E

# ---- method calls

is_types <<~'P', { 5 => 'Int, Str', 6 => 'Blessed[Ref[Hash]]' }, 'a method that is called on a class and on an object';
    package Dog { sub new { my $class = shift; return bless {@_}, $class }
        sub name { my $self = shift; return $self->{name} } sub age { return $_[0]{age} } }
    my $d = Dog->new(name => "Rex", age => 3);
    PROBE($d->age, $d->name);
    PROBE($d);
    P
is_types <<~'P', { 4 => 'ArrayRef' }, 'a method that writes the object';
    package Dog { sub new { return bless {a => 1}, shift } sub set { my ($self, $v) = @_; $self->{a} = $v; return $self } }
    my $d = Dog->new; $d->set("x")->set([]);
    PROBE($d->{a});
    P
is_types <<~'P', { 4 => 'Int', 5 => 'ArrayRef' }, 'each class has its own method';
    package Dog { sub new { return bless {}, shift } sub get { return 1 } } package Cat { sub new { return bless [], shift } sub get { return [] } }
    my ($d, $c) = (Dog->new, Cat->new);
    PROBE($d->get);
    PROBE($c->get);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'an object of one of two classes';
    package Dog { sub get { return 1 } } package Cat { sub get { return [] } }
    my $x = bless {}, @ARGV ? "Dog" : "Cat"; PROBE($x->get);
    P
is_types 'package Dog { sub get { return $_[1] } } my $m = "get"; PROBE(Dog->$m([]), Dog->can("get")->(1, 2)); my $c = "Dog";'
    . "\n" . 'PROBE($c->get(1));', { 2 => 'ArrayRef, Int', 3 => 'Int' }, 'the name of a method or a class in a variable';
is_types 'my $o = bless {}, "Dog"; my $f = sub { my ($self, $v) = @_; return $v }; PROBE($o->$f(1));', { 2 => 'Int' }, 'a sub as a method';
is_types 'package Dog { sub get { return wantarray ? 1 : [] } } my ($x) = Dog->get; my $y = Dog->get; PROBE($x, $y);', { 2 => 'Int, ArrayRef' }, 'the context of a method call';
is_types 'package Dog { sub set { $_[1] = []; return } } my $x = 1; Dog->set($x); PROBE($x);', { 2 => 'ArrayRef' }, 'an argument of a method is the variable';
is_types 'package Dog { sub new { my $c = shift; return bless {}, ref($c) || $c } sub get { return 1 } } PROBE(Dog->new->new->get);', { 2 => 'Int' }, 'a constructor that is called on an object';
is_types 'package Dog { sub get { return 1 } } my $x = @ARGV ? bless({}, "Dog") : undef; eval { $x->get; PROBE($x) };', { 2 => 'Blessed[Ref[Hash]]' }, 'a call that came back had an object';

finds 'my $u; $u->foo;', q(certain: Can't call method "foo" on an undefined value at FILE line 2.), 'a method of undef';
finds 'my $r = []; $r->foo;', q(certain: Can't call method "foo" on unblessed reference at FILE line 2.), 'a method of an array';
finds '"Nope"->foo;', q(certain: Can't locate object method "foo" via package "Nope" at FILE line 2.), 'a method of no class';
finds 'package Dog { sub get { return 1 } } my $d = bless {}, "Dog"; $d->got;', q(certain: Can't locate object method "got" via package "Dog" at FILE line 2.), 'a method that is not there';
finds '""->foo;', q(certain: Can't call method "foo" without a package or object reference at FILE line 2.), 'a method of an empty string';
finds 'package Dog { sub get { return 1 } } my $d = @ARGV ? bless({}, "Dog") : undef; $d->get;', q(possible: Can't call method "get" on an undefined value at FILE line 2.), 'maybe undef';
finds 'package Dog { sub get { return 1 } } for my $c ("Dog", "Cat") { eval { $c->get } }', q(possible: Can't locate object method "get" via package "Cat" at FILE line 2.), 'a method that some class has';
finds 'package Dog { sub get { return 1 } } package Cat { our @ISA = "Dog" } package main; for my $c ("Dog", "Cat") { $c->get }', '', 'a method that two classes share';
is_types 'package Shape { use constant N => 3; use constant L => (1, 2); sub new { return bless {}, shift } } my $s = Shape->new; my @l = $s->L; PROBE(scalar(@l), $s->N, $l[1]);', { 2 => 'Int, Int, Int' }, 'a constant that is called as a method';
is_types 'my $x = @ARGV ? 1 : bless [], "0"; if (!ref $x) { PROBE($x) }', { 2 => 'Blessed[Ref[Array]] | Int' }, 'a class with the name 0';
is_types 'my $x = 1; eval { my $u; $u->foo; $x = [] }; PROBE($x);', { 2 => 'Int' }, 'and nothing after it runs';

# ---- inheritance

is_types <<~'P', { 6 => 'Int, ArrayRef, Str' }, 'methods come from the classes in @ISA';
    package Animal { sub new { return bless {}, shift } sub legs { return 4 } sub kind { return "animal" } }
    package Dog { our @ISA = ("Animal"); sub kind { return [] } }
    package Puppy { our @ISA; push @ISA, "Dog"; }
    my $p = Puppy->new;
    PROBE($p->legs, $p->kind, Animal->kind);
    P
is_types <<~'P', { 4 => 'Int, ArrayRef' }, 'and from a parent that a use line gives';
    package Animal { sub new { return bless {}, shift } sub legs { return 4 } }
    package Dog { use parent -norequire, "Animal"; sub name { return [] } }
    PROBE(Dog->new->legs, Dog->name);
    P
is_types <<~'P', { 5 => 'ArrayRef' }, 'SUPER starts from the package that it is written in';
    package Animal { sub get { return [] } }
    package Dog { our @ISA = "Animal"; sub get { my $self = shift; return $self->SUPER::get(@_) } }
    package Puppy { our @ISA = "Dog"; }
    PROBE(Puppy->get);
    P
is_types <<~'P', { 7 => 'ArrayRef' }, 'the order of c3';
    package Top { sub get { return 1 } }
    package Left { use parent -norequire, "Top"; }
    package Right { use parent -norequire, "Top"; sub get { return [] } }
    package Both { use mro "c3"; use parent -norequire, "Left", "Right"; }
    package main;
    PROBE(Both->get);
    P
is_types 'package Animal { sub get { return 1 } } package Dog { our @ISA; } @Dog::ISA = "Animal" if @ARGV; eval { my $x = Dog->get; PROBE($x) };', { 2 => 'Int' }, 'a parent that may be there';
is_types 'package Dog { sub get { return $_[1] } } PROBE(bless({}, "Cat")->Dog::get([]));', { 2 => 'ArrayRef' }, 'a method with the name of its package';

# ---- can, isa and tests

is_types 'package Dog { sub get { return 1 } } my $f = Dog->can("get"); PROBE($f, Dog->can("nope"), $f->());', { 2 => 'CodeRef, Undef, Int' }, 'can';
is_types 'package Dog { sub get { return 1 } } my $d = bless {}, "Dog"; PROBE($d->isa("Dog"), $d isa Dog, $d->DOES("Dog"));', { 2 => 'False | True, False | True, False | True' }, 'isa';
is_types <<~'P', { 3 => 'Blessed[Ref[Hash]]', 4 => 'Int' }, 'what isa proves';
    my $x = @ARGV ? bless({}, "Dog") : 1;
    if ($x isa Dog) { PROBE($x) }
    else { PROBE($x) }
    P
is_types <<~'P', { 3 => 'Blessed[Ref[Hash]]', 4 => 'ArrayRef | Int | Undef' }, 'what blessed proves';
    use builtin qw(blessed reftype refaddr); no warnings; my $x = (bless({}, "Dog"), 1, [])[@ARGV];
    if (blessed $x) { PROBE($x) }
    else { PROBE($x) }
    P
is_types 'use builtin qw(blessed reftype refaddr); no warnings; my $d = bless {}, "Dog"; PROBE(blessed($d), reftype($d), refaddr($d), blessed(1), reftype(1), refaddr("a"));', { 2 => 'Str, Str, Int, Undef, Undef, Undef' }, 'blessed, reftype and refaddr';
is_types 'my $x = bless [], "ARRAY"; if (ref $x eq "ARRAY") { PROBE($x) }', { 2 => 'Blessed[Ref[Array]]' }, 'ref eq ARRAY does not prove that it is no object';

# ---- AUTOLOAD and DESTROY

is_types <<~'P', { 3 => 'Str', 4 => 'Str, Int' }, 'AUTOLOAD gets the calls that find nothing';
    package Dog { our $AUTOLOAD; sub new { return bless {}, shift } sub DESTROY { } sub AUTOLOAD { my $self = shift;
        main::PROBE($AUTOLOAD); return length($AUTOLOAD) > 3 ? "a" : "b" } sub real { return 1 } }
    my $d = Dog->new; PROBE($d->foo, $d->real);
    P
is_types 'package Dog { our $AUTOLOAD; sub AUTOLOAD { return [] } } PROBE(Dog::foo(1));', { 2 => 'ArrayRef' }, 'also those of a sub';
finds 'package Dog { sub DESTROY { $x::y = 1 } } my $d = bless {}, "Dog";', '', 'DESTROY that does something';
finds 'package Dog { sub AUTOLOAD { return } } my $d = bless {}, "Dog";', '', 'AUTOLOAD without DESTROY';

# ---- class

is_types <<~'P', { 4 => 'Int', 7 => 'Blessed[Ref], Int, ArrayRef, Str', 8 => 'ArrayRef' }, 'a class with fields';
    use feature 'class'; no warnings;
    class Point { field $x :param = 1; field $y; field @l = ("a", []); method x { return $x } method set ($v) { $y = $v; return $self } method y { return $y }
        method first { PROBE($x); return $l[0] } }
    my $p = Point->new(x => 5);
    $p->set([]);
    PROBE($p, $p->x, $p->y, $p->first);
    PROBE($p->set([])->y);
    P
is_types <<~'P', { 5 => 'Int, ArrayRef', 6 => 'ArrayRef, ArrayRef' }, 'each object has its own fields';
    use feature 'class'; no warnings;
    class Point { field $x :param :reader; method set ($v) { $x = $v; return } }
    my $p = Point->new(x => 1); my $q = Point->new(x => []);
    PROBE($p->x, $q->x);
    $p->set([]); PROBE($p->x, $q->x);
    P
is_types <<~'P', { 6 => 'Int, ArrayRef, Str', 7 => 'Int, Int, Int' }, 'a class with a parent';
    use feature 'class'; no warnings;
    class Animal { field $legs :param //= 4; field $log = []; method legs { return $legs } method log { return $log } method kind { return "animal" } }
    class Dog :isa(Animal) { field $legs = "own"; method mine { return $legs } method kind { return 1 } method old { return $self->SUPER::kind } }
    my $d = Dog->new(legs => 3);
    PROBE($d->legs, $d->log, $d->mine);
    PROBE($d->kind, length $d->old, Dog->new(legs => undef)->legs);
    P
is_types <<~'P', { 5 => 'Int, Int', 6 => 'ArrayRef' }, 'ADJUST blocks, and fields that read earlier fields';
    use feature 'class'; no warnings;
    class Point { field $x :param; field $y = $x + 1; field $z; ADJUST { $z = $x; $x = [] } ADJUST { $y = 7 } method y { return $y } method z { return $z } method x { return $x } }
    my $p = Point->new(x => 1);
    PROBE($p->y, $p->z);
    PROBE($p->x);
    P
is_types <<~'P', { 5 => 'Int, Int', 6 => 'Int' }, 'closures and private methods in a class';
    use feature 'class'; no warnings;
    class Counter { field $n = 0; method up { return sub { return ++$n } } my method two ($v) { return $n + $v } method n { return $self->&two(1) } method anon { return method { return $n } } }
    my $c = Counter->new; my $f = $c->up; $f->();
    PROBE($f->() ? 1 : 2, $c->n ? 1 : 2);
    my $m = $c->anon; PROBE($c->$m ? 1 : 0);
    P
is_types <<~'P', { 4 => 'Int | Undef, Undef' }, 'a method that nothing calls';
    use feature 'class'; no warnings;
    class Point { field $x = 1; field $y; method never ($q) {
        PROBE($x, $y); return $q } }
    P
is_types <<~'P', { 4 => 'Scalar, HashRef' }, 'and in it a parameter may be anything';
    use feature 'class'; no warnings;
    class Point { field $x :param; field $y; method never { $y = {};
        PROBE($x, $y); return } }
    P

for my $case (
    [ 'Point->new;',                       'certain: Required parameter \'x\' is missing for "Point" constructor' ],
    [ 'Point->new(x => 1, z => 2);',       'certain: Unrecognized parameters for "Point" constructor: z' ],
    [ 'Point->new(x => 1)->m;',            "certain: Too few arguments for subroutine 'Point::m' (got 1; expected 2)" ],
    [ 'Point->m(1);',                      'certain: Cannot invoke method "m" on a non-instance' ],
    [ 'Point::m({}, 1);',                  'certain: Cannot invoke method "m" on a non-instance' ],
    [ 'my $p = Point->new(x => 1); my $y = $p->{x};', 'certain: Not a HASH reference' ],
    )
{
    finds "use feature 'class'; no warnings; class Point { field \$x :param; method m (\$v) { return \$v } } $case->[0]", "$case->[1] at FILE line 2.", "a wrong call: $case->[0]";
}

# ---- what a test or a call proves of an object

is_types <<~'P', { 4 => 'ArrayRef', 5 => 'ArrayRef' }, 'an assignment as a test tells what the variable has';
    no warnings; my $r; my $q = @ARGV ? [] : undef; my %h;
    if ($r = $q) {
        PROBE($r) }
    if ($h{a} = $q) { PROBE($h{a}) }
    P
is_types <<~'P', { 4 => 'Int' }, 'but not if the write changed where the path leads';
    no warnings; no strict 'refs'; my $n = 0; my $r; $r = \$r;
    if ($$r = \$n) {
        PROBE($$r) }
    P
is_types <<~'P', { 5 => 'Blessed[Ref[Hash]]', 7 => 'Blessed[Ref[Hash]] | Undef' }, 'a call that failed proves nothing after the eval';
    package Db { sub new { return bless {}, shift } sub run { return 1 } }
    my $db = @ARGV ? Db->new : undef;
    eval { $db->run;
        PROBE($db);
        1 };
    PROBE($db);
    P
is_types <<~'P', { 6 => 'Blessed[Ref[Array]]', 7 => 'Blessed[Ref[Hash]]', 8 => 'Blessed[Ref[Hash]]' }, 'can and isa tell which object it is';
    package Fake { sub new { return bless {}, shift } }
    package Real { sub new { return bless [], shift } sub run { return 1 } }
    package main;
    my $db = @ARGV ? Fake->new : Real->new;
    if ($db->can('run')) { PROBE($db) }
    else { PROBE($db) }
    if ($db->isa('Fake')) { PROBE($db) }
    P
is_types <<~'P', { 4 => 'Blessed[Ref[Hash]]', 5 => 'ArrayRef', 7 => 'ArrayRef', 8 => 'Blessed[Ref[Hash]]' }, 'defined blessed, and reftype eq';
    use builtin qw(blessed reftype); no warnings;
    my $x = @ARGV ? bless({}, 'ARRAY') : [];
    if (defined blessed $x) { PROBE($x) }
    else { PROBE($x) }
    if (reftype($x) eq 'ARRAY') {
        PROBE($x) }
    else { PROBE($x) }
    P
finds <<~'P', q(possible: Can't locate object method "run" via package "Fake" at FILE line 5.), 'a method that one of two classes does not have';
    package Fake { sub new { return bless {}, shift } }
    package Real { sub new { return bless {}, shift } sub run { return 1 } }
    my $db = @ARGV ? Fake->new : Real->new;
    $db->run;
    P

finds 'my $u; warn $u, 1; warn bless({}, "Dog");', 'certain: Use of uninitialized value $u in warn at FILE line 2.', 'warn';

is_types <<~'P', { 4 => 'Undef', 6 => 'Blessed[Ref]', 7 => 'Int', 10 => 'Int' }, 'an empty method gives its arguments in a list, as perl does';
    use experimental 'class'; class Pt { method x {} }
    my $q = Pt->new; my $one = $q->x(3);
    PROBE($one);
    my @all = $q->x(3);
    PROBE($all[0]);
    PROBE($all[1]);
    my $n = 1;
    $_ = [] for $q->x($n);
    PROBE($n);
    P

# foo { LIST } ARGUMENTS: the object is the first that the block gives.
is_types <<~'P', { 3 => 'Str', 4 => 'Int' }, 'an object from a block';
    use feature 'indirect'; package Dog { sub new { return $_[1] } } package main;
    PROBE(scalar(new { 'Dog', 'a' } 2));
    PROBE(scalar(new { 'Dog' } 2));
    P
gives_up <<~'P', 'a method of what a list gives at FILE line 3', 'and from one that may give nothing';
    use feature 'indirect'; package Dog { sub new { return $_[1] } } package main;
    my @l = ('Dog') x @ARGV; new { @l } 'Dog', 2;
    P

gives_up <<~'P', 'can with a name that has a package at FILE line 3', 'can("SUPER::name")';
    package A { sub f { return 1 } } package B { our @ISA = 'A'; sub g {
    return $_[0]->can('SUPER::f') } }
    PROBE(B->g);
    P

is_types <<~'P', { 3 => 'Str', 5 => 'Inf | Int' }, 'a closure in the start of a field writes the field';
    use experimental 'class';
    class A { field $x = 1; field $y = $x + 1; field $f = sub { $x = 'c' }; method get { $f->(); main::PROBE($x);
    1;
    main::PROBE($y) } }
    package main; A->new->get;
    P
is_types <<~'P', { 4 => 'Str | Undef, Blessed[Ref] | Undef' }, 'what ADJUST wrote may be written again before a method that nothing calls';
    use experimental 'class'; my ($n, $last) = (0);
    class A { ADJUST { $n = 1; $last = $self } method z { $n = 'a'; $last = undef } method r {
    main::PROBE($n, $last) } }
    P

done_testing;
