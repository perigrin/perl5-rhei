# ABOUTME: Tests that a string of the program is compared as a whole: it may have a NUL in it, and characters that are not ASCII.
# ABOUTME: Each program also runs, to hold the types against the values that perl has.
use v5.44;
use Test2::V0;
use FindBin;
use lib "$FindBin::Bin/lib";
use Run;

is_types 'my $r = []; my $x = ref($r) eq "ARRAY\0x" ? 1 : "a"; PROBE($x);', { 2 => 'Str' }, 'ref gives ARRAY, which is not ARRAY and more';
is_types 'my $r = bless [], "K"; my $x = $r->isa("ARRAY\0x") ? 1 : "a"; PROBE($x);', { 2 => 'Str' }, 'isa';
is_types 'my $r = qr/a/; my $x = ref($r) eq "Regexp\0x" ? 1 : "a"; PROBE($x);', { 2 => 'Str' }, 'a pattern';
is_types 'my $r = bless [], "0\0x"; my $x = ref($r) ? 1 : "a"; PROBE($x);', { 2 => 'Int' }, 'a class with a name that only begins with 0';
is_types 'my $r = bless [], "K"; my $x = $r->isa("UNIVERSAL\0x") ? 1 : "a"; PROBE($x);', { 2 => 'Str' }, 'no class is one of UNIVERSAL and more';
is_types 'my $r = bless [], "main::K\0x"; my $x = ref($r) eq "K" ? 1 : "a"; PROBE($x);', { 2 => 'Str' }, 'the name of a class is kept as a whole';
is_types 'our $g = 1; my $c = *g{"SCALAR\0x"}; PROBE($c);', { 2 => 'Undef' }, 'a part of a glob';

gives_up 'our $g = 1; no strict; my $n = "g\0x"; my $x = $$n; PROBE($x);', qr{a name that is made at run time at FILE line 2}, 'a name with a NUL';
is_types 'sub K::g { 1 } sub K::AUTOLOAD { "a" } my ($m, $n) = ("g\0x", "K::g\0x"); my ($x, $y) = (K->$m, K->$n); PROBE($x, $y);', { 2 => 'Str, Str' }, 'a method with a NUL';

is_types <<~'P' =~ s/_a/\xc3\xa4/gr, { 6 => 'Int, Int' }, 'methods with a name that is not ASCII, and a package in it';
    use utf8; no strict;
    sub K_a::o_a { return 1 }
    my $r = bless [], 'K_a';
    my ($m, $n) = ('o_a', 'K_a::o_a');
    PROBE($r->$m, $r->$n);
    P
is_types <<~'P' =~ s/_a/\xc3\xa4/gr, { 5 => 'Int' }, 'and one that only can has the name of';
    use utf8;
    sub K_a::o_a { return 1 }
    my $c = 'K_a'->can('o_a');
    PROBE($c->());
    P

done_testing;
