# ABOUTME: Tests what the check says of references: to variables, to nested data and to subs.
# ABOUTME: Each program also runs, to hold the types against the values that perl has.
use v5.44;
use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";
use Run;

sub finds ( $code, $want, $name ) {
    my ( undef, $err ) = run_perl( "use v5.44;\n$code", '-c', '-MDevel::Rhei' );
    is [ $err =~ /^((?:certain|possible): .*)$/mg ], [$want], $name;
}

# to scalars
is_types 'my $x = 1; my $r = \$x; $$r = []; PROBE($r, $x, $$r);', { 2 => 'ScalarRef, ArrayRef, ArrayRef' }, 'a write through a reference';
is_types <<~'P', { 5 => 'ArrayRef | Undef, HashRef', 7 => 'ArrayRef' }, 'sort by a sub that takes its two values as arguments';
    our ($saw, $w); $a = {};
    sub by : prototype($$) { my ($p, $q) = @_; $saw = $p; $w = $a; return 0 }
    my @s = sort by @ARGV > 5 ? () : ([], []);
    PROBE($saw, $a);
    my $f = \&by; my @t = sort $f @{[ [], [] ]};
    PROBE($t[0]);
    P

is_types <<~'P', { 3 => 'Undef, False, Int', 6 => 'False | True', 7 => 'CodeRef' }, 'asking whether a sub is there';
    my $f; no warnings; my $n = 1;
    my $is = defined &$f; PROBE($f, $is, $n);
    sub g { } my $g = \&g;
    my $m; my $has = defined &{ $m = $g };
    PROBE($has);
    PROBE($m);
    P
finds "my \$f;\nif (defined &\$f) { }", 'certain: Use of uninitialized value $f in subroutine dereference at FILE line 3.', 'and of undef';
finds "my \$f = [];\nif (defined &\$f) { }", 'certain: Not a subroutine reference at FILE line 3.', 'and of an array';

is_types <<~'P', { 2 => 'Int, Int, Undef', 4 => 'Int, Undef', 6 => 'Int | Undef' }, 'a range that perl made when it compiled';
    my @r = 1 .. 3; PROBE($r[0], $r[2], $r[3]);
    my ($x, $y) = 1 .. 1;
    PROBE($x, $y);
    my @many = 1 .. 100;
    PROBE($many[80]);
    P

is_types <<~'P', { 3 => 'ScalarRef | Undef', 4 => 'Undef', 5 => 'Str' }, 'what delete gives, though nothing was there';
    my %h; my $r = \delete $h{a};
    my ($q) = @ARGV > 5 ? () : \(delete @h{"a", "b"}); PROBE($q);
    PROBE($$r);
    $$r = "a"; PROBE($$r);
    P

is_types <<~'P', { 4 => 'ArrayRef | Int, ArrayRef | Int' }, 'one of two variables is written';
    my ($x, $y) = (1, 2); my $r = @ARGV ? \$x : \$y;
    $$r = [];
    PROBE($x, $y);
    P
is_types 'my $x; $$x = 5; PROBE($x, $$x);', { 2 => 'ScalarRef, Int' }, 'a write through undef makes a scalar';
is_types <<~'P', { 3 => 'ArrayRef', 4 => 'HashRef', 5 => 'Int, Undef' }, 'a reference to an element';
    my (%h, @a); my $r = \$h{x}; $$r = []; my $s = \$a[1]; $$s = {};
    PROBE($h{x});
    PROBE($a[1]);
    PROBE(scalar(@a), $a[0]);
    P
is_types 'my $r = \"abc"; my $s = \1; PROBE($$r, $$s, $s);', { 2 => 'Str, Int, ScalarRef' }, 'a reference to a constant';
is_types 'my @l = (1, 2); for my $x (@l) { my $r = \$x; $$r = [] } PROBE($l[0]);', { 2 => 'ArrayRef | Int' }, 'a reference to the variable of a foreach';
is_types 'my @r; for (1 .. 2) { my $x = 1; push @r, \$x; } ${$r[0]} = []; my $y = ${$r[1]}; PROBE($y);', { 2 => 'ArrayRef | Int' }, 'a variable of each turn';
is_types 'my $x = 1; my $r = \$x; my $s = \$r; $$$s = "a"; PROBE($x, ref $s);', { 2 => 'Str, Str' }, 'a reference to a reference';

# to arrays and hashes
is_types <<~'P', { 3 => 'ArrayRef, Str, Undef', 5 => 'Int', 7 => 'HashRef, Int' }, 'nested data';
    my $d = { list => [1, 'abc', undef], n => { m => 5 } };
    PROBE($d->{list}, $d->{list}[1], $d->{list}[2]);
    my $n = $d->{n};
    PROBE($n->{m});
    $d->{n}{deep}{er}[2] = 7;
    PROBE($n->{deep}, $n->{deep}{er}[2]);
    P
is_types 'my @a = (1); my $r = \@a; push @$r, "abc"; $r->[0] = {}; PROBE($a[0], $a[1], scalar(@$r), $#$r, $#{$r});', { 2 => 'HashRef, Str, Int, Int, Int' }, 'an array by two names';
is_types 'my $r = { a => 1 }; my $s = $r; $s->{a} = []; delete $s->{b}; PROBE($r->{a}, exists $r->{b});', { 2 => 'ArrayRef, False' }, 'a hash by two names';
is_types 'my $x; my $y = $x->{a}{b}; my $z; push @$z, 1; my $w; for (@$w) { } PROBE($x, $x->{a}, $y, $z, $z->[0], $w);', { 2 => 'HashRef, HashRef, Undef, ArrayRef, Int, ArrayRef' }, 'looking inside undef makes a container';
is_types 'my $r = [1, 2]; @$r = ("abc", {}); my %h = %{ { a => 1 } }; PROBE($r->[0], $r->[1], $h{a}, @$r[0], $r->@*);', { 2 => 'Str, HashRef, Int, Str, HashRef | Str' }, 'whole ones through a reference';
is_types <<~'P', { 3 => 'Str', 5 => 'Int', 6 => 'Str' }, 'a list of records';
    my @all = ({ n => 1, s => 'abc' }, { n => 2, s => 'def' });
    PROBE(map { $_->{n}, $_->{s} } @all);
    for my $one (sort { $a->{n} <=> $b->{n} } @all) {
        PROBE($one->{n});
        PROBE($one->{s}); }
    P
is_types 'my %h; push @{$h{x}}, 1; $h{y}{$_}++ for 1 .. 3; PROBE($h{x}[0], $h{y}{2}, $h{y}{4});', { 2 => 'Int, Int | Undef, Int | Undef' }, 'groups and counts';
is_types <<~'P', { 4 => 'ArrayRef', 5 => 'ArrayRef | Undef' }, 'what is followed was a reference';
    my $r = @ARGV ? [1] : undef;
    eval { my @copy = @$r;
        PROBE($r); };
    PROBE($r);
    P
is_types <<~'P', { 3 => 'ArrayRef, Int', 5 => 'HashRef, Int' }, 'the kind of a reference is tested';
    my $r = @ARGV ? [1] : { a => 1 }; if (ref $r eq 'ARRAY') {
        PROBE($r, $r->[0]);
    } else {
        PROBE($r, $r->{a});
    }
    P

# to subs
is_types 'my $f = sub { return $_[0] }; PROBE($f, $f->(1), &$f("a"), &{$f}([]));', { 2 => 'CodeRef, Int, Str, ArrayRef' }, 'a call of a reference';
is_types 'sub f { return "abc" } my $f = \&f; my %do = (x => \&f, y => sub { 1 }); PROBE($f->(), $do{x}->(), $do{y}->(), $do{@ARGV ? "x" : "y"}->());', { 2 => 'Str, Str, Int, Str' }, 'a table of subs';
is_types <<~'P', { 3 => 'Int', 5 => 'ArrayRef' }, 'a closure writes when it is called';
    my $x = 1; my $f = sub { $x = [] };
    PROBE($x);
    $f->();
    PROBE($x);
    P
is_types 'sub counter { my $n = shift; return sub { return $n++ } } my $c = counter(1); my $d = counter(5); $c->(); PROBE($c->(), $d->());', { 2 => 'Int, Int' }, 'each closure has its own variables';
is_types 'sub keep { my $v = shift; return sub { return $v } } my $c = keep(1); my $d = keep([]); PROBE($d->(), $c->());', { 2 => 'ArrayRef, Int' }, 'and what they were given stays apart';
is_types 'my @subs; for my $v (1, "a") { push @subs, sub { $v } } PROBE($subs[0]->());', { 2 => 'Str' }, 'a closure over the variable of a loop';
is_types 'my $f; $f = sub { my $n = shift; return $n < 1 ? "end" : $f->($n - 1) }; PROBE($f->(3));', { 2 => 'Str' }, 'a closure that calls itself';
is_types 'use feature "current_sub"; my $f = sub { my $n = shift; return $n < 1 ? [] : __SUB__->($n - 1) }; PROBE($f->(2));', { 2 => 'ArrayRef' }, 'by __SUB__';
is_types 'sub each_one { my $f = shift; $f->($_) for @_; return } my $sum = 0; each_one(sub { $sum = [] }, 1, 2); PROBE($sum);', { 2 => 'ArrayRef' }, 'a sub that is given to a sub';
is_types 'my $by = sub { $b <=> $a }; my @l = sort $by 3, 1, 2; PROBE(@l);', { 2 => 'Int' }, 'a sort by a sub in a variable';
is_types 'my sub add { return $_[0] + 1 } PROBE(add(2));', { 2 => 'Inf | Int' }, 'a my sub';

# state
is_types <<~'P', { 3 => 'Int', 4 => 'Str' }, 'a state variable is given its value once';
    sub f { state $n = 5; my $was = $n; $n = 'abc'; return $was }
    PROBE(f());
    PROBE(f());
    P
is_types 'my $c = @ARGV; sub f { state $v = 1 if $c; return $v } PROBE(f());', { 2 => 'Int | Undef' }, 'or not at all';
is_types 'sub f { state @l = (1); push @l, "a"; return scalar(@l), $l[0], $l[1] } f(); PROBE(f());', { 2 => 'Str' }, 'a state array';
is_types 'my @f = map { sub { state $n = 1; my $was = $n; $n = []; return $was } } 1, 2; $f[0]->(); PROBE($f[1]->());', { 2 => 'ArrayRef | Int | Undef' }, 'each closure has its own';

# what cannot be right
finds 'my $r = { a => 1 }; my $x = $r->[0];', 'certain: Not an ARRAY reference at FILE line 2.', 'a hash read as an array';
finds 'my $r = "names"; my @l = @$r;', q(certain: Can't use string ("names") as an ARRAY ref at FILE line 2.), 'a name read as an array';
finds 'my $r; my @l = @$r;', q(certain: Can't use an undefined value as an ARRAY reference at FILE line 2.), 'undef read as an array';
finds 'my $r = @ARGV ? [] : undef; my @l = @$r;', q(possible: Can't use an undefined value as an ARRAY reference at FILE line 2.), 'maybe undef';
finds 'my $f = []; $f->();', 'certain: Not a CODE reference at FILE line 2.', 'an array that is called';

# where nothing is known
is_types <<~'P', { 3 => 'Scalar, Scalar', 5 => 'ArrayRef | Int' }, 'a reference from outside may lead to what was put there';
    sub never { my $r = shift; $r->{a} = 1;
        PROBE($r->{b}, $r->{a}); my $x = 1; $r->{x} = \$x;
        ${ $r->{y} } = [];
        PROBE($x); }
    P
is_types 'sub never { my $f = shift; my $x = 1; my $y = 1; $f->(\$x); PROBE($x, $y) }', { 2 => 'Scalar, Int' }, 'a sub from outside may write what it is given';
gives_up 'no strict "refs"; my $n = "x"; my @l = @$n;', 'a name that is made at run time at FILE line 2', 'a name in a string';

done_testing;
