# ABOUTME: Types of arrays and hashes: elements by position and key, slices, loops over them, and the functions that use them.
# ABOUTME: Each program is also run, and no value that it has may be missing from the types.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

# elements
is_types <<~'P', { 3 => 'Int, ArrayRef, Undef', 5 => 'Str, ArrayRef, Int' }, 'positions of an array';
    my @a = (1, []);
    PROBE($a[0], $a[1], $a[2]);
    $a[0] = "s"; $a[2] = 3;
    PROBE($a[0], $a[-2], $a[-1]);
    P
is_types <<~'P', { 3 => 'Int, ArrayRef, Undef', 5 => 'Str, ArrayRef, Undef' }, 'keys of a hash';
    my %h = (id => 1, tags => []);
    PROBE($h{id}, $h{tags}, $h{nope});
    $h{id} = "s";
    PROBE($h{id}, $h{tags}, $h{nope});
    P
is_types <<~'P', { 4 => 'Str', 5 => 'ArrayRef | Int | Undef' }, 'an index or a key that is not known';
    my @a = (1, "s"); my %h = (a => 1); my $k = @ARGV;
    $h{"x$k"} = [];
    PROBE($a[$k ? 1 : 0]);
    PROBE($h{"y$k"});
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Undef', 5 => 'Int', 6 => 'Str | Undef' }, 'a write past the end leaves holes';
    my @a; $a[2] = 1;
    PROBE(scalar @a);
    PROBE($a[0]);
    PROBE($a[2]);
    my @b; $b[@ARGV] = "s"; PROBE($b[0]);
    P
is_types 'my @a = (1, 2); if (@ARGV) { @a = ("s") } PROBE($a[0]); PROBE($a[1]);' =~ s/\) PROBE/)\nPROBE/r =~ s/; PROBE\(\$a\[1/;\nPROBE(\$a[1/r,
    { 2 => 'Str', 3 => 'Int | Undef' }, 'two ways to fill an array';
is_types <<~'P', { 5 => 'Int | Undef', 7 => 'Int' }, 'a key that one way writes';
    my %h; if (@ARGV) { $h{a} = 1 }


    PROBE($h{a});
    if (defined $h{a}) {
    PROBE($h{a}); }
    P
is_types <<~'P', { 3 => 'Undef, Int', 5 => 'Undef', 7 => 'Int' }, 'delete, exists and local';
    my %h = (a => 1, b => 2); our @g = (1); our %g = (k => 1);
    my $gone = delete $h{a}; PROBE($h{a}, $gone);
    { local $g{k} = undef;
    PROBE($g{k}); }
    { local $g[0] = "s"; }
    PROBE($g{k}); PROBE($g[0]);
    P

# whole arrays and hashes
is_types <<~'P', { 3 => 'Int, Int', 4 => 'Int, Str, Undef', 6 => 'Str, Int, Undef' }, 'arrays from lists and back';
    my @a = (1, "s"); my @b = (@a, []);
    PROBE(scalar(@a), $#b);
    my ($p, $q, $r) = @a; PROBE($p, $q, $r);
    ($p, my @rest) = reverse @a;
    PROBE($p, $rest[0], $rest[1]);
    P
is_types <<~'P', { 3 => 'Int, ArrayRef, Str', 5 => 'Str | Undef, Int' }, 'a hash from another';
    my %a = (x => 1, y => 2); my %b = (%a, y => [], z => "s");
    PROBE($b{x}, $b{y}, $b{z});
    my %c = (x => 1, f => 1); my @more = @ARGV; %c = (f => 1, @more);
    PROBE($c{x}, $a{x});
    P
is_types <<~'P', { 3 => 'Int, ArrayRef', 5 => 'Str, Int', 6 => 'Int, Str' }, 'slices';
    my @a = (1, []); my %h;
    my ($p, $q) = @a[0, 1]; PROBE($p, $q);
    @h{qw(a b)} = ("s", 2);
    PROBE($h{a}, $h{b});
    ($p, $q) = @h{"b", "a"}; PROBE($p, $q);
    P
is_types <<~'P', { 3 => 'Str, Undef', 5 => 'Str, Int' }, 'key and value slices';
    my %h = (a => "s", b => 2, c => []); my %o = %h{'a', 'b'};
    PROBE($o{a}, $o{c});
    my @a = ("s", 1); my ($i, $v) = %a[0];
    PROBE($v, $i);
    P

# functions
is_types <<~'P', { 3 => 'Int, Str', 5 => 'ArrayRef, Int', 7 => 'Str, Int' }, 'push, pop, shift, unshift';
    my @a = (1); push @a, "s";
    PROBE($a[0], $a[1]);
    unshift @a, []; my $n = push @a, 5;
    my $first = shift @a; PROBE($first, $n);
    my $last = pop @a;
    PROBE($a[1], $last);
    P
is_types <<~'P', { 4 => 'Int | Undef', 5 => 'Int' }, 'push in a loop';
    my @a;
    push @a, $_ for 1 .. 3;
    PROBE($a[0]);
    for my $x (@a) { PROBE($x) }
    P
is_types <<~'P', { 3 => 'ArrayRef | Str', 4 => 'ArrayRef | Str | Undef' }, 'splice';
    my @a = (1, "s", 3); my @b = splice @a, 1, 1, [];
    PROBE($_) for @a, @b;
    PROBE($a[0]);
    P
is_types <<~'P', { 3 => 'Str', 4 => 'Str', 6 => 'Str, Int', 8 => 'Int' }, 'keys, values and each';
    my %h = (a => 1, b => "s"); my $n = keys %h;
    PROBE($_) for keys %h;
    PROBE($_) for values %h;
    my %i = (a => 1); while (my ($k, $v) = each %i) {
    PROBE($k, $v) }
    $_ = [] for values %i;
    PROBE($n);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Str | Undef', 5 => 'Int, Str', 6 => 'Int | Undef', 7 => 'Int' }, 'map and grep';
    my @a = (1, 2);
    my @b = map { PROBE($_); "$_" } @a;
    PROBE($b[0]);
    my %h = map { ($_ => 1) } "x"; for my ($k, $v) (%h) { PROBE($v, $k) }
    my @c = grep { $_ > 1 } @a; PROBE($c[0]);
    my $n = grep { 1 } @a; PROBE($n);
    P
is_types <<~'P', { 3 => 'Int, Int', 4 => 'Int', 5 => 'Str', 6 => 'Str' }, 'sort, reverse, join';
    my @a = (3, 1);
    my @s = sort { PROBE($a, $b); $a <=> $b } @a;
    PROBE($s[0]);
    my $t = join ",", @a; PROBE($t);
    my $u = "@a"; PROBE($u);
    P
is_types <<~'P', { 2 => 'ArrayRef | Int', 3 => 'Int', 5 => 'Str' }, 'a write through an alias';
    my @a = (1, 2); if (@ARGV) { $_ = [] for @a } PROBE($a[0]);
    my $x = 1; for my $k (map { $x } 1) { $k = [] } PROBE($x);
    my $y = 1; if (@ARGV) { for my $k (grep { 1 } $y) { $k = "s" } }
    PROBE($y);
    P
is_types <<~'P', { 3 => 'Int', 5 => 'ArrayRef', 6 => 'Undef' }, 'a test of the variable of a foreach';
    my @a = (1, undef, [], "s");
    for my $e (@a) { if (defined $e && !ref $e && $e ne "s") { PROBE(1) } }
    my @b = ([], undef);
    for my $e (@b) { if ($e) { PROBE($e) } else {
    PROBE($e) } }
    P
is_types <<~'P', { 3 => 'Int', 5 => 'Undef' }, 'a list assignment as a test';
    sub f { return @ARGV ? () : 1 }
    if (my ($x) = f()) { PROBE($x) }
    my @found = (1); @found = ();
    PROBE($found[0]);
    P
is_types <<~'P', { 3 => 'Int | Undef', 4 => 'True', 5 => 'Int | Undef', 6 => 'Str', 7 => 'False | Str' }, 'common functions';
    my $x = @ARGV ? "abc" : undef; no warnings;
    my $n = length $x; PROBE($n);
    my $d = defined 1; PROBE($d);
    my $i = $#ARGV; $i = undef if @ARGV; PROBE($i);
    my $s = uc "a"; PROBE($s);
    my $k = ref(@ARGV ? [] : 1); PROBE($k);
    P
is_types <<~'P', { 3 => 'Int, ArrayRef', 5 => 'Int | Undef' }, 'an array that is turned round or sorted where it is';
    my @a = ([], 1); @a = reverse @a;
    PROBE($a[0], $a[1]);
    @a = (2, undef); @a = sort { 1 } @a;
    PROBE($a[0]);
    P
is_types <<~'P', { 3 => 'Undef, ArrayRef | Int', 4 => 'Int', 6 => 'Int | Undef', 8 => 'Int, Undef', 10 => 'Str' }, 'parts of a list, of a string, and the length';
    my @a = (1, []);
    my @b = (@a, 1)[1, 0]; PROBE((@a)[2], @b);
    my $n = () = @a; PROBE($n);
    $#a = -1; $#a = 1; $a[1] = 1;
    PROBE(@a);
    $a[0] = 2; $#a = 0;
    PROBE($a[0], $a[1]);
    my $s = 5; substr($s, 0, 1) = 7;
    PROBE($s);
    P
is_types <<~'P', { 3 => 'Str', 4 => 'Str' }, 'a part of a string as an argument, and a write to it';
    sub f { $_[0] = "ab" } my $x = 12; my $y = 12;
    f(substr($x, 0, 1)); $x .= ""; PROBE($x);
    f(substr($y, 0, 1)); PROBE($y);
    P
is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Str | Undef' }, 'local of a key that is not known';
    our %h = (a => 1); my $k = @ARGV ? "a" : shift // "b";
    { local $h{$k} = "s"; PROBE($h{a}); }
    PROBE($h{a});
    P
is_types <<~'P', { 2 => 'Int, Int', 4 => 'Int' }, 'sort with the name of a sub';
    sub by { PROBE($a, $b); $a <=> $b }
    my @l = sort by 3, 1, 2;
    PROBE($l[0]);
    P
is_types 'my @a; PROBE(1, sort { $a <=> $b } @ARGV, pop @a);', { 2 => 'Int, Str | Undef' }, 'a list of what was read already and what is read later';
is_types <<~'P', { 4 => 'Int', 5 => 'Int | Undef', 7 => 'Str', 10 => 'ArrayRef' }, 'an element is the same one while its key is the same variable';
    my %h = (a => 1, b => undef);
    for my $k ('a', 'b') { if (defined $h{$k}) {
        PROBE($h{$k}); $h{a} = undef if $k eq "a";
        PROBE($h{$k}); } }
    my %g; my $k = @ARGV ? 'a' : 'b'; $g{$k} = 'x';
    PROBE($g{$k});
    my @l = (1, undef, []);
    for my $i (0 .. $#l) { next unless ref $l[$i];
        PROBE($l[$i]); }
    P
is_types 'our @k = (1); PROBE($k[2], splice(@k, 1, 1, "7", "8"));', { 2 => 'Int | Undef, Int' }, 'an argument that is there once another one put it there';
is_types <<~'P', { 2 => 'Undef', 5 => 'Undef, Undef' }, 'a call makes the elements that it is given, though there were none';
    sub f { PROBE(@_) }
    my @k; { local $k[1] = undef; f(@k); }
    my @l; $l[1] = undef; f(@l); delete $l[1];
    PROBE(@k, @l);
    P
is_types 'PROBE(ref(undef) && 7);', { 2 => 'False' }, 'what ref gives for no reference';
is_types 'my @a; $a[2] = 1; PROBE(exists($a[1]), exists($a[2]), exists($a[3]));', { 2 => 'False | True, True, False' }, 'a gap is no element';

# findings
sub said ($code) { return ( run_perl( $code, '-c', '-MDevel::Rhei' ) )[1] }
like( said("use v5.44;\nmy \%h = (1, 2, 3);"), qr/^certain: Odd number of elements in hash assignment at FILE line 2\.$/m, 'an odd list' );
like( said("use v5.44;\nmy \%h = {};"), qr/^certain: Reference found where even-sized list expected at FILE line 2\.$/m, 'a reference for a list' );
like( said("use v5.44;\nmy \%h = (a => 1); my \$x = 1 + \$h{b};"), qr/^certain: Use of uninitialized value/m, 'an element that nothing writes' );
like( said("use v5.44;\nmy \@a = (1, undef); my \$s = join ',', \@a;"), qr/^possible: Use of uninitialized value in join or string at FILE line 2\.$/m, 'undef in a join' );
like( said("use v5.44;\nmy \$x; my \$s = join '', \$x;"), qr/^certain: Use of uninitialized value \$x in join or string at FILE line 2\.$/m, 'a join of one scalar' );
like( said("use v5.44;\nmy \$x = [];\n\$x = undef if \@ARGV;\nmy \$y = \$x + 1;"), qr/^possible: Use of uninitialized value .*\npossible: Reference /m, 'two causes, and neither is certain' );

gives_up '$SIG{ALRM} = sub { };', 'no rule for %SIG at FILE line 2', 'a handler';
gives_up 'my @a = (1); my $x = pack "A", @a;', 'no rule for pack at FILE line 2', 'a function without a rule is not checked';

done_testing;
