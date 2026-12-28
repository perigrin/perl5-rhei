# The common functions: files, time, try, and the subs of List::Util, Scalar::Util and Carp.
use v5.44;
use Test2::V0;
use FindBin '$Bin';
use lib "$Bin/lib";
use Run;

is_types <<~'P', { 4 => 'Undef', 5 => 'GlobRef', 6 => 'Str', 7 => 'Str', 8 => 'Str | Undef', 9 => 'Str', 12 => 'Str', 14 => 'Str' }, 'files';
    use feature 'bareword_filehandles';
    my ($fh, $x);
    PROBE($fh);
    if (open $fh, '<', $0) { PROBE($fh) } else { die }
    while (my $l = <$fh>) { PROBE($l); last }
    while (<$fh>) { PROBE($_); last }
    $x = <$fh>; PROBE($x);
    my @all = <$fh>; PROBE($all[0]) if @all;
    close $fh or die;
    open FH, '<', $0 or die;
    read(FH, my $buf, 10); PROBE($buf);
    $x = []; $x = readline(FH) // die;
    PROBE($x);
    print STDERR "x"; print {*STDERR} "x"; printf STDERR "%s", "x"; close FH;
    P
is_types <<~'P', { 4 => 'Str', 6 => 'Str', 7 => 'GlobRef', 8 => 'Glob', 9 => 'Str | Undef' }, 'directories and handles';
    my ($size, $old);
    opendir(my $dh, '.') or die; my @f = readdir $dh; closedir $dh;
    PROBE($f[0]) if @f;
    my @g = glob('*');
    PROBE($g[0] // 'x');
    my $r = \*STDOUT; PROBE($r); print $r "";
    $r = *STDOUT; PROBE($r); print {$r} "";
    my @s = stat $0; PROBE($s[7]) if @s;
    P
is_types <<~'P', { 2 => 'Int', 3 => 'Str', 4 => 'Str', 5 => 'Str | Undef', 6 => 'Int' }, 'time, pack and caller';
    my @t = localtime; PROBE($t[2]);
    my $t = localtime; PROBE($t);
    my $p = pack 'N', 1; PROBE($p);
    sub f { my ($pack, $file, $line) = caller; PROBE($pack) } f();
    PROBE(time);
    P
is_types <<~'P', { 4 => 'Int', 5 => 'HashRef', 6 => 'ArrayRef | HashRef', 9 => 'Int', 10 => 'Int' }, 'try and catch';
    use feature 'try'; no warnings;
    my $x = 1;
    try { PROBE($x); $x = {}; die [] if @ARGV; PROBE($x) if 0; }
    catch ($e) { PROBE($x); $x = [] }
    PROBE($x);
    sub f { try { return 1 } catch ($e) { return {} } return [] }
    my $r = f();
    PROBE($r);
    my $n = 0; for my $i (1 .. 3) { try { next if $i == 2; $n++ } catch ($e) { } } PROBE($n);
    P
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'finally';
    use feature 'try'; no warnings; my $x = 1;
    try { die 1 if @ARGV } catch ($e) { $x = {} } finally { if (@ARGV) { $x = 2 } else { $x = [] } }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Str | Undef', 5 => 'ArrayRef | Undef', 7 => 'Blessed[Ref[Hash]]' }, 'Scalar::Util as the ops of perl';
    use Scalar::Util qw(blessed weaken); my $o = bless {}, 'K'; my $m = @ARGV ? $o : [];
    PROBE(scalar blessed $m);
    my $s = []; my $w = $s; weaken $w;
    PROBE($w); undef $s;
    if ($w) { $s = 1 }
    if (blessed $m) { PROBE($m) }
    P
is_types <<~'P', { 3 => 'ArrayRef | Undef', 5 => 'ArrayRef | Undef' }, 'a weak reference is never sure';
    use Scalar::Util 'weaken'; my $s = []; my $w = $s; for (1, 2) {
    if ($w) { undef $s; PROBE($w) }
    weaken $w; }
    PROBE($w);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Int | Undef', 5 => 'Int', 6 => 'Int', 7 => 'Str | Undef', 8 => 'Int | Undef' }, 'numbers of List::Util';
    use List::Util qw(sum sum0 max min product uniq pairkeys pairvalues); my @l = (3, 4); my @e = @ARGV ? (1) : ();
    PROBE(sum(1, 2));
    PROBE(sum(@e));
    PROBE(sum0(@e));
    PROBE(max(@l));
    PROBE((pairkeys a => 1, b => 2)[0]);
    PROBE((pairvalues a => 1, b => 2)[0]);
    P
is_types <<~'P', { 3 => 'ArrayRef', 5 => 'Undef' }, 'what List::Util gives is still the variable';
    use List::Util qw(max uniq); my ($x, $y) = (1, 2);
    sub set { $_[0] = [] } set(max($x, $y)); PROBE($y) if ref $y;
    my @l = (1, 2);
    undef $_ for uniq @l; PROBE($l[0]) if !defined $l[0];
    P
is_types <<~'P', { 3 => 'HashRef', 5 => 'Int' }, 'croak does not come back';
    use Carp; my $x = @ARGV ? [] : {};
    croak "no" if ref $x ne 'HASH'; PROBE($x);
    my $e = 1; eval { $e = {}; confess "x" if 1; 1 } or $e = 5;
    PROBE($e);
    P
is_types <<~'P', { 3 => 'False | True', 4 => 'Int' }, 'any and all as keywords';
    use feature 'keyword_any'; no warnings; my @l = (1, 2);
    PROBE(any { $_ > 1 } @l); my $n;
    $n = any { $l[0] = 5; 1 } @l; PROBE($l[0]);
    P
finds 'use List::Util "sum"; my $u; my $s = sum(1, $u);', 'certain: Use of uninitialized value in subroutine entry at FILE line 2.', 'an undef in sum';
finds 'use List::Util "sum"; my $s = sum("a", 1);', q(certain: Argument isn't numeric in subroutine entry at FILE line 2.), 'a word in sum';
gives_up 'my $x; open my $fh, ">", \$x; print $fh "a"; PROBE($x);', 'open on a reference at FILE line 2', 'a file in a variable';
gives_up 'our $x = 1; my $g = \*x; $$g = []; PROBE($x);', '\*x, which leads to a variable at FILE line 2', 'a glob that leads to a variable';
gives_up "use Sys::Hostname ();\nmy \$x = Sys::Hostname::ghname();", 'a call of Sys::Hostname::ghname, which is no sub of this program at FILE line 3', 'a sub in C without a rule';

is_types 'PROBE($0, $$, $^O, $!, $.);', { 2 => 'Str, Int, Str, DualVar | Str, Str | Undef' }, 'variables of perl';

is_types <<~'P', { 2 => 'Str', 3 => 'Str', 5 => 'False | Str | Undef' }, 'variables of perl that the program writes';
    open my $fh, '<', $0; my $x = do { local $/; local $, = '-'; $| = 1; readline($fh) // 'x' }; PROBE($x);
    { local $@; eval { die "a\n" }; $x = "$@" } PROBE($x);
    use Config;
    PROBE($Config{ivsize}, ) if exists $Config{ivsize};
    P
is_types 'our $VERSION = version->declare("1.2"); BEGIN { our $V = version->declare("0") } our $V; my $x = $V ? [] : 1; PROBE($x);', { 2 => 'ArrayRef | Int' }, 'an object of version may be false';
finds 'my $u; open my $fh, "<", $0; print $fh $u; print STDERR $u;', "possible: Use of uninitialized value \$u in print at FILE line 2.\ncertain: Use of uninitialized value \$u in print at FILE line 2.", 'perl does not read what goes to a handle that may be closed';

is_types 'sub f { unshift @_, 1; goto &g } sub g { @_ } PROBE(scalar f([]));', { 2 => 'Int' }, 'goto to a sub that comes later';
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef', 7 => 'ArrayRef | Int', 9 => 'Str' }, 'goto &sub';
    my $x = 1;
    sub g { PROBE($_[0]); $x = []; return $_[1] } sub f { unshift @_, 7; goto &g; PROBE(1) }
    PROBE(f([]));
    sub k { my $c = \&m; if (@ARGV) { goto &$c } return 1 }
    sub m { return [] }
    PROBE(k());
    use File::Spec;
    PROBE(File::Spec->catfile('a', 'b'));
    P
gives_up "our \$v = 1; sub g { \$v } sub f { local \$v = []; goto &g } f();", 'goto &sub after local at FILE line 2', 'local before goto &sub';

is_types <<~'P', { 4 => 'Str | Undef', 5 => 'Int', 7 => 'Str | Undef', 8 => 'Str', 10 => 'Int' }, 'the options of a program';
    use Getopt::Long; use Data::Dumper; my ($name, $n, $same, @list, %all) = (undef, 1);
    $same = 1; push @ARGV, '--name=x', '--list=y', '--all=k=v', 'rest' if @ARGV;
    GetOptions( 'name=s' => \$name, 'list=s' => \@list, 'all=s' => \%all );  PROBE($name);
    PROBE($n);

    PROBE($all{k});
    PROBE(Dumper(\%all));
    GetOptions( 'many=s@' => \my $many );
    PROBE($same);
    P
gives_up 'use Getopt::Std; our $opt_a; getopts("a"); PROBE($opt_a);', '\$opt_a, which an option may set at FILE line 2', 'getopts without a hash';

is_types <<~'P', { 4 => 'Int', 5 => 'Int', 7 => 'ArrayRef | Int' }, 'the number of arguments tells which way a sub goes';
    sub f { my $x = 1; if (@_ > 2) { $x = [] } @_ == 1 or $x = {}; return $x }
    sub g { return @_ < 2 ? 1 : [] }
    PROBE(f(1));
    PROBE(g(1));
    my @l = @ARGV ? (1) : (1, 2);
    PROBE(@l != 1 ? 1 : []);
    P
finds 'use IO::File; my $x = IO::File->new("a", "w") or die; $x->binmode; print $x "a"; $x->nothing;', q(certain: Can't locate object method "nothing" via package "IO::File" at FILE line 2.), 'a file as an object';

is_types <<~'P', { 3 => 'Str', 4 => 'Str', 5 => 'Str | Undef' }, 'chomp of an assignment';
    open my $fh, '<', $0; my $n = 1;
    chomp(my $x = 7); PROBE($x);
    chomp($n = $x . 'b'); PROBE($n);
    chomp(my ($y, $z) = @ARGV); PROBE($y);
    chomp(my $l = <$fh>); chomp(my @l = <$fh>);
    P

is_types <<~'P', { 4 => 'Str | Undef', 7 => 'Int' }, 'local of a handle';
    use feature 'bareword_filehandles'; sub first_line { my $f = shift;
        local *FH; open FH, '<', $f or die; my $l = <FH>;
        PROBE($l); return $l }
    first_line($0);
    my $x = 1; { local *STDOUT; print "a"; }
    PROBE($x);
    P
gives_up 'our $X = 1; { local *X; } PROBE($X)', '\*X, which leads to a variable at FILE line 2', 'local of a glob with a variable';
gives_up 'sub f { return 1 } { local *f; } PROBE(1)', 'no rule for rv2gv at FILE line 2', 'local of a glob with a sub';
finds 'my $u; { local *STDOUT; print $u }', "possible: Use of uninitialized value \$u in print at FILE line 2.", 'print to a handle that a local has closed';

done_testing;
