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

is_types <<~'P', { 4 => 'Int, Str', 6 => 'ArrayRef' }, 'a name that a substitution makes';
    sub Bu::AUTOLOAD { my $n = $Bu::AUTOLOAD; $n =~ s/^.*:://; no strict 'refs'; my $as = "Bu::got_$n"; *$as = sub { return $n eq "foo" ? 1 : 2 }; goto &$as }
    our $a_b_c = "x"; my $n = "a-b-c"; $n =~ s/-/_/g; no strict 'refs';
    PROBE(scalar Bu->foo, $$n);
    our $b = []; my $k = @ARGV ? "ab" : "b"; $k =~ s/^a//;
    PROBE($$k);
    P
is_types 'my @x = (1, 2); { local $" = ","; my $s = "@x"; PROBE($s); } local $.; PROBE("@x");', { 2 => 'Str' }, 'local of $" and $.';

# what a reviewer found
is_types <<~'P', { 4 => 'ArrayRef | Str | Undef', 5 => 'ArrayRef | Str | Undef', 6 => 'ArrayRef | Str | Undef' }, 'text that is added to a variable';
    my %h = (ab => 1, abx => [], x => 's'); my $n = 'a'; $n .= 'b'; my $m = 'ab'; $m .= 'x';
    my $u; $u .= 'x'; my $v = @ARGV ? 'a' : 'b'; my $w = 0; if ($n eq 'ab') { $w = $h{$n} }
    PROBE($w);
    PROBE($h{$m});
    PROBE($h{$u});
    P
finds "my \$x = 'x'; \$x .= '5';\nmy \$y = \$x + 1; my \$z = []; \$z .= 'a';", <<~'F', 'and what is wrong with it';
    certain: Reference $z used as a string in concatenation (.) or string at FILE line 3.
    F
gives_up 'my $x = 1; sub lv :lvalue { $x } (lv()) = ([]);', 'a list that an lvalue sub gives.* at FILE line 2', 'an lvalue sub in a list assignment';
gives_up 'my $s = "abc"; sub sb :lvalue { substr($s, 0, 1) } sb() = "zz";', '.* at FILE line 2', 'an lvalue sub that gives a part of a string';
is_types <<~'P', { 4 => 'ArrayRef', 6 => 'HashRef', 8 => 'ArrayRef | Int', 10 => 'CodeRef' }, 'an lvalue sub that gives what another gives';
    my $x = 1; sub in :lvalue { $x } sub out :lvalue { in() }
    out() = [];
    PROBE($x);
    sub ret :lvalue { return in() } ret() = {};
    PROBE($x);
    my @a = (1, 1); sub at :lvalue { my $n = shift; $n > 5 ? at($n - 6) : $a[$n] } at(7) = [];
    PROBE($a[1]);
    $_ = sub { 1 } for out();
    PROBE($x);
    P
is_types <<~'P', { 4 => 'ArrayRef | Undef', 6 => 'HashRef' }, 'a slice that an lvalue sub gives';
    my @a = (1); sub sl :lvalue { @a[0, 3] }
    $_ = [] for sl();
    PROBE($a[3]);
    my %h; sub hs :lvalue { @h{qw(a b)} } sub set { $_[1] = {} } set(hs());
    PROBE($h{b});
    P
gives_up 'package P { sub aa { 1 } } no strict "refs"; my $z = %{"P::"} ? 1 : [];', '.*names of a package at FILE line 2', 'the names of a package, by name';
gives_up 'package P { sub hi { 1 } } no strict "refs"; *{"K::"} = *{"P::"}; my $z = eval { K->hi } // [];', '.*names of a package at FILE line 2', 'a package that gets another name';
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'can, before a method is made';
    package K { } *K::m = sub { 1 } if @ARGV; my $r = 1;
    unless (K->can('m')) { $r = [] }
    PROBE($r);
    P
is_types <<~'P', { 4 => 'Str, Str, Int' }, 'the operators on bits without their feature';
    no feature 'bitwise'; no warnings; my $x = "3"; my $u;
    my ($z, $w, $n) = ($x ^ "4", ~$u, $x | 1);
    PROBE($z, $w, $n);
    P
finds 'no feature "bitwise"; my $x = "ab"; my $y = $x | 1; my $z = $x | "b";', q{certain: Argument $x isn't numeric in bitwise or (|) at FILE line 2.}, 'and a text with a number';
is_types <<~'P', { 6 => 'Int | Undef', 7 => 'Int', 8 => 'Int' }, 'the name that AUTOLOAD gets';
    package P { our $AUTOLOAD; sub DESTROY {} sub AUTOLOAD { my %w = ('K::foo' => 1, 'P::foo' => [], 'P::bar' => 1, 'main::P::bar' => []); $w{$AUTOLOAD} } }
    package K { BEGIN { *K::AUTOLOAD = \&P::AUTOLOAD } }
    sub c { my $c = shift; return $c->foo }
    "@INC K" =~ /(\w+)$/; my $z = eval { c($1) }; $z = 1 if ref $z;
    PROBE($z);
    PROBE(scalar main::P->bar);
    PROBE(scalar '::P'->bar);
    P
gives_up 'package P { use overload "+" => sub { [] } } package K { our @ISA = "P" } my $o = bless {}, "K"; my $z = $o + 1;', '.*overload.* at FILE line 2', 'a parent that overloads, when the program runs';
gives_up 'use List::Util (); my $f = \&List::Util::reduce; my $z = $f->(sub { 1 }, 1, 2);', '.*reduce.* at FILE line 2', 'reduce by a reference';
is +( run_perl( 'use List::Util (); my $f = \&List::Util::reduce; print $f->( sub { 1 }, 1, 2 )', '-MDevel::Rhei' ) )[0], 1, 'and it runs';
finds 'open my $g, "<", \"b\n" or die; my $l = <$g>; close $g;', '', 'a file in memory';
is_types <<~'P', { 4 => 'Blessed[Ref[Hash]]' }, 'a parent that does not, with one that does in the program';
    package Ov { use overload '+' => sub { return [] } } package Pl { }
    package Q { our @ISA = 'Pl' } my $o = bless {}, 'Q';
    PROBE($o);
    P

# A substitution on a known text is made by the module itself, if that is safe.
is_types 'my $s = "ab"; pos($s) = 1; $s =~ s/\G./x/; my %h = (ax => [], xb => 1); PROBE($h{$s});', { 2 => 'ArrayRef | Int | Undef' }, 'one that starts where the last match ended';
finds 'if (@ARGV > 5) { my $t = "a" x 1 . "aaaaaaaaaaaaaaaaaaaaaaaaaaaaab"; $t = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaab"; $t =~ s/^(a|a?)+\1*$/x/; }', '', 'one that would take too long';
is( ( run_perl( 'our $REGERROR; print defined $REGERROR ? 1 : 0; my $s = "ab"; $s =~ s/a(*FAIL:zz)|q/x/;', '-MDevel::Rhei' ) )[0], '0', 'one that sets a variable' );

# perl takes a reference to a variable that has a glob in it for one to that glob.
is_types "my \$b = *STDOUT; my \$r = \\\$b;\nPROBE(\$r); \$b = 1;\nPROBE(\$r); \$b = *STDOUT if \@ARGV;\nPROBE(\$r);", { 3 => 'GlobRef', 4 => 'ScalarRef', 5 => 'GlobRef | ScalarRef' }, 'a reference to a glob in a variable';
is_types "my \$b; my \$r = \\\$b; INIT { \$b = *STDOUT }\nPROBE(\$r);", { 3 => 'GlobRef | ScalarRef' }, 'from an INIT block';
is_types "our \@x = (1, 2); my \$b = *x; my \$r = \\\$b; *\$r = ['a'];\nPROBE(\$x[0]);", { 3 => 'Str' }, 'an assignment through it';
gives_up 'our (@x, @y); my $b = *x; my $r = \$b; *y = $r; PROBE($y[0]);', 'a glob that gets a reference to a glob in a variable at FILE line 2', 'and to a glob';

is_types <<~'P', { 5 => 'Int | Undef, Int | Undef', 7 => 'Inf | Int | Undef' }, 'what an assignment through a sub that gives one of two variables gives';
    our ($g, $h);
    sub two :lvalue { @ARGV ? $g : $h }
    my ($x) = (two() = 1); my $y = two() = 2;
    PROBE($x, $y);
    $g = $h = undef; sub adds { two() += 1 } my ($z) = adds();
    PROBE($z);
    P

# A name that code which perl calls gives to something else stays with it.
is_types <<~'P', { 6 => 'Str | Undef, Str | Undef', 7 => 'Str' }, 'a glob that a handler assigns to';
    my $c; our ($d, @e, @f);
    sub f { return 1 }
    $SIG{USR1} = sub { *d = \$c; *e = \@f; no warnings; *f = sub { return [] } };
    kill USR1 => $$ if @ARGV; $c = 'a'; @f = ('b');
    PROBE($d, $e[0]);
    PROBE($c);
    P
is_types <<~'P', { 5 => 'ArrayRef | Int' }, 'a sub that a handler makes';
    sub f { return 1 }
    $SIG{USR1} = sub { no warnings; *f = sub { return [] } };
    kill USR1 => $$ if @ARGV;
    PROBE(scalar f());
    P
is_types <<~'P', { 6 => 'Str | Undef' }, 'an object that does it at its end';
    my $c; our $d;
    package A { sub new { bless {} } sub DESTROY { *main::d = \$c } sub d { $d } }
    { my $o = A->new }
    $c = 'a';
    PROBE(A::d());
    P
is_types <<~'P', { 4 => 'Undef' }, 'and one that is local';
    my $c = 1; our $d;
    $SIG{USR1} = sub { local *d = \$c; my $x = $d };
    PROBE($d);
    P

# A sub that is only declared, or not there at all: perl calls the AUTOLOAD of its package.
for my $name (qw(foo bar)) { for my $how ( '&$n()', '$n->()', 'sub { goto &$n }->()' ) {
    gives_up "package A { sub foo; our \$AUTOLOAD; sub AUTOLOAD { return \$AUTOLOAD } } no strict 'refs';\nmy \$n = 'A::$name'; say $how; PROBE(1);",
    'a call of a sub that is not there, which AUTOLOAD may get at FILE line 3', "$how of A::$name";
} }
gives_up "package A { sub foo; }\nmy \$c = *A::foo{CODE}; say 1 if \$c;", 'a reference to a sub that is not of this program at FILE line 3', '*f{CODE} of a sub that is only declared';

done_testing;
