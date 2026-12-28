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

is_types <<~'P', { 3 => 'Int | Undef', 5 => 'Str | Undef', 7 => 'Str | Undef', 8 => 'Str | Undef, Str | Undef' }, 'a key that changes while its element is written or read';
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

done_testing;
