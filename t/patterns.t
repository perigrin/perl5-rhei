# ABOUTME: Tests patterns: match, substitute, transliterate, split, and the variables that a match sets.
# ABOUTME: Each expected type was checked against the values that perl has there.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run qw(is_types gives_up finds);

is_types <<~'P', { 3 => 'False | True', 4 => 'Str', 5 => 'Undef', 6 => 'Str', 8 => 'Undef' }, 'a match, and what it captures';
    my $x = "key=" . @ARGV; my $m = $x =~ /k/;
    PROBE($m);
    if ($x =~ /(\w+)=/) { PROBE($1);
        PROBE($2);
        PROBE($&) }
    else {
        PROBE($1) }
    P
is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Str | Undef, Str, Str, Str | Undef', 6 => 'Str' }, 'a group that may take no part';
    my $x = "key=" . @ARGV; $x =~ /(k)/;
    PROBE($1);
    if ($x =~ /(a)?((?:x|(\d))|k)/) { PROBE($1, $2, $&, $3) }
    die if $x !~ /\((a)|[(]|([])(])|=(?:.)(?#()/;
    PROBE($&);
    P
is_types <<~'P', { 3 => 'Str | Undef, Str | Undef', 4 => 'Str, Str', 5 => 'Str', 7 => 'Str', 8 => 'Undef' }, 'a match in a list';
    my $x = "a=b" . @ARGV; my ($k, $v) = $x =~ /(\w)=(\w)/;
    PROBE($k, $v);
    if (my ($p, $q) = $x =~ /(\w)=(\w)/) { PROBE($p, $q);
        PROBE($2) }
    my ($one) = $x =~ /(a)/ or die;
    PROBE($one);
    my ($none) = "$x" =~ /(zz)/ and die; PROBE($none);
    P
is_types <<~'P', { 3 => 'Str', 4 => 'Int', 6 => 'Str, Str', 8 => 'Str | Undef' }, 'all matches';
    my $x = "a=b,c=d" . @ARGV; my @all = $x =~ /\w/g;
    PROBE($_) for @all;
    my $n = () = $x =~ /(\w)/g; PROBE($n);
    while ($x =~ /(\w)=(\w)/g) {
        PROBE($1, $2);
        my %h = "$x" =~ /(\w)=(\w)/g;
        PROBE($h{$1}) if exists $h{$1};
    }
    P
is_types <<~'P', { 4 => 'Str', 5 => 'Str', 8 => 'Str', 10 => 'Str' }, 'a block gives back the match before it';
    my $x = "ab" . @ARGV;
    $x =~ /(z)/;
    { my $y = $x =~ /(a)/ ? PROBE($1) : 0;
        if ($x =~ /(b)/) { PROBE($1) } }
    die unless $x =~ /(a)/;
    sub f { my $z = "q"; $z =~ /(zz)/; $z =~ /q/; return }
    f(); PROBE($1);
    for my $i (1, 2) { my $z = $x =~ /b/; next if $i == 1 }
    PROBE($1);
    P
is_types <<~'P', { 3 => 'Str', 5 => 'Undef', 8 => 'Undef' }, 'a sub sees the match of its caller, also through its arguments';
    if ("ab" =~ /(a)/) { f($1) }
    sub f { PROBE($_[0]);
        if ("ab" =~ /b/) {
            PROBE($_[0]) }
    }
    if ("ab" =~ /(a)/) { my $r = \$1;
        if ("ab" =~ /b/) { PROBE($$r) } }
    P
is_types <<~'P', { 3 => 'Str | Undef, Str', 4 => 'Str | Undef', 6 => 'Undef', 7 => 'Int | Undef, Int | Undef', 8 => 'False | True' }, 'names of groups, and positions';
    my $x = "key=" . @ARGV; die if $x !~ /(?<k>\w+)=(?<v>z)?/;
    PROBE($+{v}, $+{k});
    my %h = %+; PROBE($h{k}) if exists $h{k};
    { no strict 'vars';
        PROBE($+{none}) }
    PROBE($-[0], $+[1]);
    my $is = exists $+{v}; PROBE($is);
    P
is_types <<~'P', { 3 => 'False | Int, Str', 4 => 'Str', 6 => 'Str, Str', 7 => 'Int' }, 'a substitution';
    my $x = "a" . @ARGV; my $n = $x =~ s/a/b/;
    PROBE($n, $x);
    my $y = 5; if ($y =~ s/5/6/) { PROBE($y) }
    my $z = 5; my $w = $z =~ s/(5)/6/r;
    PROBE($w =~ s/x/y/r, $x);
    PROBE($z);
    P
is_types <<~'P', { 3 => 'Str', 5 => 'Int', 6 => 'Str' }, 'a substitution that runs code';
    my $x = "a1b2" . @ARGV; my $n = 0; my $last;
    $x =~ s/(\d)/PROBE($1); $n++; $last = $1; $n/ge;
    $last = "none" if !defined $last;
    PROBE($n);
    PROBE($last);
    P
is_types <<~'P', { 3 => 'Blessed[Ref], Str, Str', 5 => 'Str', 7 => 'Str | Undef', 9 => 'Str' }, 'qr gives a pattern, which keeps its groups';
    my $x = "ab" . @ARGV; my $re = qr/(a)/;
    PROBE($re, ref $re, "$re");
    if ($x =~ $re) {
        PROBE($1) }
    if ($x =~ /$re(b)/) {
        PROBE($2) }
    my @re = (qr/(a)b/, qr/z/);
    for my $p (@re) { if ($x =~ $re[0]) { PROBE($1) } }
    P
is_types <<~'P', { 3 => 'Str', 4 => 'Str | Undef, Str | Undef', 6 => 'Int', 7 => 'Str | Undef', 9 => 'Str' }, 'split';
    my $x = "a,b" . @ARGV; my @p = split /,/, $x;
    PROBE($_) for @p;
    my ($k, $v) = split /,/, $x, 2; PROBE($k, $v);
    my $n = split /,/, $x;
    PROBE($n);
    PROBE($_) for split /(;)|,/, $x;
    our @g; @g = split ' ', $x;
    PROBE($_) for @g;
    P
is_types <<~'P', { 3 => 'Int, Str', 4 => 'Str, Str', 6 => 'Int', 8 => 'Int | Undef' }, 'tr, and pos';
    my $x = "ab" . @ARGV; my $n = $x =~ tr/a-z//;
    PROBE($n, $x);
    my $up = $x =~ tr/a-z/A-Z/r; PROBE($up, $x);
    my %h = (a => 12); my $c = $h{a} =~ tr/1//;
    PROBE($h{a});
    $x =~ /a/g; pos($x) = 1;
    my $at = pos $x; PROBE($at);
    P
is_types <<~'P', { 4 => 'Str', 7 => 'Str' }, 'the variable $_';
    my @l = ("a b", "c d" . @ARGV);
    for (@l) { s/ //;
        PROBE($_) }
    my @w = map { /(\w)/ ? $1 : () } grep { /\w/ } @l;
    for my $w (@w) {
        PROBE($w) }
    P
is_types <<~'P', { 4 => 'Str', 6 => 'Undef', 8 => 'Str | Undef' }, 'a test of a captured value';
    my $x = "ab" . @ARGV; die if $x !~ /(z)?(a)/;
    if (defined $1) {
        PROBE($1) }
    else {
        PROBE($1);
        $x =~ /(b)/;
        PROBE($1) }
    P
is_types <<~'P', { 3 => 'Str', 6 => 'Str | Undef' }, 'an empty pattern is the last one that matched';
    my $x = "ab" . @ARGV; die if $x !~ /(a)/;
    if ($x =~ m{(?:)}) { PROBE($&) }
    die if $x !~ /(a)/;
    if ($x =~ //) {
        PROBE($1) }
    P

finds 'my $u; my $m = $u =~ /a/;',      'certain: Use of uninitialized value $u in pattern match (m//) at FILE line 2.', 'a match of undef';
finds 'my $u; $u =~ s/a/b/;',           'certain: Use of uninitialized value $u in substitution (s///) at FILE line 2.', 'a substitution in undef';
is_types 'my $n = eval { $1 =~ tr/a/b/ }; my $m = eval { "ab" =~ /()/; $1 =~ tr/a/b/ }; PROBE($n, $m);', { 2 => 'Int | Undef, Int | Undef' }, 'tr of a $1 that is undef or empty does not die';
finds 'my $u; my $n = $u =~ tr/a/b/;',  'certain: Use of uninitialized value $u in transliteration (tr///) at FILE line 2.', 'tr of undef';
finds 'my $u; my @l = split /,/, $u;',  'certain: Use of uninitialized value $u in split at FILE line 2.', 'split of undef';
finds 'my $u; my $m = "a" =~ /$u/;',    'certain: Use of uninitialized value $u in regexp compilation at FILE line 2.', 'a pattern with undef';
finds 'my $x = "a"; my $m = $x =~ /(b)?a/ && $1 . "c";', 'possible: Use of uninitialized value $1 in concatenation (.) or string at FILE line 2.', 'a group that may take no part';
finds 'my $re = qr/a/; my $m = "a$re" =~ /$re/; my $s = $re . "b";', '', 'a pattern may be a string';

gives_up 'my $y; my $m = "a" =~ /a(?{ $y = 1 })/; PROBE($y);', 'code in a pattern at FILE line 2', 'code in a pattern';
gives_up 'use re "eval"; my $y = 2; my $p = shift; my $m = "b" =~ /b$p/; PROBE($y);', 'code in a pattern at FILE line 2', 'a pattern that may have code when it runs';
gives_up 'my $x = "1"; $x =~ s/1/2/ee; PROBE($x);', qr/no rule for .* at FILE line 2/, 'a substitution that compiles code';
is_types <<~'P', { 3 => 'Str | Undef' }, 'an element of %+ as an argument may keep what it had when it was first read';
    sub f ($x, $y = 1, @) { no warnings;
        while ('ab' =~ /(?<a>\w)/) { PROBE($_[1]); last } }
    f(1, $+{a});
    P
is_types <<~'P', { 3 => 'Undef', 8 => 'Str' }, 'goto &sub forgets what the sub matched';
    no warnings;
    sub after { PROBE($&) }
    sub first { "ab" =~ /b/ or die; goto &after }
    first();
    if ("c" =~ /c/) { sub again { PROBE_NOT($&) } first2() }
    sub PROBE_NOT { }
    sub first2 { "ab" =~ /b/ or die; goto &other } sub other { PROBE($&) }
    P
is_types <<~'P', { 3 => 'DualVar | Str', 4 => 'DualVar | Str' }, 'tr and chop leave an empty string as it is, with its number';
    use Scalar::Util 'dualvar'; no warnings;
    my $d = dualvar(5, ''); $d =~ tr/a-z//d; PROBE($d);
    my $e = dualvar(5, ''); chop $e; PROBE($e);
    P
is_types <<~'P', { 4 => 'ArrayRef | Str', 6 => 'Str', 7 => 'Str' }, 's///r that finds nothing gives the variable itself';
    no warnings;
    my $x = 'abc'; for ($x =~ s/z//r) { $_ = [] }
    PROBE($x);
    my $y = 'abc'; $_ = [] for map { s/z//r } $y;
    PROBE($y);
    my $n = 5; my $m = $n =~ s/z//r; PROBE($m);
    P

is_types <<~'P', { 4 => 'Str | Undef', 5 => 'Str | Undef' }, 'a variable of a match may be written to itself';
    no warnings; "a" =~ /(a)/;
    sub f {
        $_[0] = $_[0]; PROBE($_[0]);
        $_[0] = $_[0] =~ s/z//r; PROBE($_[0]) }
    f($1);
    P
is_types <<~'P', { 5 => 'Str', 6 => 'Str | Undef', 7 => 'Str | Undef', 8 => 'Str | Undef' }, 'a match of what cannot be empty proves the string defined';
    no warnings;
    my ($s, $t, $u) = @ARGV;
    if ($s =~ /b|c+/) {
        PROBE($s) }
    else { PROBE($s) }
    if ($t =~ /b*/) { PROBE($t) }
    if ($u !~ /b/) { PROBE($u) }
    P

is_types <<~'P', { 3 => 'Str | Undef', 4 => 'Str | Undef' }, 'a match does not say it of a variable that it writes';
    no warnings;
    sub f { if ($_[0] =~ /(x)?b|c/) { PROBE($_[0]) }
        "ab" =~ /b/; $_[0] =~ /c/ or PROBE($_[0]) }
    "bc" =~ /(b)/; f($1);
    P

is_types <<~'P', { 4 => 'Str, Str, Str | Undef', 6 => 'Str, Str | Undef' }, 'a match of many turns gives the groups of the first one';
    no warnings;
    for my $line (@ARGV) {
        if (my ($k, $v, $next) = $line =~ /(\w)=(\d)/g) { PROBE($k, $v, $next) }
        my ($p, $q) = $line =~ /(\w)(=)?/g or next;
        PROBE($p, $q);
    }
    P
finds <<~'P', <<~'W', 'the undef of a group that a pattern has not, or may pass over';
    my $line = $ARGV[0] // 'x';
    if ($line =~ /(a)|b(c)/) {
        my $n = "$1";
        $n = "$3";
    }
    if (my ($p, $q) = $line =~ /(a)(b)?/) { $p = "$p$q" }
    P
    possible: Use of uninitialized value $1 in string at FILE line 4.
    certain: Use of uninitialized value $3 in string at FILE line 5.
    possible: Use of uninitialized value $q in concatenation (.) or string at FILE line 7.
    W
is_types <<~'P', { 4 => 'Str | Undef, Str' }, 's///r that finds nothing says nothing of its string';
    no warnings;
    my $u = $ARGV[0]; my $v = $u;
    my $w = $u =~ s/b/c/r; PROBE($w, "$v");
    P

is_types <<~'P', { 3 => 'Str', 5 => 'Str', 7 => 'Str', 9 => 'Int' }, 'what the replacement sees is a string already';
    our $x;
    sub seen { PROBE($x); return 'a' } $x =~ s/^/seen()/e;
    $x = 5;
    $x =~ s/5/PROBE($x); 'b'/ge;
    $x = [];
    $x =~ s/A/PROBE($x); 'b'/e;
    $x = 5;
    my $y = $x =~ s/5/PROBE($x); 'b'/er;
    P

# A constant in a foreach may not be written, so perl dies before it says that it is undef.
finds <<~'P', <<~'F', 's/// on what may be a constant';
    for my $x (undef) { eval { $x =~ s/1/X/ } }
    my $u; for my $x ($u) { $x =~ s/1/X/ }
    P
    possible: Use of uninitialized value $x in substitution (s///) at FILE line 2.
    certain: Use of uninitialized value $x in substitution (s///) at FILE line 3.
    F

# (Perl writes them when a pattern has such a verb.)
gives_up "package A; our \$$_ = []; say 1 if 'a' =~ /(*:seen)a/; PROBE(\$$_);", "a write to \\\$A::$_ at FILE line 2", "\$$_" for qw(REGMARK REGERROR);

done_testing;
