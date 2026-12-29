# ABOUTME: Globs, lvalue subs, and names that are made when the program runs.
# ABOUTME: Another sub, scalar, array or hash for a name; and where the check stops.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

# a glob gets something
is_types <<~'P', { 4 => 'ArrayRef', 5 => 'Undef', 6 => 'ArrayRef' }, 'a scalar gets another name';
    our ($x, $y) = (1, []); *x = \$y;
    my $z = 1;
    PROBE($x); $y = undef;
    PROBE($x); $x = [];
    PROBE($y);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Str', 5 => 'ArrayRef' }, 'arrays and hashes, and each apart';
    our (@l, %h, $h) = 1; my @m = (1, 's'); *l = \@m; *h = { a => 's' }; $h = [];
    PROBE($l[0]);
    PROBE($h{a});
    PROBE($h);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef' }, 'a sub gets another body';
    no warnings 'redefine'; sub f { return 1 } my $was = f();
    PROBE($was); *f = sub { return [] }; my $is = f();
    PROBE($is);
    P
is_types <<~'P', { 3 => 'Int', 5 => 'Str' }, 'a sub that has no body before';
    *g = sub { return 1 }; my $x = g();
    PROBE($x);
    no warnings 'redefine'; *g = sub { return 's' } if @ARGV; my $y = g();
    PROBE($y);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef' }, 'local of a glob';
    our $x = []; sub show { return $x } { local *x = \5; our $y = show();
    PROBE($y) } my $z = show();
    PROBE($z);
    P
is_types <<~'P', { 3 => 'Undef, Int', 4 => 'Int, Int' }, 'local without a value hides all of them';
    our $x = 1; our @x = (1, 2); { local *x; my $n = @x;
    PROBE($x, $n) } my $m = @x;
    PROBE($x, $m);
    P
is_types <<~'P', { 4 => 'Str', 6 => 'Int' }, 'local of a sub';
    no warnings 'redefine'; sub f { return 1 }
    { local *f = sub { return 's' }; my $x = f();
    PROBE($x) }
    my $y = f();
    PROBE($y);
    P
is_types <<~'P', { 4 => 'Str', 5 => 'Int' }, 'a method gets another body';
    package A { sub new { return bless {}, shift } sub m { return 1 } }
    my $o = A->new; my $before = $o->m; no warnings 'redefine'; *A::m = sub { return 's' }; my $after = $o->m;
    PROBE($after);
    PROBE($before);
    P
is_types <<~'P', { 4 => 'Int' }, 'a method that is made';
    package A { sub new { return bless { size => 1 }, shift } }
    *A::size = sub { return $_[0]{size} }; my $o = A->new;
    PROBE($o->size);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef' }, 'a glob that gets a glob';
    our $x = []; our $y = 1; sub y { return [] } *x = *y;
    PROBE($x); my $z = x();
    PROBE($z);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'one or the other';
    our $x = 1; my $y = []; *x = \$y if @ARGV;
    PROBE($x);
    P

is_types <<~'P', { 4 => 'ArrayRef | Str, ArrayRef | Str' }, 'accessors of a class';
    package Q { for my $n (qw(a b)) { no strict 'refs'; *{$n} = sub { my $s = shift; $s->{$n} = shift if @_; $s->{$n} } } sub new { bless { a => 1, b => [] }, shift } }
    my $o = Q->new; $o->a('s');
    PROBE(scalar $o->a, scalar $o->b);
    P
finds 'package Q { for my $n (qw(a b)) { no strict "refs"; *{$n} = sub { 1 } } } Q->a; Q->c;', q(certain: Can't locate object method "c" via package "Q" at FILE line 2.), 'and one that no loop makes';
# references to globs, and *x{THING}
finds 'our @x = (1); my $g = \*x; my @y = @$g;', 'certain: Not an ARRAY reference at FILE line 2.', 'a reference to a glob is none to its array';
is_types 'our @x = (1); my $g = *x; my @y = @$g; PROBE($y[0]);', { 2 => 'Int' }, 'and the glob itself leads there';
is_types <<~'P', { 3 => 'Str', 4 => 'Int, Int' }, 'through a reference to a glob';
    our $x = 1; our @x = (1); my $g = \*x; ${*$g} = 's'; push @{*$g}, 2;
    PROBE($x); my $n = @{*$g};
    PROBE($x[0], $n);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef' }, 'a glob in a variable gets something';
    our $x = []; my $g = \*x; my $y = 1; { local *$g = \$y; our $z = $x;
    PROBE($z) }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'ArrayRef, HashRef, CodeRef', 4 => 'Str, Str', 5 => 'Int' }, 'the parts of a glob';
    our @x = (1); our %x = (a => 1); sub x { return 1 }
    PROBE(*x{ARRAY}, *x{HASH}, *x{CODE});
    PROBE(*x{NAME}, *x{PACKAGE});
    PROBE(*x{ARRAY}[0]);
    P
is_types <<~'P', { 2 => 'Ref | Undef', 3 => 'Ref | Undef' }, 'a handle of a glob';
    PROBE(*STDOUT{IO});
    PROBE(*NONE{IO});
    P

# lvalue subs
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef', 5 => 'ArrayRef' }, 'a sub that gives a place';
    my $x = 1; sub at :lvalue { $x } my $was = at();
    PROBE($was); at() = [];
    PROBE($x); my $now = at;
    PROBE($now);
    P
is_types <<~'P', { 3 => 'Str', 4 => 'Int' }, 'an element, and a method';
    my %h; sub in :lvalue { $h{ $_[0] } } in('a') = 's'; my $n = 'a';
    PROBE($h{a}); package O { sub new { return bless { n => undef }, shift } sub n :lvalue { $_[0]{n} } } my $o = O->new; $o->n = 5;
    PROBE($o->n);
    P
is_types <<~'P', { 3 => 'Inf | Int', 4 => 'Inf | Int' }, 'operators that change the place';
    my $x = 1; sub at :lvalue { $x } at()++; at() += 2;
    PROBE($x); my $copy = at(); $x = [];
    PROBE($copy);
    P

# names that are made when the program runs
is_types <<~'P', { 3 => 'Int', 4 => 'Str' }, 'a scalar and an array by name';
    no strict 'refs'; our $x = 1; our @x = ('s'); my $n = 'x'; my $y = $$n;
    PROBE($y); my $z = ${ "main::$n" }[0];
    PROBE($z);
    P
is_types <<~'P', { 5 => 'Int, Int, Inf | Int' }, 'accessors that a loop makes';
    package P { sub new { return bless { x => 1, y => 2 }, shift } }
    for my $name (qw(x y)) { no strict 'refs'; *{"P::$name"} = sub { return $_[0]{$name} } }
    my $p = P->new; my $s = $p->x + 1;
    PROBE($p->x, $p->y, $s);
    P
is_types <<~'P', { 4 => 'Int', 5 => 'Str' }, 'subs by name';
    no strict 'refs'; sub one { return 1 } sub two { return 's' }
    my $n = 'one'; my $x = &$n(); my $f = \&{'two'}; my $m = 'two';
    PROBE($x);
    PROBE(&{ \&$m }());
    P
is_types <<~'P', { 3 => 'Str' }, '@ISA and $VERSION by name';
    package Base { our $VERSION = '1.0'; sub m { return 1 } } no strict 'refs'; my $c = 'Kid'; push @{ $c . '::ISA' }, 'Base'; my $v = ${ $c . '::VERSION' } // ${ 'Base::' . 'VERSION' };
    PROBE($v);
    P
is_types <<~'P', { 3 => 'Int' }, 'a name in a hash';
    my %to = (a => 'one', b => 'two'); no strict 'refs'; for my $k (keys %to) { *{ 'main::' . $to{$k} } = sub { return 1 } } my $x = one();
    PROBE($x);
    P

# subs that are not of this program, and files
is_types <<~'P', { 3 => 'Int' }, 'a reference to a sub in C';
    use List::Util (); my $f = \&List::Util::max; my $x = $f->(1, 2);
    PROBE($x);
    P

# where it stops
gives_up 'no strict "refs"; our $x = 1; my $n = $ARGV[0] // "x"; $$n = [];', 'a name that is made at run time at FILE line 2', 'any name';
gives_up 'our $x = 1; my $r = $ARGV[0] ? \1 : shift; *x = $r;', '.* at FILE line 2', 'a glob gets what is not known';
gives_up 'package A { sub new { return bless {}, shift } } *A::DESTROY = sub { return 1 }; my $o = A->new;', '.*DESTROY.* at FILE line 2', 'a DESTROY that is made at run time';

is_types <<~'P', { 4 => 'Str', 5 => 'Int' }, 'an AUTOLOAD of a class that is not known';
    sub foo_of { my $c = shift; return $c->foo }
    sub Au::AUTOLOAD {
        PROBE($Au::AUTOLOAD); my $n = $Au::AUTOLOAD; no strict 'refs'; *$n = sub { 3 }; goto &$n }
    "@INC" =~ /(.*)/; PROBE(scalar eval { foo_of($1) } // 1);
    P
is_types <<~'P', { 4 => 'Int' }, 'a glob that the program gave to a sub';
    our @g = (1); my $g = *g;
    sub first_of { my $x = shift; return $x->[0] }
    PROBE(first_of($g));
    P

done_testing;
