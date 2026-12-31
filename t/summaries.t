# ABOUTME: Tests the summaries of subs: which calls find one that fits, and that it says all that following the call does.
# ABOUTME: perl Makefile.PL DEFINE=-DHOLD_SUMMARIES makes a build that also follows each of those calls, and compares.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

# How many summaries were made, and how many calls found one that fits. A summary that says less than following does stops the check.
sub told ($code) {
    local $ENV{RHEI_SUMMARIES} = 1;
    my $said = ( run_perl( "use v5.44;\n$code", '-c', '-MDevel::Rhei' ) )[1];
    return $said =~ /not checked/ ? $said : $said =~ /^summaries: (\d+) made, (\d+) held/m ? "$1 made, $2 held" : undef;
}
told('sub f ($n) { return $n } f(1); f(1);') eq '1 made, 1 held' or skip_all 'a build that shares each call, or follows it';

sub tells ( $code, $made, $held, $name ) { is told($code), "$made made, $held held", $name }

tells 'sub f ($n) { return $n + 1 } f(1); f(1); f(1);',         1, 2, 'one summary for calls that find the same';
tells 'sub f ($n) { return $n } f(1); f("a"); f(1); f("a");',   2, 2, 'another type is another summary';
tells 'sub f ($n) { return $n } my ($p, $q) = (1, 1); f($p); f($q);', 1, 1, 'another variable is not';
tells 'sub f ($h) { return $h->{a} } my $p = { a => 1 }; my $q = { a => 1 }; f($p); f($q);', 1, 1, 'nor is another thing';
tells 'sub f ($h) { return $h->{a} } my $p = { a => 1 }; my $q = { a => "x" }; f($p); f($q);', 2, 0, 'what is in it is read too';
tells 'sub f ($h) { return $h->{a} } my $p = { a => 1 }; my $q = { b => 1 }; f($p); f($q);', 2, 0, 'and what is not in it';
tells 'sub f ($p, $q) { $p->{a} = "x"; return $q->{a} } my ($r, $s, $t) = ({ a => 1 }, { a => 1 }, { a => 1 }); f($r, $s); f($t, $t);', 2, 0, 'two ways to one thing';
tells 'sub f ($p, $q) { $p->{a} = 1; return $q->{a} } my ($r, $s, $t) = ({ a => 1 }, { a => 1 }, { a => 1 }); f($r, $s); f($s, $t);', 1, 1, 'and two things';
tells 'our $g = [1]; sub f ($p, $q) { return $g->[0] + $p->[0] + $q->[0] } my $o = ["x"]; f($g, $g); f($g, $o);', 2, 0, 'nor a thing that the first call had in two places';
tells 'our $g = 1; sub f { return $g } f(); f(); $g = "x"; f(); f();', 2, 2, 'a package variable is read';
tells 'our $g; sub f ($h) { $g = $h; return } my ($p, $q) = ([1], [2]); f($p); f($q); f($p);', 1, 2, 'and written, whatever was there';
tells 'sub f { return [1] } my $p = f(); my $q = f(); my $r = f();', 2, 1, 'a sub that makes a thing: the first may be in use or not';
tells 'sub f ($o) { $o->{b} = 1; return { a => "x" } } my $p = f({ a => 2 }); my ($q, $z); if (@ARGV) { $q = f($p) } else { $z = $p; $q = f($p) }',
    2, 1, 'a thing that is written to, and then another one is made at the same place';
unlike told('use feature "class"; no warnings; class A { method m { return $self } }
    class B { field %h; method set ($k, $v) { $h{$k} = $v } method all ($k) { my $r = $h{$k}->m; my $p = A->new; $r = $h{$k}->m; return $p } }'),
    qr/does not hold/, 'a method of an object that may be any: one that is made later is one of them';
tells 'sub f ($n) { die "x" if $n; return 1 } eval { f(1) }; eval { f(1) }; f(0); f(0);', 2, 2, 'a sub that dies';
unlike told(q[sub f { $_[0] = "s" } my $p = eval { f("lit"); 1 }; my $q = eval { f(1 + 1); 1 };]), qr/does not hold/, 'one that dies before it writes';
like told(q[package G { sub new ($c, $n) { return bless { n => $n }, $c } sub n ($s) { return $s->{n} } sub DESTROY ($s) { print "-$s->{n} " } }
    sub f ($x) { if (!$x) { $x = G->new(2) } print "f ", $x->n; return } f(0); f(G->new(1));]), qr/^\d+ made/, 'one that looks for a class by its name comes to an end';
tells 'sub g { return 1 } sub f ($n) { return g() } f(1); f(1);', 1, 1, 'none for a sub that calls another';
tells 'sub f ($n) { return wantarray } my $s = f(1); my @l = f(1); f(1); $s = f(1);', 3, 1, 'one for each context';
tells '"ab" =~ /(b)/; sub f { return $1 } f(); f(); "ab" =~ /(c)?/; f();', 2, 1, 'the last match is read';

# What a call does besides what it leaves in the variables. In each of these the second call has a summary.
finds 'sub f ($n) { return 1 } eval { f( 1, 2 ) };
    eval { f( 1, 2 ) };', <<~'S' =~ s/\n\z//r, 'what is wrong with a call is said of each';
    certain: Too many arguments for subroutine 'main::f' (got 2; expected 1) at FILE line 2.
    certain: Too many arguments for subroutine 'main::f' (got 2; expected 1) at FILE line 3.
    S
finds 'sub f { my $x = $_[0] + 1; return $x } my ( $p, $q );
    f($p);
    f($q);', <<~'S' =~ s/\n\z//r, 'the calls that give a sub what it cannot use';
    certain: argument 1 of f: Use of uninitialized value $_[0] in addition (+) at FILE line 2, called at FILE line 3.
    certain: argument 1 of f: Use of uninitialized value $_[0] in addition (+) at FILE line 2, called at FILE line 4.
    S
finds 'our ( $q, $p ) = ( 1, 1 ); $SIG{USR1} = sub { my $z = $q + 1 };
    sub f { $_[0] = undef; $_[0] = 1; return } f($p); f($q);',
    'possible: Use of uninitialized value $q in addition (+) at FILE line 2.', 'what a thing had for a while';
finds 'package A { sub DESTROY ($s) { my $z = $s->{n} + 1 } } sub f ($h) { bless $h, "A"; return }
    my ( $p, $r ) = ( { n => 1 }, { n => 1 } ); f($p); f($r); $r->{n} = "x"; undef $r;',
    q{possible: Argument isn't numeric in addition (+) at FILE line 2.}, 'an object that perl may destroy';
finds 'my ( $p, $q ) = ( 1, 1 ); our $g; sub f { $g = \$_[0]; return }
    f($p); f($q); $$g = "x"; my $y = $p + 1; my $z = $q + 1;', q{certain: Argument $q isn't numeric in addition (+) at FILE line 3.}, 'a reference to an argument';
finds 'my ( $p, $q ) = ( { a => 1 }, { a => 1 } ); sub f ($h) { $h->{a} = undef; return }
    f($p); f($q); if ( defined $q->{a} ) { f($q); my $z = $q->{a} + 1 }', '', 'a test does not hold after a call that writes';
finds 'sub f ($r) { die $r } $SIG{__DIE__} = sub { my $e = shift; my $z = ref $e ? $e->[0] + 1 : 1 };
    eval { f( [1] ) }; my $k = ["x"]; my $j = ["y"]; eval { f($k) }; eval { f($j) };',
    q{possible: Argument isn't numeric in addition (+) at FILE line 2.}, 'what a handler gets';
is_types <<~'P', { 4 => 'ArrayRef | Undef', 5 => 'ArrayRef' }, 'a thing that may become undef at any time since the first call';
    use Scalar::Util 'weaken'; my $z = [1]; my $p = { a => $z }; my $q = { a => $z };
    sub g ($t) { return $t->{a} } my $x = g($p); weaken( $p->{a} ); $p->{a} = $z;
    my $y = g($p); PROBE($y);
    my $w = g($q); PROBE($w);
    P
done_testing;
