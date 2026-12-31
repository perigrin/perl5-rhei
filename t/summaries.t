# ABOUTME: Tests the summaries of subs, in a build that holds each of them against following the call.
# ABOUTME: perl Makefile.PL DEFINE=-DHOLD_SUMMARIES makes that build. Any other passes these over.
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
defined told('sub f ($n) { return $n } f(1); f(1);') or skip_all 'not built with -DHOLD_SUMMARIES';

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
is told(q[package G { sub new ($c, $n) { return bless { n => $n }, $c } sub n ($s) { return $s->{n} } sub DESTROY ($s) { print "-$s->{n} " } }
    sub f ($x) { if (!$x) { $x = G->new(2) } print "f ", $x->n; return } f(0); f(G->new(1));]), '5 made, 11 held', 'one that looks for a class by its name comes to an end';
tells 'sub g { return 1 } sub f ($n) { return g() } f(1); f(1);', 1, 1, 'none for a sub that calls another';
tells 'sub f ($n) { return wantarray } my $s = f(1); my @l = f(1); f(1); $s = f(1);', 3, 1, 'one for each context';
tells '"ab" =~ /(b)/; sub f { return $1 } f(); f(); "ab" =~ /(c)?/; f();', 2, 1, 'the last match is read';
done_testing;
