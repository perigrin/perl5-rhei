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
is_types <<~'P', { 3 => 'Inf | Int', 4 => 'Inf | Int | Undef', 5 => 'Inf | Int', 6 => 'Int', 7 => 'Str | Undef', 8 => 'Int | Undef' }, 'numbers of List::Util';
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
is_types 'our $x = 1; my $g = \*x; ${*$g} = []; PROBE($x);', { 2 => 'ArrayRef' }, 'and the variable that it leads to';
finds 'sub Other::f { 1 } say "x"; Other::g(1); say 1 + undef;', 'certain: Undefined subroutine &Other::g called at FILE line 2.', 'a sub that is nowhere, and nothing runs after it';
finds 'sub g; if (@ARGV) { g(1) } say "x";', 'certain: Undefined subroutine &main::g called at FILE line 2.', 'one that is only declared';
finds 'no strict "refs"; for my $n (1, 2) { say f() if $n == 2; *{"f"} = sub { 5 } }', 'possible: Undefined subroutine &main::f called at FILE line 2.', 'one that the program makes later';
is_types 'my $x = 1; eval { $x = "a"; nosuch(); $x = []; }; PROBE($x);', { 2 => 'Str' }, 'what an eval does before it';
gives_up 'use constant AUTOLOAD => 1; f(1); say 2;', 'a call of main::f, which is no sub of this program at FILE line 2', 'one that an AUTOLOAD in C takes';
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
is_types 'our $X = 1; { local *X; } PROBE($X)', { 2 => 'Int' }, 'local of a glob with a variable';
is_types 'sub f { return 1 } { local *f; } PROBE(f())', { 2 => 'Int' }, 'local of a glob with a sub';
finds 'my $u; { local *STDOUT; print $u }', "possible: Use of uninitialized value \$u in print at FILE line 2.", 'print to a handle that a local has closed';


# What a review of the rules for modules and common functions found
is_types <<~'P', { 5 => 'ArrayRef', 7 => 'ArrayRef' }, 'glob and backticks read what they get';
    my $x = 1; my $y = 1;
    sub f { $x = []; '*.c' }
    my @g = glob(f());
    PROBE($x);
    my $o = `echo @{[ $y = [] ]}`;
    PROBE($y);
    P
is_types <<~'P', { 5 => 'Int', 6 => 'ArrayRef | HashRef' }, 'for with builtin::indexed';
    no warnings 'experimental';
    my @l = ([], {});
    for my ($i, $e) (builtin::indexed @l) {
        PROBE($i);
        PROBE($e);
    }
    P
is_types <<~'P', { 6 => 'HashRef | Undef', 7 => 'ArrayRef | Int' }, 'a weak reference that was followed';
    use Scalar::Util 'weaken';
    my $o = { a => 1 }; my $w = $o; weaken $w;
    say $w->{a};
    undef $o;
    PROBE($w);
    PROBE($w ? 1 : []);
    P
is_types <<~'P', { 5 => 'Int' }, 'a weak reference to a parent';
    use Scalar::Util 'weaken';
    my $node = { kids => [] };
    { my $par = { n => 1 }; $node->{par} = $par; weaken $node->{par}; say $node->{par}{n} }
    if ($node->{par}) { say 'there' } else { say 'gone'; PROBE(1) }
    P
is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Int', 5 => 'Str | Undef' }, 'a module with a reference to @ARGV';
    BEGIN { package Opt; my $argv = \@ARGV; sub next_arg { return shift @$argv } }
    PROBE($ARGV[0]);
    if (@ARGV) { say 'args'; PROBE(1) }
    PROBE(Opt::next_arg());
    P
is_types <<~'P', { 4 => 'Scalar' }, 'English names for variables of perl';
    use English;
    eval { die [] };
    PROBE($EVAL_ERROR);
    say 'failed' if $EVAL_ERROR;
    P
is_types <<~'P', { 4 => 'Scalar' }, 'a reference to $@ from a BEGIN block';
    our $r; BEGIN { $r = \$@ }
    eval { die [] };
    PROBE($$r);
    P
is_types <<~'P', { 7 => 'Scalar', 8 => 'ArrayRef | Int' }, 'GetOptions into references in a hash';
    use Getopt::Long;
    @ARGV = ('--name=x', '--list=y');
    my ($name, @list);
    my %h = (name => \$name, list => \@list);
    GetOptions(\%h, 'name=s', 'list=s');
    PROBE($name);
    PROBE(@list ? 1 : []);
    P
is_types <<~'P', { 5 => 'Int', 7 => 'Str' }, 'Encode may empty what it reads';
    use Encode qw(encode decode);
    my $bytes = 'abc';
    my $text = decode('UTF-8', $bytes, Encode::FB_CROAK);
    if ($bytes eq 'abc') { say 'same' } else { say 'emptied'; PROBE(1) }
    my $n = 5; my $out = encode('UTF-8', $n, 1);
    PROBE($n);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Int' }, 'a count and a very large number';
    my @a = (1);
    PROBE(@a < ~0 ? 1 : []);
    PROBE(@a < 1e19 ? 1 : []);
    P
is_types <<~'P', { 4 => 'Str | Undef', 5 => 'ArrayRef | Int' }, 'eof() goes to the next file';
    @ARGV = ($0);
    eof();
    PROBE($ARGV);
    PROBE(@ARGV ? 1 : []);
    P
is_types <<~'P', { 5 => 'HashRef | Str' }, 'a read that fails';
    my $k = {};
    open my $fh, '<', '/no/such';
    read $fh, $k, 3;
    PROBE($k);
    P
is_types <<~'P', { 3 => 'Str | Undef' }, 'a time that is out of range';
    my $t = localtime(1e30);
    PROBE($t);
    P
is_types <<~'P', { 3 => 'Inf | NaN | Num', 4 => 'Inf | NaN | Num', 5 => 'Inf | Int' }, 'sum of words, and a product that is too large';
    use List::Util qw(sum product);
    PROBE(sum('3.5 apples', 1));
    PROBE(sum('infinite', 1));
    PROBE(product(1e200, 1e200));
    P
is_types <<~'P', { 3 => 'Str | Undef' }, 'catfile without a name';
    use File::Spec;
    PROBE(File::Spec->catfile());
    P
is_types <<~'P', { 3 => 'Str', 5 => 'Str' }, 'strings with a NUL';
    my $k = "0\0a";
    PROBE($k || []);
    my $z = "\0";
    PROBE($z || []);
    P
is_types <<~'P', { 3 => 'Int' }, 'require of a file that is not loaded yet';
    my $x = require Carp;
    PROBE($x);
    P
is_types <<~'P', { 3 => 'False | Int' }, 'tainted';
    use Scalar::Util 'tainted';
    PROBE(tainted(1));
    P
is_types <<~'P', { 4 => 'False | Str' }, 'chop of a boolean';
    my $f = !!0;
    chop $f;
    PROBE($f);
    P
is_types <<~'P', { 6 => 'ArrayRef | Int' }, 'DESTROY in a module, and @ISA in the program';
    BEGIN { eval 'package Gd; sub new { bless {}, shift } sub DESTROY { $main::k = [] } 1' or die }
    package Cl { our @ISA; }
    our $k = 1;
    { my $g = Gd->new }
    PROBE($k);
    P
gives_up <<~'P', q(%e, which has another name too at .*), 'another name for %ENV';
    our %e; BEGIN { *e = \%ENV }
    $ENV{X} = [];
    PROBE($ENV{X});
    P
gives_up <<~'P', q(a state variable of a closure that ran before the program at .*), 'state in closures that a BEGIN block made';
    our ($f, $g);
    BEGIN { ($f, $g) = map { my $k = $_; sub { state $n = [$k]; $n } } 0, 1; $f->() }
    PROBE($f->());
    PROBE($g->());
    P
gives_up <<~'P', q(a use of the names of a package at .*), 'a reference to the names of a package';
    our $s; BEGIN { $s = \%main:: }
    PROBE(exists $s->{STDOUT} ? 1 : []);
    PROBE(exists $main::{STDOUT} ? 1 : []);
    P
gives_up <<~'P', q(data that is tied, which was there before the program ran at .*), 'a reference to $#x';
    our (@x, $n); BEGIN { @x = (1, []); $n = \$#x }
    $$n = 0;
    PROBE($x[1]);
    PROBE(@x == 2 ? 1 : []);
    P
gives_up <<~'P', q(it takes too long to read at .*), 'a long list of hashes';
    our $x;
    BEGIN { my $c = $x = {}; for (1 .. 5000) { $c->{n} = {}; $c = $c->{n} } }
    my $c = $x;
    while ($c->{n}) { $c = $c->{n} }
    P
finds <<~'P', '', 'glob and backticks have no undef';
    my @g = glob('*.c');
    my $x = `echo a`;
    P
finds <<~'P', '', 'a pattern from a BEGIN block';
    our $RE; BEGIN { $RE = qr/a(.)/ }
    say $1 if 'ab' =~ $RE;
    P
finds <<~'P', '', 'a file without a name';
    open my $tmp, '+>', undef or die;
    P
finds <<~'P', '', 'encode_utf8 of undef';
    use Encode; my $u;
    my $x = Encode::encode_utf8($u);
    $x = Encode::decode_utf8($u);
    P
finds <<~'P', '', 'a word that a BEGIN block used as a number';
    our $m;
    BEGIN { $m = 'abc'; no warnings; my $z = $m + 1 }
    my $q = $m + 1;
    P
finds <<~'P', '', 'utime with undef';
    utime undef, undef, '/no/such';
    P
is_types <<~'P', { 4 => 'ArrayRef' }, 'reduce does not give the first one if there are more';
    use List::Util 'reduce';
    my $r = reduce { [$a, $b] } 1, 2;
    PROBE($r);
    P
finds <<~'P', 'certain: Use of uninitialized value $u in glob at FILE line 2.', 'and an undef in glob is found';
    my $u; my @g = glob($u); my @i = (1); for my ($i, $e) (builtin::indexed @i) { say $i + 1 }
    P
is_types <<~'P', { 4 => 'Scalar' }, 'autoflush';
    use IO::Handle; my $x = STDOUT->autoflush(1);
    STDERR->autoflush; open my $fh, '<', $0 or die; $fh->autoflush(0);
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Str' }, 'getopts into variables named after the options';
    use Getopt::Std; our ($opt_a, $opt_b); $opt_b = 'x'; @ARGV = ('-b', 'a'); getopts('ab:');
    PROBE($opt_a);
    PROBE($opt_b);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int | Undef' }, 'reductions starts with the first one';
    use List::Util 'reductions';
    PROBE((reductions { [$a] } 1, 2)[0]);
    P
is_types <<~'P', { 2 => 'Str | Undef' }, 'substr of a constant, given to a sub';
    my $i = @ARGV; PROBE(substr("abc", $i, 1));
    P
is_types <<~'P', { 4 => 'ArrayRef | HashRef | Undef', 6 => 'ArrayRef | HashRef | Undef' }, 'a block in a sub that calls itself';
    use List::Util qw(first any);
    sub walk ($t, $x) { my $w = $t->{x} ? {} : [];
        return first { PROBE($x); ref } ($t->{k} ? walk($t->{k}, $w) : ()), $w }
    my $r = walk({ k => { x => 1, k => { x => 0 } } }, undef);
    PROBE($r);
    P
finds <<~'P', '', 'a block that never runs has nothing wrong';
    use List::Util 'reduce';
    say reduce { $a + $b } 5;
    P
is_types <<~'P', { 3 => 'Str | Undef', 6 => 'Str', 7 => 'Str' }, 'a piece of a string that is a piece itself';
    sub cut { my $n = $_[1]; $_[0] = 'xyz' if !$n; cut(substr($_[0], 0, 2), $n - 1) if $n;
        PROBE($_[0]) if @ARGV > 5; return }
    my $x = 'abcdef'; my $y = 'abcdef';
    cut(substr($x, 1, 3), 2);
    PROBE($x);
    cut($y, 0); PROBE($y);
    P
is_types <<~'P', { 4 => 'Int | Undef, Int', 7 => 'Int | Undef', 9 => 'Str | Undef', 11 => 'Int' }, 'a list assignment passes over the undef that is a constant of perl';
    my @odd = (1, 2, 3); my $n;
    for my ($x, $y) (@odd) {
        ($y, $n) = (5, 6); PROBE($y, $n);
    }
    sub f {
        ($_[0]) = (3); PROBE($_[0]) }
    f(undef); f(my $z);
    for my ($x, $y) (@odd) { if (($y) = 'ab' =~ /(b)/) { PROBE($y) } }
    my $w; for my $e ($w) {
        ($e) = (4); PROBE($e) }
    P
is_types <<~'P', { 3 => 'Blessed[Ref[Hash]] | Int', 4 => 'Int', 5 => 'Inf | NaN | Num' }, 'the sum of a lone object';
    use List::Util qw(sum sum0); no warnings;
    PROBE(sum0(bless {}, 'Thing'));
    PROBE(sum([]));
    PROBE(sum(1, bless {}, 'Thing'));
    P
is_types <<~'P', { 5 => 'Num', 6 => 'ArrayRef | False | Str | Undef', 8 => 'Int', 9 => 'Str | Undef' }, 'looks_like_number tells what is no number';
    use Scalar::Util 'looks_like_number'; no warnings;
    my $n = @ARGV; my %h = (a => $ARGV[0]);
    my $x = $n == 1 ? 7 : $n == 2 ? [] : $n == 3 ? undef : $n == 4 ? 1.5 : $n == 5 ? 'word' : 1 == 2;
    if (looks_like_number($x)) { PROBE($x) }
    else { PROBE($x) }
    my $y = $n ? 7 : undef;
    if ($n && looks_like_number $y) { PROBE($y) }
    unless (looks_like_number($h{a})) { PROBE($h{a}) }
    P
is_types <<~'P', { 3 => 'False | Int', 5 => 'ArrayRef | True', 7 => 'ArrayRef | True', 9 => 'Str' }, 'nor does it write to the other constants of perl';
    use builtin 'true'; no warnings; my %none;
    sub f { ($_[0]) = (6); PROBE($_[0]) }
    f(3 == 4); f(!$ARGV[0]); f(defined $none{a}); f("a" =~ s/b//r eq "b");
    for my $e (!!1) { ($e) = ([]); PROBE($e) }
    my $r = \true; ($$r) = ([]);
    PROBE($$r);
    sub g { ($_[0]) = ('a');
        PROBE($_[0]) }
    g(scalar(keys %none));
    P

finds 'for my $e (!!1) { ($e) = (undef); my $n = "$e" }', 'possible: Use of uninitialized value $e in string at FILE line 2.', 'a write of undef that perl passes over';
finds 'my $z; sub f { } f(substr($z, 0, 1)); for (substr($z, 0, 1)) { my $q = 1 }', '', 'a substr that waits until it is read';
finds 'my $u; my %h; my $n = exists $h{$u};', 'certain: Use of uninitialized value $u in exists at FILE line 2.', 'exists with undef';

# perl makes one operator of index and a comparison with -1.
is_types <<~'P', { 3 => 'False | True', 4 => 'False | True', 5 => 'False | True', 6 => 'Int' }, 'index and rindex, compared';
    my $s = 'abc';
    PROBE(scalar(index($s, 'a') == -1));
    PROBE(scalar(index($s, 'a') != -1));
    PROBE(scalar(rindex($s, 'a') >= 0));
    PROBE(index($s, 'a'));
    P

# Methods that only code from elsewhere may call: each is read once for all of its calls, also when there
# was news and everything is read again.
finds <<~'P' . join( "\n", map { "sub deep$_ (\$self) { return " . join( '->', '$self', ( 'deep' . ( $_ - 1 ) ) x 3 ) . ' }' } 1 .. 8 ), '', 'methods that call each other many times';
    my $kept;
    sub show ($code) { $code->(bless []); return $kept }
    sub deep0 ($self) { $kept = [$self, $kept]; return $self }
    P

# An inner call of a method ends, or dies, before its variable has a value. That is nothing to the outer one.
for ( [ '$n->name', 'by code that nobody can see' ], [ '$self->esc($n->name)', 'by way of another method' ], [ 'eval { $self->rule($n . 1) }', 'by itself' ] ) {
    my ( $call, $how ) = @$_;
    for my $end ( 'die "x"', 'return' ) {
        is_types <<~"P", { 4 => 'Str' }, "a variable of a method that is called again $how: $end";
            use experimental 'class';
            class A { method rule (\$n) { my \$str; $end if \$n eq 'x1'; \$str = lc \$n; $call;
            PROBE(\$str) } method esc (\$s) { return \$s } method all (\$ir) { for my \$r (\@\$ir) { \$self->rule(\$r) } } }
            P
    }
}

# What a test told about a value from outside, which may be a reference, holds after a call that does not write it.
finds <<~'P', '', 'a field that was tested, after a call of a method';
    use experimental 'class';
    class A { field $f :param = undef; method other { return 3 }
    method go { return defined $f && $self->other > $f } }
    P
finds <<~'P', 'possible: Use of uninitialized value $f in numeric gt (>) at FILE line 4.', 'and after one that may write it';
    use experimental 'class';
    class A { field $f = 1; method other { $f = undef; return 3 }
    method go { return defined $f && $self->other > $f } }
    P

done_testing;
