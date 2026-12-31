# ABOUTME: What the core modules showed: findings that were false, and those that must stay.
# ABOUTME: Of a value from outside nothing is said, also if the program gave it away before.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

finds 'sub keep { $_[0][0] = $_[1] } sub f { my $x = shift; keep($x, undef) } sub g { return "a" . shift }', '', 'an undef that was kept outside';
finds 'sub keep { $_[0][0] = $_[1] } sub f { my $x = shift; keep($x, "abc") } sub g { return 1 + shift }',   '', 'a word that was kept outside';
finds 'sub keep { $_[0][0] = $_[1] } sub f { my $x = shift; keep($x, "abc") } sub g { return shift->{a} }',  '', 'and as a reference';
finds 'sub keep { $_[0][0] = $_[1] } sub f { my $x = shift; keep($x, []) } sub g { return 1 + shift }',      '', 'a reference that was kept outside';

finds "sub f {\n my \$x; return \$x . 1 }", q{certain: Use of uninitialized value $x in concatenation (.) or string at FILE line 3.}, 'one of its own is still found';

finds <<~'P', '', 'AUTOLOAD that nothing calls has a name';
    package P; our $AUTOLOAD;
    sub AUTOLOAD { my $n = $AUTOLOAD; $n =~ s/^.*:://; return $_[0]{$n} }
    sub DESTROY { }
    P

is_types <<~'P', { 3 => 'Str' }, 'and that is a string';
    package P; our $AUTOLOAD; sub DESTROY { }
    sub AUTOLOAD { PROBE($AUTOLOAD) }
    P

finds q{sub ok { shift->{ok} } sub num { shift->{num} } sub f { my $self = shift; if ($self->num) { return $self->ok } return 1 }}, q{}, q{a `my` that gets its value at once, in a sub that may call itself};
finds q{sub ok { shift->{ok} } sub num { shift->{num} } sub f { my ($self) = @_; if ($self->num) { return $self->ok } return 1 }}, q{}, q{and one in a list};
finds "sub ok { shift->{ok} } sub f { my \$n;\n my \$self = shift; \$self->ok; return \"a\$n\" }",
    q{certain: Use of uninitialized value $n in concatenation (.) or string at FILE line 3.}, q{and one that gets none};

# ---- what a test proved, after a call

is_types <<~'P', { 5 => 'Str', 7 => 'Str | Undef' }, 'a call that runs another match gives the groups back, one that may run the same match does not';
    sub other { return "zz" =~ m{(q)|z} }
    sub walk { my ($t, $n) = @_; $t =~ m{x(\d)|y} or return; return unless defined $1;
    other();
    PROBE($1);
    walk("y", 0) if $n;
    PROBE($1); return }
    walk("x1", 1);
    P

is_types <<~'P', { 4 => 'Str | Undef' }, 'the same match, by way of a reference in another sub';
    my $again; sub step { $again->("y", 0); return }
    sub walk { my ($t, $n) = @_; $t =~ m{x(\d)|y} or return; return unless defined $1; step() if $n;
    PROBE($1); return }
    $again = \&walk; walk("x1", 1);
    P

is_types <<~'P', { 4 => 'Str', 6 => 'Str' }, 'a group that always takes part';
    sub walk { my ($t, $n) = @_; $t =~ m{(x|y)} or return;
    walk("y", 0) if $n;
    PROBE($1);
    { "zz" =~ m{(q)|z} }
    PROBE($1); return }
    walk("x1", 1);
    P

is_types <<~'P', { 3 => 'Str', 4 => 'Str | Undef' }, 'a block gives the groups back too, but not if it runs the same match';
    my $t = "x1"; for my $n (1, 2) { "x2" =~ m{x(\d)|y} or die; defined $1 or die; { "zz" =~ m{(q)|z} }
    PROBE($1); } sub w { my ($s, $n) = @_; $s =~ m{x(\d)|y} or return; defined $1 or return; { w("y", 0) if $n }
    PROBE($1); return } w("x1", 1);
    P

is_types <<~'P', { 5 => 'Int', 7 => 'Int | Undef' }, 'an element, after a sub that does not write it and one that does';
    my %h = @ARGV ? (a => 1, b => undef) : (a => undef, b => 2); my $k = @ARGV ? "a" : "b"; my $n = 0;
    sub count { $n++; return } sub lose { $h{$k} = undef if $n > 1; return }
    die unless defined $h{$k}; count();
    PROBE($h{$k});
    lose();
    PROBE($h{$k});
    P

finds <<~'P', '', 'a variable that a sub makes anew each time, where subs call each other through objects of any class';
    sub dirs { my ($x, $y); $x = "a"; $y = "b"; return ($x, $y) }
    sub one { my $o = shift; my ($p, $q) = dirs(); $o->two; return "$p$q" }
    sub two { my $o = shift; my $c; $c = shift  ? "c" : "d"; $o->one; my ($p) = dirs(); return "$c$p" }
    P

# ---- what a sub that nothing calls gets may be what the program gave away, but nobody says so

finds q{our @E = ("abc"); our %T = (ALL => \@E); sub f { my $d = shift; return grep { $_->{fail} } @{ $d->{e} } }}, q{}, q{an element of what may be an array of the program};
finds q{our $r = qr{x}; sub f { return shift->name }}, q{}, q{a method of what may be a pattern of the program};
finds "our \$r = qr{x};\nsub f { return \$r->name }", q{possible: Can't locate object method "name" via package "Regexp" at FILE line 3.}, q{and the pattern itself is still found};
finds "our \@E = (\"abc\");\nsub f { return \$E[0]{fail} }", q{possible: Can't use string ("abc") as a HASH ref at FILE line 3.}, q{and the array itself};

# ---- and what the program itself shows

is_types <<~'P', { 4 => 'Int, Int', 6 => 'Int | Undef', 8 => 'Str, Int | Undef' }, 'the body of do { } while runs once at least';
    my ($c, $d, $e); my $n = @ARGV;
    do { $c = $n } while ($n-- > 0); do { $d = 2 } until $n < 3;
    PROBE($c, $d);
    $e = 1 while $n-- > 2;
    PROBE($e);
    my ($x, $y); do { $x .= "a"; $x =~ m{(b)}; $y = 1 if $n > 5 } while $n-- > 0 && $x;
    PROBE($x, $y);
    P

is_types <<~'P', { 6 => 'Str', 9 => 'Str | Undef' }, 'a comment after a group in a pattern';
    my $t = "ab";
    $t =~ m{(a*)   # what (it)? takes
        b
    }x or die;
    PROBE($1);
    $t =~ m{(z)   # ?
        ? a}x;
    PROBE($1);
    P

finds "sub f { my (\$e, \$v, \$o) = \@_[0 .. 2]; \$o ||= 0; return 1 + \$o } sub g { return f(\"a b\", 1) }", q{}, q{a slice of known places, written as a range};

is_types <<~'P', { 4 => 'Str', 5 => 'Str, Int', 7 => 'Str, Undef', 9 => 'Str', 10 => 'Str', 12 => 'Undef', 14 => 'Str', 15 => 'Str', 16 => 'Str', 17 => 'Str' }, 'what a test of the number of elements tells';
    my @a = @ARGV;
    die if @a < 1;
    PROBE($a[0]);
    if (@a == 3) { PROBE($a[2], scalar @a) }
    if (@a <= 2) {
        PROBE($a[0], $a[2]);
    }
    if (@a != 2) { PROBE($a[0]) }
    else { PROBE($a[1]) }
    if (@a > 3) { }
    else { PROBE($a[3]) }
    my @b = @ARGV;
    if (@b >= 2) { PROBE($b[1]) }
    if (@b > 1) { } elsif (@b) { PROBE($b[0]) }
    if (@b == 0) { } else { PROBE($b[0]) }
    if (!(@b < 2)) { PROBE($b[1]) }
    P

finds 'sub f { die if @_ < 2; push @_, undef if @_ < 3; push @_, $_[1] if @_ < 4; push @_, {} while @_ < 6; return $_[1] ne $_[3] }', q{}, q{arguments put on the end if they are missing};
finds 'sub f { my @e; foreach my $x (@_) { if (ref($x || q{}) eq q{ARRAY}) { push @e, @$x } elsif (ref($x // 0) eq q{HASH}) { push @e, %$x } } return @e } f(q{a});', q{}, q{ref($x || "") is of $x};

# ---- calls that share a state, as those of a sub that nothing calls do

is_types <<~'P', { 6 => 'Int' }, 'a sub that is read for calls nobody sees, and calls itself';
    sub f {
        my $new;
        return 1 if !$_[0];
        $new = 5; f();
        PROBE($new);
    }
    P

finds 'sub f { my $x = shift; my $new; return 1 if !$x; $new = [1]; f($x - 1); return bless $new }', q{}, q{its variable, after an inner call that left before it had a value};
finds 'sub mr { my ($p, $t) = @_; my $y = $t->{type}; return $p->cf->new } sub cf { my () = @_ } sub new { return bless({}, shift)->_i(@_) } sub _i { return $_[0] }', q{}, q{the arguments of one sub are not those of another that the same call may run};
is_types 'sub note { return } ' . join( ' ', map "sub n$_ { my \$l; note(\$_[0]); \$l = 3; note(1); PROBE(\$l); return \$l + 1 } n$_(\$_) for 1, 2;", 1 .. 30 ), { 2 => join '|', ('Int') }, q{what a sub has for itself is as before after a call of a sub that is called often};

# ---- == of two references asks if they are the same thing

finds "my \$x = [];\nmy \$y = \$ARGV[0] ? \$x : {};\nprint 1 if \$x == \$y;\nprint 2 if \\&main::f != \$y; sub f { }", q{}, q{two references};
finds "my \$x = [];\nprint 1 if \$x == 3;",  q{certain: Reference $x used as a number in numeric eq (==) at FILE line 3.}, q{a reference and a number};
finds "sub f { my \$x = [];\nreturn \$x == shift }",  q{}, q{and what may be one};
finds "my \$x = [];\nprint 1 if \$x == undef;",  q{certain: Reference $x used as a number in numeric eq (==) at FILE line 3.} . "\n" . q{certain: Use of uninitialized value in numeric eq (==) at FILE line 3.}, q{and undef};

# ---- what cannot be read, and all the causes of that

gives_up 'my $x = "a"; $x = eval "1"; $x = reset "z";', 'no rule for entereval at FILE line 2', 'only the first cause is said';

sub causes ( $code, $want, $name ) {
    my ( undef, $err, $status ) = Run::run_perl( "use v5.44;\n$code", '-c', '-MDevel::Rhei=PROBE,-causes' );
    is( [ $err =~ /^FILE types not checked: (.*)\.$/mg ], $want, $name );
    unlike( $err, qr/types OK|PROBE\(|syntax OK|^(?:certain|possible)/m, "$name: and nothing else is said" );
    is( $status >> 8, 2, "$name: status 2" );
}
causes "my \$x = eval '1';\nreset 'z';\nmy \$y = 1 + undef;\nPROBE(\$y);", [ 'no rule for entereval at FILE line 2', 'no rule for reset at FILE line 3' ], 'two causes';
causes "sub f { eval '1' }\nf();\nf();\nreset 'z';", [ 'no rule for entereval at FILE line 2', 'no rule for reset at FILE line 5' ], 'a cause in a sub is said once';
causes "sub f { eval '1' }\nsub g { reset 'z' }", [ 'no rule for entereval at FILE line 2', 'no rule for reset at FILE line 3' ], 'in subs that nothing calls';
causes "my \$x = eval(eval('1') . 'a');", ['no rule for entereval at FILE line 2'], 'one in another, on one line';
causes "my \$x = eval(reset('z'));", [ 'no rule for entereval at FILE line 2', 'no rule for reset at FILE line 2' ], 'one in another';
causes "/a(?{ 1 })/;\nreset 'z';", [ 'code in a pattern at FILE line 2', 'no rule for reset at FILE line 3' ], 'one that shows while perl compiles';
{
    my ( undef, $err ) = Run::run_perl( "use v5.44;\nmy \$x = 1; PROBE(\$x);", '-c', '-MDevel::Rhei=PROBE,-causes' );
    is $err, "PROBE(Int) at FILE line 2.\nFILE types OK\nFILE syntax OK\n", 'and without a cause the answer is as always';
}

causes "sub f :lvalue { my \$x }\nsub g { reset 'z' }\neval '1';", [ 'no rule for entereval at FILE line 4', 'no rule for reset at FILE line 3' ], 'a sub that cannot be read at all, and what follows';
causes "my \$f = \"g\$ARGV[0]\";\nno strict 'refs';\n&\$f(1);", ['a name that is made at run time at FILE line 4'], 'a call has one cause';

causes "no strict 'refs';\nfor (\@{\"a\$ARGV[0]\"}) { reset 'z' }", [ 'a name that is made at run time at FILE line 3', 'no rule for reset at FILE line 3' ], 'the list of a loop, and its body';
causes "if (\$ARGV[0] .. \$ARGV[1]) { }", ['no rule for flip at FILE line 2'], 'a flip-flop is one cause';

finds 'my $s = "5{1a}"; my $r; no warnings "regexp"; $r = "a" if $s =~ /^[0-9]{1a}$/; say $r;', 'possible: Use of uninitialized value $r in say at FILE line 2.', 'a { in a pattern that is no count';

finds 'my $w = @ARGV ? "abc" : "123"; say $w * 2 if $w =~ /^[0-9]{1, 3}$/; say $w * 2 if $w =~ /^[0-9]{1 , }$/; say $w * 2 if $w =~ /^[0-9]{2 }$/;', '', 'a count in a pattern with blanks';
# Past a limit each sub is read by itself.
causes "BEGIN { our \@a = map {[1]} 1..20_000 }\nour (\$x, \$y); *x = \\\$y; no strict 'refs'; for my \$n ('a1') { *{\$n} = sub { 1 } } print \@main::a if \@ARGV > 5;", [ 'too much data that was there before the program ran at FILE line 3', 'a name that is made at run time at FILE line 3' ], 'a value that is not known is not the cause of what it might be';
causes "BEGIN { our \@a = map { [1] } 1 .. 30_000 } our \@a;\nreset 'z';\nprint \@a;",
    [ 'too much data that was there before the program ran at FILE line 2', 'no rule for reset at FILE line 3' ], 'too much data, and what follows';
{
    # What calls of code that cannot be read have in common goes with the part that made it.
    my $calls = join '', map { "sub u$_ { my (\$o, \$c) = \@_; " . 'Nope::m($c, [$c, {a => $o}], sub { $c = $_[0] }); ' x 20 . "return \$c }\n" } 1 .. 6;
    causes "BEGIN { our \@a = map { [1] } 1 .. 30_000 } our \@a; print \@a;\n${calls}reset 'z';",
        [ 'too much data that was there before the program ran at FILE line 2', 'no rule for reset at FILE line 9' ], 'calls of code that cannot be read, behind a limit';
}
{
    # The object of an uncalled method has all the fields. The methods of a class share it.
    my $class = join '', map { "field \$f$_ = undef; method m$_ (\$x) { my \$old = \$f$_; \$f$_ = \$x->name; return \$old }\n" } 1 .. 30;
    finds "use experimental 'class'; class Many { $class }", '', 'a class with many fields and methods';
}
{
    my $large = join '', map {
        my ( $n, $next, $other ) = ( $_, $_ % 60 + 1, $_ * 7 % 60 + 1 );
        "sub f$n { my (\$x, \$y) = \@_; \$h{\$x}{\$y} = [f$next(\$h{\$y}, \$x)] if \$x; for (\@_) { \$h{\$_} = {a => \\\$y, b => \$x}; f$other(\$_, \$y, \$h{\$_}) } return (\\%h, \@_) } "
    } 1 .. 60;
    causes "our \@a; my %h; $large\nf1(\@ARGV);\nsub g { if (\$_[0]) { die 'x';\nreset 'z' }\nfor my \$i (1 .. \$_[1]) { next if \$i;\neval \$i } }\nsub k { g(1); no strict 'refs';\n\$h{a}->(); my \$n = '1'; return eval \$n }",
        [ 'it takes too much memory to read at FILE line 2', 'no rule for entereval at FILE line 7', 'no rule for reset at FILE line 5', 'no rule for entereval at FILE line 9' ], 'a limit, and what follows';

    # An op without a rule in every line, also in code that perl never comes to.
    my $places = <<~'P';
    sub a1 { return 1; reset 'a' }
    sub a2 { die; if ($_[0]) { reset 'a' } else { reset 'b' } }
    sub a3 { my @x = sort { reset('a'); $a <=> $b } @_; @x }
    sub a4 { my @x = map { $_ ? reset('a') : 1 } @_; @x }
    sub a5 { try { die } catch ($e) { reset 'a' } }
    sub a6 { defer { reset 'a' } 1 }
    sub a7 { while (1) { last if $_[0] } reset 'a' }
    sub a8 { 1 while reset 'a'; }
    sub a9 { return "x@{[reset 'a']}" }
    sub b1 ($x = reset('a')) { $x }
    sub b2 { my $f = sub { sub { reset 'a' } }; $f }
    sub b3 { 0 && reset 'a'; my $k = 0; $k && reset 'a' }
    sub b4 { my %d = (a => [1, reset 'a']); \%d }
    sub b5 { for my $i (1 .. 3) { next; reset 'a' } }
    sub b6 { my $i = 0; { redo if $i++; last; reset 'a' } }
    sub b7 { my $x = 1; unless ($x) { for (@_) { while (<STDIN>) { reset 'a' } } } }
    sub b8 { exit; my $x = [grep { reset 'a' } 1]; $x }
    class Q { field $x = reset('a'); method m { return $x } method n { return; reset 'a' } ADJUST { reset 'a' } }
    sub b9 { $_[0]->foo(reset 'a')->{x}[reset 'b'] }
    sub c1 { return $_[0] ? $_[1] ? 1 : reset('a') : 2 }
    sub c2 { local $_ = 'x'; s/x/reset 'a'/e; $_ }
    sub c3 { my ($x) = @_; ($x // return)->{a} = 1; reset 'a' }
    package Z { sub DESTROY { reset 'a' } sub AUTOLOAD { reset 'a' } } BEGIN { bless {}, 'Z' }
    sub c4 { for (my $i = 0; $i < 1; reset('a')) { } }
    sub c5 { do { reset 'a' } until 1; goto &{ sub { reset 'b' } } }
    END { reset 'a' }
    sub d1 { state $x = reset 'a'; $x }
    sub d2 { state @x = (1, reset 'a'); my $x; $x &&= reset 'a'; @x }
    sub d3 { my $x; $x &&= reset 'a'; $x //= 1; $x ||= 2 }
    P
    my ( undef, $err ) = Run::run_perl( "use v5.44; use experimental qw(defer class); no warnings; use feature 'try'; my %h; $large f1(\@ARGV);\n$places", '-c', '-MDevel::Rhei=-causes' );
    my %at = map { $_ => 1 } $err =~ /no rule for reset at FILE line (\d+)\.$/mg;
    unlike $err, qr/no rule for (?!reset)/, 'and says nothing of a part of an op';
    is [ grep { !$at{ $_ + 2 } } 0 .. ( $places =~ tr/\n// ) - 1 ], [], 'it comes to each place in the code';
}

finds "open my \$f, '<', 'x';\nread \$f, my \$b, 10;\nprint 1 if \$b =~ /a/;", '', 'read makes a string of its variable, also where it fails';

# ---- what a review found: calls that share a state, and variables that keep what the last call left

my $often = 'set(); ' x 41;
is_types "our \$g; my \$z; \$g = \\\$z; sub set { \$\$g = undef; return } $often\nsub f { my \$y = 5; return 1 if defined wantarray; \$g = \\\$y; my \$r = f(); set();\nPROBE(\$y); return }\nf();",
    { 4 => 'Int | Undef' }, 'a variable of a call further out, by a reference that got older';
finds "our \$g; my \$z; \$g = \\\$z; sub set { \$\$g = 5; return } $often\nsub f { my \$y; return 1 if defined wantarray; \$g = \\\$y; my \$r = f(); set();\nprint \"a\$y\"; return }\nf();",
    q{possible: Use of uninitialized value $y in concatenation (.) or string at FILE line 4.}, 'and that is not certain';
finds "sub h { my \$x if \$_[0];\nprint \"a\$x\";\n\$x = 1; return }", q{possible: Use of uninitialized value $x in concatenation (.) or string at FILE line 3.}, 'a my that may not run';
finds "sub h { \$_[0] and my \$x = 1;\nprint \"a\$x\";\n\$x = 5; return }", q{possible: Use of uninitialized value $x in concatenation (.) or string at FILE line 3.}, 'and one with a value';
finds 'sub mk { my $h = {}; bless $h, "P"; return $h } sub P::noop { return } ' . 'mk()->noop; ' x 41 . 'my $o = mk(); my $p = mk(); $o->noop;', '', 'two objects of a constructor that is called often';

# ---- a call that shares a state gets what it can reach, and the rest stays as it is

is_types <<~'P' . 'one(); set(); ' x 41, { map( { $_ => 'Int' } 3, 6, 7 ), map { $_ => 'Str' } 4, 5 }, 'what a sub that is called often cannot reach';
    our $g; sub set { $$g = 's' if $g; return } sub one { return }
    sub f { my @a = (1); one(); PROBE($a[0]);
     $a[0] = 'x'; one(); PROBE($a[0]);
     my @b = (1); $g = \$b[0]; set(); PROBE($b[0]);
     $b[0] = 5; one(); PROBE($b[0]);
     my @c = (1); push @c, 'x'; one(); my $d = [\@c]; set(); PROBE($c[0]); return }
    f();
    P

is_types 'sub h { f() if $_[0]; return }' . 'h(0); ' x 41 . <<~'P', { 3 => 'ArrayRef | Str | Undef' }, 'what another sub wrote before the first call of a sub that it is in';
    our $z; sub f { my $y; sub g { $y = 's'; return } sub r { return $y } $y = []; $z = r(); return }
    g(); h(1); PROBE($z);
    P
is_types 'our %h = (a => 1); sub n { $_ = undef for values %h; return "z" }' . 'n(); ' x 41 . <<~'P', { 3 => 'Int | Undef' }, 'what is read before the place that it goes to, and written in a call that shares';
    %h = (a => 1, b => 1); my $k = @ARGV ? 'a' : 'b'; my %g;
    if (defined $h{$k}) { $g{n()} = $h{$k}; PROBE($g{z}) }
    P
is_types 'our ($x, $n); sub same { $x = $ARGV[0] ? undef : 1; return 1 } sub other { $n++; return 5 }' . 'same(); other(); ' x 41 . <<~'P', { 2 => 'Int | Undef', 3 => 'Int' }, 'a test holds after a call that does not write it, and not after one that does';
    if (defined $x) { same(); PROBE($x) }
    if (defined $x && other() > $x) { PROBE($x) }
    P

finds <<~'P', 'possible: Use of uninitialized value in join or string at FILE line 4.', 'what is read before a sub calls itself, and only the sub that writes it says so';
    my ($x, $y) = @ARGV ? (1, 1) : ();
    sub f ($n) { return 'a' if !$n; my $s = join '|', ($x // ()), f($n - 1); return $s }
    sub g ($n) { return 'a' if !$n; my $s = join '|', ($y // ()), g($n - 1); $y = undef; return $s }
    f(3); g(3);
    P

finds +( join '', map { "package K$_ { sub new { bless [], shift } sub part { " . ( $_ == 70 ? 'undef' : "'a'" ) . " } }\n" } 1 .. 150 )
    . 'my $o = "K" . (1 + $#ARGV); eval { $o = $o->new }; print "x" . $o->part;',
    'possible: Use of uninitialized value in concatenation (.) or string at FILE line 152.', 'a method that many classes have';

# After some calls all of them share one reading of the code that nobody knows
$often = '$o->a; ' x 45;
finds "sub f (\$o) { $often }", '', 'an object of any class, whose methods are called often';
is_types "sub f (\$o) { my (\$x, \$y, \$z) = (1, 1, 1); $often \$o->a(\\\$x); \$o->a(sub { \$y = [] }); \$o->a; PROBE(\$x, \$y, \$z) }",
    { 2 => 'Scalar, Scalar, Int' }, 'and what it is given only then';

# A `local` where the hash may be any of several, in subs that call each other
finds join( "\n",
    'my $b = { fn => {} };',
    ( map {"sub in$_ (\$c) { local \$b->{fn} = { m$_ => \$c }; return go(\$c) }"} 1 .. 4 ),
    'sub go ($c) { local $b->{fn}{x} = $c; for my $i (1, 2) { local $b->{fn}{y} = $i; next if $c < 1; '
        . join( ' ', map {"in$_(\$c - 1) if \$c == $_;"} 1 .. 4 ) . ' } return $b->{fn}{x} }',
    'say go(3);' ), 'possible: Use of uninitialized value in say at FILE line 8.', 'and what such a `local` puts back is kept once';

# ---- what the review of version 4 found

finds 'our $g; sub f($o) { undef $g; $o->m(sub { $g = "s"; die 1 }); say "g=$g" }', 'possible: Use of uninitialized value $g in concatenation (.) or string at FILE line 2.',
    'code that nobody can read may catch what a callback dies of';
finds 'sub f($o) { my $h = {}; my $k = $h; $o->m($h); say $k->go }', '', 'and may bless what it gets';
finds 'sub fetch { my ($url, $cb) = @_; my $again = sub { fetch($url, $cb) }; print "get $url\n"; return $again }', '',
    'a sub that only a closure made in it calls';
is_types 'sub f($o) { $o->a; $o->m(sub { f("s") }); PROBE($o) }', { 2 => 'Scalar' }, 'and what others may give it';
finds 'if (defined &foo) { foo(1) } sub f { return if !defined &bar; bar(1) } f();', '', 'a sub that is not there, if the program asks for it';
finds "my \$w = \$^O =~ /Win32/ ? Win32::GetCwd() : '/';", 'possible: Undefined subroutine &Win32::GetCwd called at FILE line 2.', 'or in a package that has none here';
finds "Win32::a(1); Win32::b(2);\nWin32::a(3);", 'possible: Undefined subroutine &Win32::a called at FILE line 2.', 'which is said once';
finds 'no strict "refs"; &{"nosuch"}(1);', 'certain: Undefined subroutine &main::nosuch called at FILE line 2.', 'a sub that is not there, by a text';
finds 'sub foo { 1 } { no warnings; local *foo; foo(1) }', 'certain: Undefined subroutine &main::foo called at FILE line 2.', 'or behind a local glob';
finds 'open my $fh, "<", $0 or die; $fh->autoflush(1); (\*STDOUT)->autoflush(1);', '', 'a method of a file handle';

# A sub that is called so often is read once for all the calls, and again if what perl may run at any time does more.
my $calls = "f();\n" x 41;
finds <<~'P' . $calls . <<~'P', 'possible: Use of uninitialized value $x in addition (+) at FILE line 46.', 'a DESTROY within a sub that is called often';
    our ($x, %h);
    package O { sub new { bless {}, shift } sub DESTROY { $main::x = undef } }
    sub f { $x = 5; %h = (); return 1 }
    P
    $h{o} = O->new; $x = undef; my $ok = f(); my $y = $x + 1;
    P
finds <<~'P' . $calls . <<~'P', 'possible: Use of uninitialized value $x in addition (+) at FILE line 47.', 'a handler sets what a sub that is called often left undef';
    our $x;
    sub h { $x = 5 }
    sub f { $x = undef; kill USR1 => $$; return 1 }
    $SIG{USR1} = \&h;
    P
    $x = 5; my $ok = f(); my $y = $x + 1;
    P
is_types <<~'P' . ( "\$x = 's'; f();\n" x 41 ) . <<~'P', { 47 => 'Str, Str' }, 'a handler writes what such a sub returns';
    our $x;
    sub h { $x = 's' }
    sub f { $x = 1; kill USR1 => $$; return $x }
    $SIG{USR1} = \&h;
    P
    $x = "s"; my $r = f(); PROBE($r, $x);
    P
finds <<~'P' . ( "set();\n" x 41 ) . $calls . <<~'P', 'possible: Use of uninitialized value $x in addition (+) at FILE line 89.', 'a handler calls a sub that is called often';
    our $x;
    sub set { $x = undef; return }
    sub h { set() }
    sub f { $x = 5; kill USR1 => $$; return 1 }
    $SIG{USR1} = \&h;
    P
    $x = undef; my $ok = f(); my $y = $x + 1;
    P

is_types <<~'P' . ( "outer(); f();\n" x 41 ) . <<~'P', { 48 => 'ArrayRef | Int | Undef, ArrayRef | Int | Undef' }, 'a named sub in a sub that is called often keeps the first of its variables';
    no warnings;
    sub none { return } # (a sub that calls another is read for each call)
    sub outer { return none() if !@_; my $x = shift; sub inner { return $x } return inner() }
    sub f { return none() if !@_; my $x = shift; state sub g { return $x } return g() }
    P
    outer(1); f(1); my $r = outer([]); my $s = f([]);
    PROBE($r, $s);
    P

# What an operator cannot use is the same for all calls of its sub, whichever was read last.
finds <<~'P', '', 'a glob, a pattern, the name of a variable or a blessed glob, and then a reference';
    our @foo = (1); our $bar = 1; my $q = qr/x/; open my $o, '<', $0; bless $o, 'O';
    sub f ($h) { my @l = @$h; return } f(*foo); f([1]);
    sub g ($h) { my $l = $$h; return } g(*bar{SCALAR}); g(\1); g($q); g(\1);
    sub o ($h) { my $l = $$h; return } o($o); o(\1);
    { no strict 'refs'; sub n ($h) { my @l = @$h; return } } n("foo"); n([1]);
    P

# Where the program is read in parts, what is kept of a sub for all its calls goes with the part.
{
    my $code = "use v5.44; use experimental 'class'; BEGIN { our \@a = map { [1] } 1 .. 20_000 }\nclass C {\n"
        . join( '', map {"field \$x$_ = { a => [$_], b => { c => [ $_, [$_] ] } };\n"} 1 .. 150 )
        . join( '', map {"method m$_ (\$p) { return \$x$_ }\n"} 1 .. 100 ) . "}\nC->new->m1(2);\n";
    my ( undef, $err, $status ) = Run::run_perl( $code, '-c', '-MDevel::Rhei=-causes' );
    is( $status & 127, 0, 'a class with many methods, read in parts' );
    like $err, qr{types not checked}, 'and it says why there are no types';
}

done_testing;
