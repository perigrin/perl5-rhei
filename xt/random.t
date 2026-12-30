# ABOUTME: Writes random programs from what Devel::Rhei has rules for, and holds its answers to what perl does.
# ABOUTME: RHEI_PROGRAMS is how many, and RHEI_SEED the seed of the first, to run one again.
use v5.44;
use Test2::V0;
use List::Util 'max';
use lib 't/lib';
use Run;

my $programs = $ENV{RHEI_PROGRAMS} // 300;
my $first    = $ENV{RHEI_SEED}     // 1;

our @VARS = qw($a1 $b1 $g1 $h1);
our @ARRAYS = qw(@l1 @k1);    # a `my` and an `our`, as the hashes are
our @HASHES = qw(%m1 %n1);
our ( $depth, $in_loop, $in_sub, $in_defer );
our $main = '';             # the package of f1, f2 and f3, if it is not this one
our $signals = 0;
our $files         = 0;       # the program reads files when it runs
our $small = 0;               # the program is a small one
our $globs = 0;               # the program gives names other things
our $asks  = 0;               # it has subs that ask for something of their arguments
our $calls_by_perl;            # the program has code that perl calls
our $nest = 0;               # how many expressions this one is in

sub pick (@from) { return $from[ rand @from ] }

# A sub's arguments. Perl does not hold on to them, so most subs do, or a sub reads what was freed.
my @ARGUMENTS = qw($_[0] $_[1] $_[-1]);
my $hold      = 'my @held = \(@_); ';

# What a sub starts with: a signature or not, and the names that it has then
sub parameters () {
    my $held  = rand() < .9 ? $hold : '';
    my $guard = "return if \$calls++ > 8; $held";
    my $given = sub { '($calls++ > 8 ? undef : ' . expr(1) . ')' };    # (it may call the sub itself)
    my $way   = int rand 8;
    return ( '', $guard ) if $way < 2;
    return ( '', $guard . 'my ($p1, $p2) = @_; ', '$p1', '$p2' ) if $way == 2;
    return ( '', $guard . 'my $p1 = shift; my $p2 = @_ ? pop : ' . expr(0) . '; ', '$p1', '$p2' ) if $way == 3;
    return ( '($p1' . ( rand() < .8 ? ' = ' . $given->() : '' ) . ', $p2' . pick( ' = ', ' //= ', ' ||= ' ) . $given->() . pick( ')', ', @)', ', @p)', ', @p)', ', @p)', ', %p)' ), $guard, '$p1', '$p2' );
}

sub call_to ( $name, $l = 1 ) {
    return rand() < .1 ? "&$name" : "$name(" . pick( '', '', list(), list(), join( ', ', map { place() } 1 .. pick( 1, 2, 3 ) ), items() ) . ')';
}

sub constant () { return pick( qw(1 0 2.5 (undef) [] +{} "w" "" "7" "0" !!1 !!0 9**9**9), '-3', '"3.0"' ) }

sub part () {
    return pick( map { ( "\$ra->[$_]", "\$\$ra[$_]" ) } 0, 1, -1 ) if rand() < .2;
    return pick( '$rh->{a}', '$rh->{b}', '${$rh}{a}', '$rh->{' . pick(@VARS) . '}' ) if rand() < .15;
    my $holder = pick( @ARRAYS, @HASHES );
    my $name   = substr $holder, 1;
    return "\$$name" . pick( '[0]', '[1]', '[2]', '[-1]', '[!!' . pick(@VARS) . ']', '[$#' . $name . ']' ) if $holder =~ /^\@/;
    return "\$$name" . pick( '{a}', '{b}', '{' . pick(@VARS) . '}' );
}

sub place () { return rand() < .3 ? part() : rand() < .1 ? '$$rs' : pick(@VARS) }

# a list of anything, for map, sort and others
sub items () {
    return pick(
        @ARRAYS, @ARRAYS, @HASHES, '@ARGV', list(), '()',
        'keys ' . pick(@HASHES), 'values ' . pick(@HASHES), 'reverse(' . pick( @ARRAYS, list() ) . ')',
        'map { ' . pick( '$_', '($_, 1)', '()', '$_ => ' . expr(0), expr(1) ) . ' } ' . pick( @ARRAYS, 'keys ' . pick(@HASHES), list() ),
        'grep { ' . pick( '$_', 'defined', '!ref', 'ref $_ eq "ARRAY"', expr(1) ) . ' } ' . pick( @ARRAYS, list() ),
        'sort(' . pick( '', '{ $a <=> $b } ', '{ $b cmp $a } ', "${main}f1 ", '{ ' . expr(0) . ' } ' ) . pick( @ARRAYS, 'keys ' . pick(@HASHES), list() ) . ')',
        '@l1[0, 1]', '@k1[1, -1]', '@m1{"a", "c"}', '@n1{' . pick(@VARS) . ', "b"}', '%m1{"a", "b"}', '%l1[0, 1]',
        '@$ra', '@{$ra}[0, 1]', 'keys %$rh', 'values %$rh', '%$rh', '$rf->(' . expr(0) . ')',
        'splice(' . pick(@ARRAYS) . pick( '', ', 1', ', 0, 1', ', 1, 1, ' . expr(0) ) . ')',
        'delete @m1{"a", "b"}', '(' . list() . ')[' . pick( '0', '1', '0, 1', '-1' ) . ']',
    );
}

my @CLASSES = qw(C1 C1 C2 C2 C3 Pt Kid);
my @METHODS = qw(m1 m1 m2 m2 m3 set get x size new);

# $o and $p are objects of packages, and $q of a class with fields
sub an_object () { return pick( qw($o $o $p $p $q $q), place() ) }

sub arguments_of () {
    my $way = int rand 4;
    return $way == 0 ? '' : '(' . ( $way == 1 ? list() : $way == 2 ? place() : items() ) . ')';
}

sub object_expr ($l) {
    my $way = int rand 19;    # (a pick would write each of them, and what is in them)
    return 'eval { ' . an_object() . '->' . pick(@METHODS) . arguments_of() . ' }' if $way < 5;
    return 'eval { ' . pick(@CLASSES) . '->' . pick(@METHODS) . arguments_of() . ' }' if $way == 5;
    return 'eval { ' . pick(@CLASSES) . '->new(' . pick( '', 'x => ' . expr(0), 'a => 1', '@ARGV' ) . ') }' if $way == 6;
    return pick( '$o->m1', '$p->m1' ) . arguments_of() if $way == 7;
    return pick( '$q->get', '$q->x', '(scalar($q->all))', '$o->{n}', '$p->[0]' ) if $way < 10;
    return '$q->set(' . expr($l) . ')' if $way == 10;
    return '($o->{n} = ' . expr($l) . ')' if $way == 11;
    return '(bless ' . pick( '{}', '[]', '[' . expr(0) . ']', '$ra', '$rh', '$rs', '$o', '$p', '\\my $new' ) . ', ' . pick( map { qq("$_") } qw(C1 C2 C3 0 ARRAY) ) . ')' if $way == 12;
    return 'eval { bless ' . place() . ', ' . pick( '"C1"', '"C2"', place() ) . ' }' if $way == 13;
    return pick(qw(ref blessed reftype)) . '(' . an_object() . ')' if $way == 14;
    return '(' . an_object() . ' isa ' . pick(@CLASSES) . ')' if $way == 15;
    return 'eval { ' . an_object() . '->' . pick(qw(can isa)) . '(' . pick( map { qq("$_") } @METHODS, @CLASSES ) . ') }' if $way == 16;
    return 'eval { my $name = ' . pick( '"m1"', '"m2"', '$rf', '@ARGV ? "m1" : "m2"' ) . '; ' . an_object() . '->$name' . arguments_of() . ' }';
}

sub object_statement () {
    my $way = int rand 10;
    return '$o = ' . pick( 'C1->new', 'bless({n => ' . expr(1) . '}, "C1")', 'C1->new(' . list() . ')', '(eval { $p->new } // $o)' ) . "\n    if (reftype(\$o) // '') ne 'HASH' || rand() < .5;\n" if $way == 0;
    return '$p = bless [' . items() . '], ' . pick( '"C2"', '"C1"' ) . ";\n"         if $way == 1;
    return '$q = ' . pick( 'Pt->new', 'Kid->new', 'Pt->new(x => ' . expr(1) . ')', 'Kid->new(x => ' . expr(1) . ')' ) . ";\n" if $way == 2;
    return 'bless ' . pick(qw($ra $rh $rs $o $rf)) . ', ' . pick( '"C1"', '"C2"', '"C3"' ) . ";\n" if $way == 3;
    return '@C2::ISA = ' . pick( '"C1"', '("C3", "C1")', '()' ) . ";\n"             if $way == 4 && rand() < .3;
    my $it   = pick( '$o', '$p', '$q', pick(@VARS) );
    my $test = pick( "ref $it", "blessed $it", "defined blessed $it", "$it isa C1", "$it isa Pt", "ref($it) eq 'C1'", "reftype($it) eq 'ARRAY'", "blessed $it && $it->can('m2')", "blessed $it && $it->isa('C1')", "ref $it ne 'C2'" );
    return "if ($test) { PROBE($it, ref $it);\n" . statement() . "} else { PROBE($it);\n" . statement() . "}\n" if $way < 7;
    return pick( '$q->set', '$o->m1', '$p->m1' ) . '(' . items() . ");\n"          if $way == 7;
    return 'PROBE(); $z1 = eval { my $got = ' . pick( an_object(), pick(@CLASSES) ) . '->' . pick(@METHODS) . '(' . pick( '', constant() ) . "); print STDERR \"on \", __LINE__, \"\\n\"; \$got }; warn \$@ if \$@;\n" if $way == 8;
    return 'PROBE($o, $p, $q, scalar($q->x), scalar($q->get), scalar($q->all), $o->{n}, $p->[0], ref $o, blessed $p, reftype $q);' . "\n";
}

# The packages and classes, each with some methods
sub destroyer ($word) {
    return '' if !$calls_by_perl || rand() < .4;
    local $main = 'main::';
    return "$word DESTROY " . called_block( $word eq 'sub' ? 'my $self = shift;' : '', '$self', $word eq 'sub' ? () : '$y' ) . "\n";
}

# Classes with the same names, and little in them. A program with these is read in no time
sub SMALL_CLASSES () {
    my $one = sub ($word) { local $main = 'main::'; return $calls_by_perl && rand() < .5 ? destroyer($word) : '' };
    return 'package C1 { sub new { my $c = shift; return bless {n => ' . pick( '1', '[]', '$_[0]' ) . '}, ref($c) || $c } sub m1 { my $self = shift; ' . pick( 'return $self->{n}', '$self->{n} = shift; return', 'return [$self]' ) . ' } sub m2 { return $_[1] } ' . $one->('sub') . "}\n"
        . "package C2 { our \@ISA; sub m1 { my \$self = shift; return " . pick( '$self->SUPER::m1(@_)', '$self', '1' ) . " } }\n"
        . 'package C3 { sub m3 { return 3 } ' . pick( '', 'our $AUTOLOAD; sub DESTROY {} sub AUTOLOAD { PROBE($AUTOLOAD); return $_[1] }' ) . " }\n"
        . 'class Pt { field $x :param = 1; field $y = []; field @fl; field %fh; method x { return $x } method get { return $y } method all { return @fl } method size { return scalar(%fh) } method set ($v = undef, @) { $y = $v; return $self } method m1 { return $y } method m2 { return $x } ' . "}\n"
        . "class Kid :isa(Pt) { field \$z = 2; method m3 { return \$z } }\n";
}

sub method ( $word, $name, @more ) {
    local ( $in_sub, $in_loop, $in_defer, $depth ) = ( 1, 0, 0, 1 );
    my ( $signature, $start, @names ) = parameters();
    if ( $word eq 'sub' && $signature ) { $signature =~ s/^\(/(\$self = undef, /; $signature =~ s/, \$p1,/, \$p1 = 2,/ }
    my $self = $word eq 'method' || $signature ? '' : rand() < .5 ? 'my $self = shift; ' : 'my ($self) = @_; ';
    local @VARS   = ( @VARS, @names, '$self', @more );
    local @ARRAYS = rand() < .3 ? ( @ARRAYS, '@_' ) : @ARRAYS;
    return "$word $name $signature { " . ( $start =~ s/(?=my \$p1 = shift|my \(\$p1)/$self/r . ( $start =~ /my \$p1 = shift|my \(\$p1/ ? '' : $self ) ) . "\n" . join( '', map { statement() } 1, 2 ) . "}\n";
}

sub classes () {
    return SMALL_CLASSES() if $small;
    local $main = 'main::';
    my $super = pick( '$self->SUPER::m1(1)', '$self->SUPER::m1(@_)', 'eval { $self->SUPER::m2 }' );
    my $code  = 'package C1 { sub new { my $c = shift; return bless {n => ' . pick( '1', '[]', '$_[0]', 'scalar(@_)' ) . '}, ref($c) || $c }' . "\n" . method( 'sub', 'm1' ) . method( 'sub', 'm2' ) . destroyer('sub') . "}\n";
    $code .= "package C2 { our \@ISA; BEGIN { }\n" . pick( method( 'sub', 'm1' ), "sub m1 { my \$self = shift; return $super }\n", '' ) . "}\n" =~ s/ BEGIN \{ \}//r;
    $code =~ s/ BEGIN \{ \}//;
    $code .= "package C3 { " . method( 'sub', 'm3' ) . ( $calls_by_perl ? 'our $AUTOLOAD; sub AUTOLOAD { PROBE($AUTOLOAD); return $_[1] }' : '' ) x ( rand() < .2 ) . pick( '', 'our $AUTOLOAD; sub DESTROY {} sub AUTOLOAD { PROBE($AUTOLOAD); return $_[1] }', 'our $AUTOLOAD; sub DESTROY {} sub AUTOLOAD { PROBE($AUTOLOAD); return $_[0] }' ) . "}\n";
    my $param = 'field $x :param ' . pick( '', ':reader ' ) . pick( '= ', '//= ', '||= ' ) . constant() . '; ';
    my $has_x = $param =~ /reader/;
    local $depth = 1;
    $code .= "class Pt { $param field \$y" . pick( '', ' = ' . expr(1), ' = $x' ) . '; field @fl' . pick( '', ' = (' . items() . ')', ' = ($x, $y)' ) . '; field %fh' . pick( '', ' = (a => ' . expr(1) . ')' ) . ";\n";
    my @fields = qw($x $y $y $fl[0] $fh{a});
    if ( rand() < .4 ) { local ( @VARS, $in_loop, $in_sub ) = ( @VARS, @fields ); $in_loop = 0; $in_sub = 0; $code .= 'ADJUST { ' . statement() . "}\n" }
    $code .= ( $has_x ? '' : 'method x { return $x } ' ) . 'method get { return $y } method all { return @fl } method size { return scalar(%fh) } method set ($v = undef, @) { $y = $v; push @fl, $v if @fl < 9; return $self }' . "\n";
    {
        local @ARRAYS = ( @ARRAYS, '@fl' );
        $code .= method( 'method', 'm1', @fields ) . method( 'method', 'm2', @fields ) . destroyer('method');
    }
    $code .= "}\nclass Kid :isa(Pt) { field \$z = " . expr(1) . "; method m3 { return \$z } " . pick( '', method( 'method', 'm1', '$z' ), 'method x { return $self->SUPER::x }' ) . "}\n";
    return $code;
}

# $ra, $rh, $rs and $rf always lead to an array, a hash, a scalar and a sub
sub ref_expr ($l) {
    return pick(
        '$$rs', '($$rs ' . pick( '=', '.=', '||=' ) . ' ' . expr($l) . ')', 'scalar(@$ra)', '$#$ra', '$rf->(' . pick( '', list() ) . ')', '&$rf()',
        '\\' . place(), '\\' . pick( @ARRAYS, @HASHES ), 'sub { ' . expr($l) . ' }', '$ra', '$rh', '$rs', '$rf', "\\&${main}f1", '\\"abc"', '(\\(' . items() . '))[0]',
        'eval { $rh->{c}{a} }', 'eval { ' . place() . '->[0] }', 'eval { @{' . place() . '} }', 'eval { $$rs->() }', '(ref ' . place() . ' eq ' . pick( '"ARRAY"', '"HASH"', '"CODE"', '"SCALAR"', '""' ) . ')',
    );
}

sub ref_statement () {
    my $way = int rand 12;
    return '$ra = ' . pick( @ARRAYS, @ARRAYS, '@$ra' ) =~ s/^/\\/r . ";\n" if $way < 2;
    return '$ra = [' . items() . "];\n"                                  if $way == 2;
    return '$rh = ' . pick( '\\%m1', '\\%n1', '{a => ' . expr(1) . ', b => ' . expr(1) . '}' ) . ";\n" if $way == 3;
    return '$rs = \\' . pick( place(), place(), 'my $new', '("abc" . ' . pick(@VARS) . ')' ) . ";\n" if $way == 4;
    if ( $way < 7 ) {
        local ( $in_loop, $in_sub, $in_defer ) = ( 0, 1, 0 );
        my $to = pick( '$rf', '$rf', pick(@VARS) );
        my ( $signature, $start, @names ) = parameters();
        local @VARS   = ( @VARS, @names, @ARGUMENTS );
        local @ARRAYS = ( @ARRAYS, '@_' );
        return "$to = sub $signature " . block($start) . ";\n";
    }
    return pick( '$$rs', '$ra->[1]', '$rh->{a}', '$ra->[$#$ra]' ) . ' = ' . expr() . ";\n" if $way == 7;
    return pick( 'push', 'unshift' ) . ' @$ra, ' . items() . " if \@\$ra < 20;\n" if $way == 8;
    return pick( '@$ra = (' . items() . ') if @$ra < 20', '%$rh = (a => ' . expr(1) . ')', 'delete $rh->{a}', 'eval { $rh->{c}{b}[1] = ' . expr(1) . ' }', 'eval { push @{$rh->{c}{a}}, ' . expr(1) . ' }' ) . ";\n" if $way == 9;
    return pick(@VARS) . ' = $rf->(' . pick( '', list() ) . ");\n"         if $way == 10;
    return 'PROBE($ra, $rh, $rs, $rf, $$rs, $ra->[0], $rh->{a}, ' . pick( '@$ra', '%$rh', '\\(' . items() . ')' ) . ");\n";
}

# A pattern, whose groups may take part or not. $re has one too, and may be a string.
sub pattern () {
    return pick(
        'w', '(w)', '(\w)(\d)?', '(?:(w)|(\d+))', '^(.*?)(\d*)$', '(?<a>\w)(?<b>x)?', '$re', '$re', '$re(\d)?', '(?x: ( w ) )', '[(](a)|(.)', '(a)?|b', '',
        '(\d+)', '((.)|x)+', '(?=(\w))', '(?!(\w))\d', '(?|(w)|(\d))', '\((.)', '(.)*', '(.){0,2}', '(?<a>\d)|(?<a>\w)', '(?:(\w)w?)+(\d)*', '([])(])?',
    );
}

# What a pattern is tried on: mostly something that it can match
sub subject () { return rand() < .6 ? pick( map { qq("$_") } 'w', 'b', 'w1', '77', 'aw', '(b', 'x x', 'ww3 w' ) : place() }

my @CAPTURES = qw($1 $1 $2 $& $+ $+{a} $+{b} $-[0] $+[1] ${^CAPTURE}[0]);

sub pattern_expr ($l) {
    my $way = int rand 9;
    return pick(@CAPTURES) if $way < 4;
    return '(' . subject() . ' =~ m{' . pattern() . '}' . pick( '', '', 'g' ) . ')' if $way < 6;
    return '(' . subject() . ' =~ s{' . pattern() . '}{' . pick( 'b', '$1', 'x$2', '$&$&' ) . '}' . pick( 'r', 'gr' ) . ')' if $way == 6;
    return pick( '(' . place() . ' =~ tr/a-w0-9/b-x1-9/r)', '(ref $re)', '"$re"', '(' . pick(@VARS) . ' =~ tr/a-z//)', 'pos(' . pick(@VARS) . ')', '(exists $+{a})', 'join("", %+)' ) if $way == 7;
    return '((() = ' . subject() . ' =~ m{' . pattern() . '}g)[0])';
}

my $walks = 0;    # subs that may come to their own match again, with another text

sub walk_statement () {
    my $name  = 'w' . ++$walks;
    my $text  = sub { '"' . pick(qw(a b c ab)) . '"' };
    my $it    = pick( '$1', '$1', '$2', '$+', '$l1[$n]', '$n1{$t}' );
    my $again = "$name(" . $text->() . ', 0)';
    my $other = pick( $text->() . ' =~ m{(c)|a|b}', $text->() . ' =~ m{(a|b)}', '$l1[$n] = undef', '$n1{$t} = undef', '1' );
    my $call  = pick( $again, "&{\\&$name}(" . $text->() . ', 0)', "${name}by()", "${name}by()", $other, "{ $other }", "{ $again }", "for my \$i (1, 2) { $again }", "eval { $again; 1 }" );
    my $by    = pick( $again, $again, "for (1, 2) { $again }", $other =~ m{\$[nt]\b} ? $again : $other );
    my $match = '$t =~ m{' . pick( '(a)|b|c', '(a)|(b)|c', '(a|b|c)', '(?:(a)|b)c?' ) . '}';
    return "sub ${name}by { $by" . pick( '', '; return' ) . " }\nsub $name { my (\$t, \$n) = \@_;\n$match or return;\ndefined($it) or return;\nPROBE($it);\n"
        . ( $call =~ /^for|^\{/ ? "if (\$n) { $call }\n" : "$call if \$n;\n" ) . "PROBE($it);\nreturn }\n$name(" . $text->() . ', ' . pick( 0, 1, 1 ) . ");\n$name(" . $text->() . ", 1);\n";
}

# What a test proved of a group or a part, and a call or a block that may write it, or match again
sub kept_statement () {
    return walk_statement() if rand() < .5;
    my $it    = pick( qw($1 $1 $1 $2 $+{a}), part(), part(), pick(@VARS) );
    my $again = pick( call_to( $main . "f" . pick( 1, 2, 3 ) ), call_to( $main . "f" . pick( 1, 2, 3 ) ), "{ " . subject() . " =~ m{" . pattern() . "} }", "\$rf->(" . pick(@VARS) . ")" );
    return "if ((" . subject() . ") =~ m{" . pattern() . "} and defined($it)) {\nPROBE($it);\n$again;\nPROBE($it);\n}\n";
}

sub pattern_statement () {
    return kept_statement() if rand() < .15;
    my $way  = int rand 14;
    my $seen = 'PROBE(' . join( ', ', @CAPTURES, 'scalar(@{^CAPTURE})' ) . ");\n";
    my $of   = subject() . ' =~ m{' . pattern() . '}';
    return $of . pick( '', 'g', 'i' ) . ";\n$seen" if $way == 0;
    if ( $way < 2 ) {       # a guard, and what it tells of the variable
        my $it = place();
        my $test = pick( "looks_like_number($it)", "$it =~ m{" . pattern() . '}', "$it =~ " . pick( 'm{^\d+$}a', 'm{^([0-9]+)$}', 'm{^-?\d+(?:\.\d+)?\z}a' ) );
        return "if ($test) {\nPROBE($it);\n" . statement() . "} else {\nPROBE($it);\n" . statement() . "}\n";
    }
    return "if ($of) {\n$seen" . statement() . "} else {\n$seen" . statement() . "}\n" if $way < 4;
    my ( $x, $y ) = ( pick(@VARS), pick(@VARS) );
    return "($x, $y) = $of" . pick( '', '', 'g' ) . pick( '', ' or die "x\n"' ) . ";\nPROBE($x, $y, \$1);\n" if $way == 4;
    return "if (($x, $y) = $of" . pick( '', 'g' ) . ") {\nPROBE($x, $y);\n$seen} else {\nPROBE($x, $y);\n$seen}\n" if $way == 5;
    return pick( '', pick(@VARS) . ' = ' ) . pick( @VARS, part() ) . ' =~ s{' . pattern() . '}{' . pick( 'b', '$1', 'x$2', $y ) . '}' . pick( '', 'g', 'r' ) . ";\n$seen" if $way < 8;
    return pick(@VARS) . ' =~ s{' . pattern() . '}{' . expr(1) . '}' . pick( 'e', 'ge' ) . ";\n$seen" if $way == 8;
    return pick(@VARS) . ' =~ tr/' . pick( 'a-w0-9/b-x1-9/', 'a-z//', 'a-z//d' ) . ";\n" if $way == 9;
    return pick( '@l1', '@k1', '@$ra', "($x, $y)", $x ) . ' = split ' . pick( 'm{' . pattern() . '}', 'q( )', '$re' ) . ', ' . subject() . pick( '', ', 2' ) . ";\nPROBE(\$l1[0], \$k1[1], $x, $y);\n" if $way == 10;
    return '$re = ' . pick( 'qr{' . pattern() . '}', 'qr{' . pattern() . '}i', '"(\\\\d)|w"' ) . ";\n" if $way == 11;
    if ( $way == 12 ) {
        local $in_loop = $in_loop + 1;
        return "L$in_loop: while (" . pick(@VARS) . ' =~ m{' . pattern() . '}g) ' . block('last if $turns++ > 60;') . "\n";
    }
    return pick(@VARS) . ' = ' . call_to( $main . 'f' . pick( 1, 2, 3 ) ) =~ s/\((?=[^()]*\)$)/(\$1, /r . ";\n$seen";
}

# Subs of List::Util and of a module, and other functions
sub util_expr ($l) {
    my $way = int rand 12;
    return '(' . pick(qw(sum sum0 product max min maxstr minstr)) . '(' . items() . '))' if $way < 2;
    return '(' . pick(qw(first any none notall)) . ' { ' . pick( '$_', 'ref', expr(0), expr(1) ) . ' } ' . items() . ')' if $way < 4;
    return '(' . pick(qw(reduce reductions)) . ' { ' . pick( '$a', '$b', '[$a, $b]', '$a . $b', '$a ? $b : ' . expr(0), expr(1) ) . ' } ' . items() . ')' if $way == 4;
    return '((' . pick( 'uniq', 'shuffle', 'pairkeys', 'pairvalues', 'pairs', 'head(2,', 'tail(1,', 'sample(1,' ) =~ s/^(\w+)$/$1(/r . ' ' . items() . '))[' . pick( 0, 1, -1 ) . '])' if $way == 5;
    return pick( 'scalar(uniq(' . items() . '))', 'dualvar(' . expr(0) . ', ' . expr(0) . ')', 'looks_like_number(' . place() . ')', 'refaddr(' . place() . ')', 'scalar(reductions { $b } ' . items() . ')' ) if $way == 6;
    return 'eval { Mod::Data::' . pick( 'count()', 'keep(' . expr($l) . ')', 'data()->{' . pick(qw(n list)) . '}', 'data()->{list}[' . pick( 0, 1, 2 ) . ']', 'maker(' . expr(0) . ')->()', 'first_maker()->()', 'thing()->size', 'number()', 'twice()', 'renumber(' . expr(0) . ')', 'set(' . place() . ')' ) . ' }' if $way < 9;
    return pick( '(pack("A2", ' . place() . '))', '(unpack("A1 A1", "ab"))[1]', '(localtime)[' . pick( 0, 8 ) . ']', 'scalar(gmtime(' . expr(0) . '))', '(-e ' . place() . ')', '(stat $0)[7]', '(caller(0))[' . pick( 0, 3, 5 ) . ']', '(' . expr(0) . ' xor ' . expr(0) . ')', 'sprintf("%s-%d", ' . place() . ', ' . place() . ')', '$!', '$0', '$$' );
}

sub util_statement () {
    my $way = int rand 9;
    if ( $way < 4 ) {
        my $code = 'try ' . block() . ' catch ($e) ' . do { local @VARS = ( @VARS, '$e' ); block('1;') };
        if ( rand() < .3 ) { local ( $in_loop, $in_defer ) = ( 0, 1 ); $code .= ' finally ' . block('1;') }
        return "$code\n";
    }
    return 'eval { ' . pick( 'croak(', 'confess(', 'carp(' ) . expr(1) . ') if ' . expr(1) . '; ' . pick(@VARS) . ' = ' . expr(1) . "; 1 };\nPROBE(" . join( ', ', @VARS ) . ");\n" if $way == 4;
    return 'eval { weaken(' . pick( place(), '(my $w = ' . place() . ')', '$ra->[0]', '$rh->{a}' ) . ") };\nPROBE(" . join( ', ', @VARS ) . ", \$ra->[0], \$rh->{a});\n" if $way == 5;
    if ( $way == 6 ) {
        local $depth = $depth + 1;
        my $x = pick(@VARS);
        return "if (open my \$fh, '<', \$0) {\nPROBE(\$fh);\n" . pick( "$x = <\$fh>", "while (my \$l = <\$fh>) { $x = \$l; last }", '@l1 = <$fh>', "read(\$fh, $x, 3)", "$x = eof \$fh", "$x = tell \$fh", "chomp($x = <\$fh>)", "$x = \$fh" ) . ";\nPROBE($x, \$l1[0]);\n" . statement() . "}\n";
    }
    return "goto &${main}f" . pick( 1, 2, 3 ) . ' if ' . expr(0) . ";\n" if $way == 7 && $in_sub && !$in_defer && !$in_loop && $depth == 1;
    return 'PROBE(' . join( ', ', map { 'scalar(' . util_expr(1) . ')' } 1 .. 3 ) . ");\n";
}

sub data_expr ($l) {
    return object_expr($l) if rand() < .25;
    return ref_expr($l) if rand() < .35;
    my $way = int rand 12;
    return part()                                                       if $way < 4;
    return '(' . part() . pick( ' = ', ' .= ', ' += ', ' ||= ', ' //= ' ) . expr($l) . ')' if $way < 6;
    return pick( 'shift(', 'pop(' ) . pick(@ARRAYS) . ')'                if $way == 6;
    return pick( 'exists(', 'delete(' ) . part() =~ s/^([^\[{]+)\[(?!\d).*/$1\[1]/r . ')' if $way == 7;
    return pick( 'scalar(' . pick(@ARRAYS) . ')', '$#l1', '(!%m1)', 'scalar(' . pick(@HASHES) . ')', 'scalar(keys(' . pick(@HASHES) . '))' ) if $way == 8;
    return 'join(' . expr(0) . ', ' . items() . ')'                      if $way == 9;
    return pick(qw(defined ref length uc lc int abs lcfirst ucfirst)) . '(' . place() . ')' if $way == 10;
    return pick( 'scalar(() = ' . items() . ')', '(' . items() . ')[' . pick( 0, 1, -1 ) . ']', '"@l1"', 'wantarray', 'substr(' . place() . ', 0, 2)', '(' . place() . ' x 2)' );
}

sub data_statement () {
    return object_statement() if rand() < .3;
    return ref_statement() if rand() < .5;
    my $way    = int rand 16;
    my $array  = pick(@ARRAYS);
    my $hash   = pick(@HASHES);
    my $holder = pick( $array, $hash );
    return "$array = (" . items() . ") if $array < 20;\n"                 if $way < 3;
    return "$hash = (" . pick( 'a => ' . expr(1) . ', b => ' . expr(1), items(), 'map { $_ => ' . expr(0) . " } $array" ) . ");\n" if $way < 5;
    return pick( 'push ', 'unshift ' ) . "$array, " . items() . " if $array < 20;\n" if $way < 7;
    return pick( '@l1[0, 1]', '@k1[1, 2]', '@m1{"a", "b"}', '(' . part() . ', ' . pick(@VARS) . ')', '(' . pick(@VARS) . ", $array)" ) . ' = (' . items() . ") if \@l1 < 20 && \@k1 < 20;\n" if $way == 7;
    return pick( "$holder = ()", "undef $holder", 'undef ' . part(), 'delete ' . part() =~ s/^([^\[{]+)\[(?!\d).*/$1\[1]/r, '$#l1 = ' . pick( -1, 0, 3 ) ) . ";\n" if $way == 8;
    return 'local ' . pick( '$k1[0]', '$k1[1]', '$n1{a}', '$n1{b}', '$n1{' . pick(@VARS) . '}', '$k1[' . pick( 0, 1, 2 ) . ']', '@n1{"a", ' . pick( '"b"', @VARS ) . '}', '@k1', '%n1' ) . pick( '', ' = ' . expr(0) ) . pick( '', '', ' if ' . expr(0) ) . ";\n" if $way == 9 && $depth;
    return part() . ' = ' . expr() . ";\n"                                if $way == 10;
    if ( $way < 15 ) {
        local $in_loop = $in_loop + 1;
        local $depth   = $depth + 1;
        my $label = "L$in_loop";
        my $name  = "\$e$depth";
        my $over  = pick( $array, "values $hash", "$array, " . pick(@VARS), items(), "$array, $hash" );
        my $two   = pick( $hash, $array, items() );
        local @VARS = ( @VARS, $name );
        my $hold = $over =~ /^\S+$|^values/ ? '' : 'my @hold = \\(@l1, @k1, @$ra, %m1, %n1, %$rh, @_); ';    # (perl frees an element that a list still has)
        return $hold . "$label: for my $name ($over) " . block('last if $turns++ > 60;') . "\n" if $way < 13;
        push @VARS, "\$v$depth";
        return "$label: for my ($name, \$v$depth) ($two) " . block('last if $turns++ > 60;') . "\n" if $way == 13;
        return "$label: while (my ($name, \$v$depth) = each " . pick( $hash, $array ) . ') ' . block('last if $turns++ > 60;') . "\n";
    }
    return 'PROBE(' . join( ', ', part(), part(), pick( 'scalar(@l1)', '$#k1' ), pick( @ARRAYS, @HASHES, items() ) ) . ");\n";
}

# An op on a line of its own, whose warnings are held to what is certain.
sub checked () {
    my ( $l, $r ) = map { rand() < .7 ? place() : constant() } 1, 2;
    my $first = rand() < .5 ? "$l = " . pick( 'undef', '"w"', constant() ) . ";\n" : '';
    $first = '' if $l !~ /^\$/;
    my $on = "$l $r" =~ /\$\$|->|\{\$/ ? ' print STDERR "on ", __LINE__, "\n";' : '';    # an eval may keep what perl says
    return $first . 'PROBE(); $z1 = ' . pick( $l . pick( ' + ', ' * ', ' . ', ' == ', ' eq ', ' <=> ' ) . $r, "-($l)", "join(\"\", $l)", "uc($l)", "int($l)", "sum(1, $l)", "max($l, 1)", "maxstr($l)", "$l =~ m{w}", "\$b1 = ($l =~ m{w})", "($l =~ s{w}{b}r)" ) . ";$on\n";
}

sub expr ( $left = 2 ) {
    local $nest = $nest + 1;
    return rand() < .6 ? pick(@VARS) : constant() if $left <= 0 || $nest > 5;
    my $l = $left - 1;
    return data_expr($l) if rand() < .35;
    return util_expr($l) if rand() < .12;
    return pattern_expr($l) if rand() < .1;
    my $way = int rand 26;
    return pick( @VARS, @VARS, '$c1', '$d1' ) if $way < 6;
    return constant()  if $way < 9;
    return '(' . expr($l) . pick(' + ', ' - ', ' * ', ' . ', ' < ', ' == ', ' eq ', ' <=> ', ' cmp ') . expr($l) . ')' if $way < 12;
    return '(' . expr($l) . pick( ' || ', ' && ', ' // ' ) . expr($l) . ')' if $way < 15;
    return '(' . expr($l) . ' ? ' . expr($l) . ' : ' . expr($l) . ')' if $way == 15;
    return '(' . pick(@VARS) . pick( ' = ', ' .= ', ' += ', ' ||= ', ' &&= ', ' //= ', ' -= ' ) . expr($l) . ')' if $way < 19;
    return '(!' . expr($l) . ')'      if $way == 19;
    return '(- ' . expr($l) . ')'      if $way == 20;
    return '"' . pick(@VARS) . ' x ' . pick(@VARS) . '"' if $way == 21;
    return pick( '++', '--' ) . pick(@VARS) if $way == 22;
    return '(' . pick(@VARS) . pick( '++', '--' ) . ')' if $way == 23;
    return call_to( $main . 'f' . pick( 1, 2, 3 ) ) if $way == 24;
    return 'do { ' . join( '; ', map { expr($l) } 1 .. pick( 1, 2 ) ) . ' }';
}

sub list () { return join ', ', map { rand() < .15 ? '@ARGV' : expr(1) } 1 .. pick( 1, 2, 3 ) }

sub block ( $new = '' ) {
    local $depth = $depth + 1;
    local @VARS  = @VARS;
    my $more = $new;
    if ( rand() < .3 ) {
        $more .= "my \$m$depth" . pick( '', ' = ' . expr(1) ) . ';';
        push @VARS, "\$m$depth";
    }
    return "{ $more\n" . join( '', map { statement() } 1 .. pick( 1, 2, 3 ) ) . '}';
}

sub statement () {
    return checked()        if rand() < .1;
    return util_statement() if rand() < ( $depth > ( $small ? 1 : 3 ) ? 0 : .12 );
    return data_statement() if rand() < ( $depth > ( $small ? 1 : 3 ) ? 0 : .4 );
    return pattern_statement() if rand() < ( $depth > ( $small ? 1 : 3 ) ? 0 : .2 );
    my $way = int rand( $depth > ( $small ? 1 : 3 ) ? 8 : 25 );
    my $guard = sub { 'last if $turns++ > 60;' };
    return file_statement() if $files && rand() < ( $small ? .3 : .12 );
    return glob_statement() if $globs && rand() < .2;
    return ask_statement() if $asks && rand() < .2;
    return handler_statement() if $calls_by_perl && $depth < 3 && rand() < .08;
    return 'kill ' . pick(qw(USR1 USR2)) . " => \$\$;\n" if $calls_by_perl && $signals && rand() < .2;
    return pick(@VARS) . ' = ' . expr() . ";\n" if $way < 3;
    return expr() . ";\n" if $way == 3;
    return '(' . join( ', ', pick(@VARS), pick( 'undef', @VARS ), pick(@VARS) ) . ') = (' . list() . ");\n" if $way == 4;
    return 'PROBE(' . join( ', ', @VARS, rand() < .3 ? expr(1) : () ) . ");\n" if $way < 7;
    return pick(@VARS) . ' = ' . expr(1) . pick( ' if ', ' unless ' ) . expr(1) . ";\n" if $way == 7;
    return 'if (' . expr() . ') ' . block() . ( rand() < .5 ? ' else ' . block() : '' ) . "\n" if $way < 11;
    if ( $way < 15 ) {
        local $in_loop = $in_loop + 1;
        my $label = "L$in_loop";
        my $kind  = int rand 6;
        my $body  = sub { block( $guard->() ) };
        return "$label: while (" . expr(1) . ') ' . $body->() . ( rand() < .3 ? do { local $in_loop = 0; ' continue ' . block() } : '' ) . "\n" if $kind == 0;
        return "$label: until (" . expr(1) . ') ' . $body->() . "\n" if $kind == 1;
        return "$label: for " . ( rand() < .1 ? pick( q($c1), q($d1) ) : "my \$i$in_loop" ) . " (" . pick( '@ARGV', '1 .. 2', '1, "a", undef', '[], {}', '@ARGV, @ARGV' ) . ') ' . $body->() . "\n" if $kind == 2;
        return "$label: for (" . expr(1) . '; ' . expr(1) . '; ' . expr(1) . ') ' . $body->() . "\n" if $kind == 3;
        return "$label: { " . ( $guard->() ) . "\n" . join( '', map { statement() } 1 .. 3 ) . "}\n" if $kind == 4;
        return "$label: while (\$turns++ < 60) " . $body->() . "\n";
    }
    return pick(qw(last next redo)) . pick( '', map {" L$_"} 1 .. $in_loop ) . ' if ' . expr(1) . ";\n" if $way == 15 && $in_loop;
    if ( $way < 19 ) {
        my $eval = 'eval ' . block();
        return pick( '', pick(@VARS) . ' = ', '(' . pick(@VARS) . ') = ' ) . $eval . ";\n";
    }
    return 'die "x\n"' . pick( '', ' if ' . expr(1) ) . ";\n" if $way == 19;
    return 'return ' . pick( expr(), '(' . list() . ')', '' ) . pick( '', ' if ' . expr(1) ) . ";\n" if $way == 20 && $in_sub && !$in_defer;
    return 'local ' . pick( '$g1', '$h1' ) . pick( '', ' = ' . expr(1) ) . pick( '', '', ' if ' . expr(0) ) . ";\n" if $way == 21 && $depth;
    if ( $way == 22 && $depth ) {
        local ( $in_loop, $in_defer ) = ( 0, 1 );
        return 'defer ' . block('1;') . "\n";    # (caller gives a wrong line for a lone statement)
    }
    return pick( '', pick(@VARS) . ' = ', '(' . join( ', ', pick(@VARS), 'undef', pick(@VARS) ) . ') = ' ) . call_to( $main . 'f' . pick( 1, 2, 3 ) ) . ";\n";
}

# Code that perl calls: some of the handlers and blocks. A signal comes where the program asks for one.
sub called_block ( $start, @names ) {
    local ( $in_sub, $in_loop, $in_defer, $depth ) = ( 1, 0, 0, 1 );
    local @VARS = ( @VARS, @names );
    return "{ return if \$comes++ > 20; $start\n" . join( '', map { statement() } 1 .. pick( 1, 2 ) ) . '}';
}

sub handler_statement () {
    my $way = int rand 7;
    $signals = 1 if $way < 5;
    return 'local ' x ( rand() < .3 ) . '$SIG{' . pick(qw(USR1 USR2)) . '} = ' . pick( 'sub ' . called_block( 'my ($s1) = @_;', '$s1' ), "\\&${main}f1", qq("${main}f2"), "'IGNORE'" ) . ";\n" if $way < 5;
    return '$SIG{__DIE__} = sub ' . called_block( 'my ($s1) = @_;', '$s1' ) . ";\n" if $way == 5;
    return '$SIG{__WARN__} = sub { warn $_[0]; ' . called_block( 'my ($s1) = @_;', '$s1' ) =~ s/^\{//r . ";\n";
}

sub phase_block () {
    local ( $in_sub, $in_loop, $in_defer, $depth ) = ( 0, 0, 0, 1 );
    return pick(qw(INIT INIT CHECK UNITCHECK)) . ' { ' . statement() . "}\n";
}


my $uses = 'use Scalar::Util qw(weaken dualvar looks_like_number); use Carp; use List::Util qw(sum sum0 product max min maxstr minstr first any none notall reduce reductions uniq shuffle pairs pairkeys pairvalues head tail sample);';

my $features = qq(use v5.44; use feature 'defer'; no warnings "experimental"; use experimental 'class';\nuse feature 'try'; );
my $own      = q(our $g1; our $h1; my $c1; our $d1; my $z1; my @l1; our @k1; my %m1; our %n1;) . "\n" . q(my $ra = [1, "a"]; our $rh = {a => 1}; my $rs = \$b1; my $rf = sub { $_[0] }; my $re = qr{(\w)}; my $o; our $p; my $q;);

# Names that get other things, names that are made at run time, and subs whose result is a place
sub name_of ($name) { return rand() < .5 ? "*$name" : pick( qq(*{"$name"}), qq(*{"main::$name"}), qq(*{\\*$name}) ) }

sub glob_expr () {
    my $expr = pick(
        '${"g1"}', '${"main::h1"}', '${*d1}', '@{"k1"}', '${"k1"}[0]', '${"main::n1"}{a}', '${*g1{SCALAR}}', '${$name}', '"$name"', '*g1', '\*k1',
        '*STDOUT{IO}', '*k1{ARRAY}', '*n1{HASH}', '*f1{CODE}', '*g1{PACKAGE}', '*d1{NAME}', '*g2{ARRAY}', 'scalar(@{*k1})', '${*$glob}',
        "\\&{\"${main}f1\"}", "&{\"${main}f2\"}(" . list() . ')', '&{\&{"main::f1"}}(1)', 'lv()', 'lv(1)', 'le("a")', 'main->can("f3")',
    ) =~ s/\blv\(|\ble\(/$main$&/r;
    return $expr =~ /[\$\@&*]\{"|\$name|\$glob/ ? "do { no strict 'refs'; $expr }" : $expr;
}

# (strict refs is on elsewhere, or most programs would have undef as a reference)
sub glob_statement () {
    my $code = glob_change();
    return $code if $code !~ /\{"|\$\$n\b/ || $code =~ /^do|= do|PROBE/ && $code !~ /^\*/;
    return $code =~ /^local/ ? "no strict 'refs'; ${code}use strict 'refs';\n" : "{ no strict 'refs'; $code}\n";
}

sub glob_change () {
    my $way   = int rand 16;
    my $local = $depth && rand() < .4 ? 'local ' : '';
    my $if    = $local || rand() < .7 ? '' : ' if ' . expr(1);
    my $sub   = sub { "sub " . called_block( 'my ($s1) = @_;', '$s1' ) };
    return pick(@VARS) . ' = ' . glob_expr() . ";\n" if $way < 4;
    return $local . name_of( pick(qw(g1 h1 d1)) ) . ' = \\' . pick( qw($g1 $h1 $d1 $a1 $c1 $k1[0] $n1{a}), 'my $new', constant() =~ /^(?:\(undef\)|\[\]|\+\{\})$/ ? '3' : constant() ) . "$if;\n" if $way < 6;
    return $local . name_of('k1') . ' = ' . pick( '\@l1', '[' . list() . ']', '$ra' ) . "$if;\n" if $way == 6;
    return $local . name_of('n1') . ' = ' . pick( '\%m1', '{ a => ' . expr(1) . ' }', '$rh' ) . "$if;\n" if $way == 7;
    return $local . name_of( pick(qw(f1 f3 g1)) ) . ' = ' . pick( $sub->(), '\&f2', '$rf' ) . "$if;\n" if $way == 8;
    return "$local*C1::m" . pick( 1, 2 ) . ' = ' . $sub->() . "$if;\n" if $way == 9;
    return $local . name_of( pick(qw(g1 h1)) ) . ' = ' . pick(qw(*d1 *k1 *h1 *g2 "d1")) . "$if;\n" if $way == 10;
    return 'local ' . name_of( pick(qw(g1 k1 n1 d1)) ) . ";\n" if $way == 11 && $depth;
    return "for my \$n ('g1', 'h1') { no strict 'refs'; " . pick( '*{"main::$n"} = \$c1', '$$n = ' . expr(1), 'PROBE($$n)', '*{"C1::$n"} = sub { return $n }' ) . "; }\n" if $way == 12;
    return "${main}lv(" . pick( '', 1 ) . ')' . pick( ' = ', ' .= ', ' //= ', ' += ' ) . expr(1) . ";\n" if $way == 13;
    return "${main}le(" . pick( '"a"', '"b"', pick(@VARS) ) . ') = ' . expr(1) . ";\n" if $way == 14;
    return pick( '$name = ' . pick(qw("h1" "main::d1")), '$glob = ' . pick( '\*h1', '\*d1' ) ) . ";\nPROBE(" . glob_expr() . ");\n";
}

# Files that the program reads when it runs. RA.pm and RB.pm are for require, rc.pl and rd.pl for do; RX.pm is no
# good, and there is no RY.pm.
sub file_statement () {
    my $to   = pick( '', pick(@VARS) . ' = ', '(' . pick(@VARS) . ') = ' );
    my $once = pick( qw(RA RB), qw("RA.pm" "RB.pm"), ("eval { require RX }") x ( rand() < .3 ), ("eval { require RY }") x ( rand() < .3 ) );
    my $way  = int rand 10;
    return $to . ( $once =~ /^eval/ ? $once : "require $once" ) . ";\n" if $way < 4;
    return $to . 'do ' . pick( qw('rc.pl' 'rd.pl' 'rc.pl' 'rd.pl'), q('ry.pl') ) . ";\n" if $way < 7;
    return "for my \$file ('RA.pm', 'RB.pm') { require \$file }\n" if $way == 7;
    return 'if (' . expr(1) . ") { require RB }\nPROBE(\$g1, \$d1);\n" if $way == 8;
    return "{ my \$file = \@ARGV ? 'rc.pl' : 'rd.pl'; ${to}do \$file; }\n";
}

# Subs that ask for something of their arguments, and nothing that may end them before is a must. Each op has a tag, to
# see that it ran.
my $tags = 0;
sub asks ( $n, @names ) {
    my $e   = pick( @names, @names, rand() < .3 ? '$_[0]' : () );
    my $way = int rand 28;
    my $tag = 'k' . ++$tags;
    my $op  = pick( "$e + 1", "$e * 2", "0 + $e", "1 * ($e + 1)", "$e . 'a'", "\"\$ran$e\"", "$e == 1", "$e eq 'a'", "-$e", "int($e)", "uc($e)", "length($e)", "$e < 3", "join('-', $e, 1)", "${e}->{a}", "${e}->[0]", "\$$e" =~ s/\$\$_\[0\]/\${\$_[0]}/r, "scalar(\@{$e})", "${e}->()", "($e)[0]" );
    my $say = "\$ran = \"\$ran $tag\"; \$z1 = $op;\n";
    return $say if $way < 11;
    return "if (" . pick( "defined $e", "ref $e", $e, "!$e", "!ref $e", "defined $e && !ref $e", "looks_like_number($e)", "$e =~ /^\\d+\$/a", "!defined $e || ref $e", '@ARGV' ) . ") { " . asks( $n, @names ) . '}' . ( rand() < .4 ? ' else { ' . asks( $n, @names ) . '}' : '' ) . "\n" if $way < 15;
    return "return " . pick( '', '1 ' ) . pick( 'if', 'unless' ) . ' ' . pick( "defined $e", "ref $e", $e, '@ARGV' ) . ";\n" if $way < 18;
    return "main::ask" . pick( 1 .. $n - 1 ) . '(' . join( ', ', pick( @names, 1 ), rand() < .3 ? pick(@names) : () ) . ");\n" if $way < 21 && $n > 1;
    return $e . pick( ' //= ', ' ||= ', ' = ', ' &&= ' ) . constant() . ";\n" if $way < 23;
    return "for my \$t (" . pick( '1, 2', '@ARGV', $e ) . ") { " . ( rand() < .3 ? pick( 'last', 'next' ) . pick( ' if $t', ' if @ARGV' ) . ';' : '' ) . asks( $n, @names, '$t' ) . "}\n" if $way == 23;
    return "{ my \$t = \\$e; \$\$t = 1 if \@ARGV; }\n" if $way == 24;
    return pick( '$_[0] = 1;', '$_ = 1 for @_;', 'unshift @_, 5;', 'shift;', '&main::ask1;', 'my $all = \@_; $all->[0] = 1;', '@_ = (1, 2);', "$e .= 'a';", 'local $_[0] = 1;' ) . "\n" if $way > 25 && $n > 1;
    return $say =~ s/\$z1 = (.*);/\$z1 = \@ARGV && $1;/r;
}

sub asker ($n) {
    my @names = ( '$e1', '$e2' )[ 0 .. pick( 0, 1 ) ];
    my $head  = pick(
        '(' . join( ', ', $names[0] . pick( '', '', ' = 1', ' //= 1', ' ||= 1' ), map { $_ . pick( ' = 1', ' //= 1', ' ||= 1' ) } @names[ 1 .. $#names ] ) . ', @) {',
        '($e1, $e2 = ($e1 = 1), @) {', '{ my (' . join( ', ', @names ) . ') = @_;', '{ my $e1 = $_[0]; my $e2 = $_[1];',
        '{ ' . join( ' ', map { "my $_ = shift;" } @names ),
    );
    return "sub ask$n $head\n" . join( '', map { asks( $n, @names ) } 1 .. pick( 1, 2, 3 ) ) . "return " . pick( 1, @names ) . " }\n";
}

sub ask_statement () {
    my @with = map { rand() < .6 ? constant() : place() } 1 .. pick( 1, 2 );
    my $with = join ', ', @with;
    my $in   = rand() < .4 ? pick(@VARS) : '';
    my $set  = $in ? "$in = " . pick( constant(), constant(), '$ARGV[0]', '("@INC" =~ /(\w)/)[0]' ) . ";\n" : '';
    $with = $in if $in;
    return "$set\$ran = ''; PROBE($with); eval { main::ask" . pick( 1 .. 3 ) . "($with) }; print STDERR \"ran\$ran \\n\$\@\\n\";\n";
}

# The text of each. The lines of the files follow those of the program, so that a PROBE there has a line of its own.
sub files () {
    local ( $in_sub, $in_loop, $in_defer, $depth ) = ( 1, 0, 0, 1 );
    my %text;
    for my $name (qw(RA.pm RB.pm rc.pl rd.pl)) {
        my $code = "return 1 if \$main::files++ > 12;\nmy \$turns = 0; my \$calls = 0; my \$comes = 0;\nmy (\$a1, \$b1);\n$own\n";
        $code .= 'BEGIN { our $at' . substr( $name, 1, 1 ) . ' = ' . constant() . " }\nPROBE(\$at" . substr( $name, 1, 1 ) . ");\n" if rand() < .3;
        $code .= statement() for 1 .. pick( 1, 2 );
        $code .= "PROBE(\$g1, \$h1, \$d1);\n";
        $code .= pick( '1', '1', $name =~ /^R/ ? '"yes"' : expr(1), $name =~ /^R/ ? 'package main' : '+{ a => 1, b => ' . expr(1) . ' }' ) . ";\n";
        $text{$name} = $features . "$uses\n$code";
    }
    $text{'RX.pm'} = pick( "sub {{\n", "die 'no';\n" );
    return \%text;
}

sub program () {
    ( $depth, $in_loop, $in_sub, $in_defer ) = ( 0, 0, 0, 0 );
    $small         = rand() < .8;                    # most programs are, as the others take much more time
    $calls_by_perl = rand() < .5;
    $signals       = 0;
    $files         = rand() < .7;
    $globs         = rand() < .7;
    $asks          = rand() < .7;
    my $code = $features . "BEGIN { unshift \@INC, 't/lib', '$Run::dir' } use Mod::Data; $uses\nmy \$turns = 0; my \$calls = 0; my \$comes = 0;\nmy (\$a1, \$b1);\n$own\n";
    $code .= qq(our (\$g2, \$name, \$glob); BEGIN { \$name = 'g1'; \$glob = \\*g1 }\nsub lv :lvalue { \$_[0] ? \$l1[0] : \$g1 }\nsub le :lvalue { \$n1{ \$_[0] // 'b' } }\n) if $globs;
    $code .= "our \$ran = '';\n" if $asks;
    $code .= classes() =~ s/^((?:package|class) [^{]*\{)/$1 $uses/gmr;
    $code .= handler_statement() . phase_block() if $calls_by_perl;
    $code .= '$SIG{USR1} = sub {}; $SIG{USR2} = sub {};' . "\n" if $calls_by_perl;
    $code .= "\@C2::ISA = 'C1'; \$o = C1->new; \$p = bless [1], 'C2'; \$q = Pt->new(x => 1);\n";
    $code .= statement() for 1 .. pick( 1 .. ( $small ? 2 : 4 ) );
    $code .= join '', map { asker($_) } 1 .. 3 if $asks;
    $code .= join q{}, map { ask_statement() } 1 .. 4 if $asks;
    for my $n ( 1 .. 3 ) {
        local $in_sub = 1;
        local $depth  = 1;
        my ( $signature, $start, @names ) = parameters();
        local @VARS   = ( @VARS, @names, rand() < .5 ? @ARGUMENTS : () );
        local @ARRAYS = rand() < .5 ? ( @ARRAYS, '@_' ) : @ARRAYS;
        $code .= "sub f$n $signature { ${start}my \$own = " . constant() . ";\n" . ( rand() < .2 ? "state \$st = " . expr(0) . ";\nPROBE(\$st); \$st = " . expr(0) . ";\n" : '' );
        local @VARS = ( @VARS, '$own' );
        $code .= statement() for 1 .. pick( 1 .. ( $small ? 1 : 3 ) );
        $code .= "}\n";
    }
    $code .= statement() for 1 .. pick( 1 .. 4 );
    return $code . "PROBE(\$c1, \$d1);\n" . q{PROBE(} . join( ', ', @VARS ) . ");\n";
}

# The types at each line. A file that two `do` read has two answers.
sub all_types () {
    my %types;
    while ( $Run::TYPED =~ m{^PROBE\((.*)\) at FILE line (\d+)\.$}mg ) {
        my ( $types, $line ) = ( $1, $2 );
        if ( !defined $types{$line} ) { $types{$line} = $types; next }
        my @both = map { [ split /, / ] } $types{$line}, $types;
        $types{$line} = join ', ', map { my $n = $_; join ' | ', map { $_->[$n] // 'None' } @both } 0 .. max( map { $#$_ } @both );
    }
    return \%types;
}

my ( $certain, $of_arguments ) = ( 0, 0 );

# What the check calls certain at the line of a checked op, and perl does not say when it runs that line.
sub unsaid ($code) {
    my @lines = split /\n/, $code;
    my $err   = $Run::TYPED;
    my @unsaid;
    while ( $err =~ /^certain: (.*) at FILE line (\d+)\.$/mg ) {
        my ( $what, $line ) = ( $1, $2 );
        next if $lines[ $line - 1 ] !~ /^PROBE\(\);/;
        next if $what =~ /^Reference/;    # perl has no warning for that
        $certain++;
        if ( $what =~ /^C|^Too|^Req|^Unr|^Odd/ ) {
            for my $said (@Run::SAID) {
                my @turns = split /^real $line: *$/m, $said;
                shift @turns;
                pop @turns if @turns && $turns[-1] !~ m{\S};      # perl itself was stopped there
                @turns = grep { /^on $line$/m } @turns if $lines[ $line - 1 ] =~ /"on "/;
                push @unsaid, "line $line: certain, but perl does not say: $what" if grep { index( $_, "$what at FILE line $line" ) < 0 && index( $_, "$what (perhaps" ) < 0 && !/ during global destruction\.$/m } @turns;    # (perl has one place for all messages then)
            }
            next;
        }
        my ( $how, $op ) = $what =~ /^(Use of uninitialized value|Argument).*? (?:isn't numeric )?in (.*)/;
        for my $said (@Run::SAID) {
            my @turns = split /^real $line: *$/m, $said;
            shift @turns;
            splice @turns, 1 if $what =~ /^Argument isn't/;    # a constant then has its number
            @turns = grep { /^on $line$/m } @turns if $lines[ $line - 1 ] =~ /"on "/;    # (a handler may die for the warning before it)
            push @unsaid, "line $line: certain, but perl does not say: $what" if grep { !/^$how\b.* in \Q$op\E at FILE line $line\b/m } @turns;
        }
    }
    while ( $err =~ /^certain: argument (\d+) of \w+: (.*) at FILE line (\d+), called at FILE line (\d+)\.$/mg ) {
        my ( $n, $what, $line, $call ) = ( $1, $2, $3, $4 );
        next if $lines[ $call - 1 ] !~ /^\$ran = ''; PROBE/;
        $of_arguments++;
        my ($tag) = $lines[ $line - 1 ] =~ /\$ran (k\d+)"/;
        next if $what =~ /^Reference.* pattern match/;    # that is the test of an if, before the tag
        my ( $how, $op ) = $what =~ /^(Use of uninitialized value|Argument).*? (?:isn't numeric )?in (.*)/;
        for my $said (@Run::SAID) {
            my @turns = split /^(?=real $call: )/m, $said;
            shift @turns if @turns && $turns[0] !~ /^real $call: /;
            pop @turns if @turns && $turns[-1] !~ /\n.*\n/;                    # perl itself was stopped there
            splice @turns, 1 if $what =~ /^Argument/;
            for (@turns) {
                next if !$how && $what !~ /^Reference/ && $code =~ /__DIE__/ && /^ran.* $tag $/m;    # it died there, and a handler may have died of something else
                my $kind = ( split /, /, /^real \d+: (.*)/ ? $1 : '' )[ $n - 1 ] // 'Undef';
                next if $what =~ /^Reference/ ? $kind =~ /Ref/ && ( !/^ran/m || /^ran.* $tag /m ) : $how ? /^$how\b.* in \Q$op\E at FILE line $line\b/m : ( !/^ran/m || /^\Q$what\E(?: while "strict refs" in use)? at FILE line $line\b/m || ( $what =~ /^(Can't use )a (string )(.*)/ && /^$1$2\(.*\) \Q$3\E .*at FILE line $line\b/m ) );
                push @unsaid, "line $call: certain for argument $n, but perl does not say: $what (line $line)";
            }
        }
    }
    return @unsaid;
}

# (A call goes only 8 deep: perl 5.44.0 uses freed memory when a defer block that runs for a die needs a larger stack.)
my ( $read, $wrong, %why ) = ( 0, 0 );
my @STAGES = ( qr/AUTOLOAD/, qr/\$SIG\{|DESTROY|^(?:INIT|CHECK|UNITCHECK) \{/m, qr/\brequire \$?["\w]|\bdo (?:'|\$file)/, qr/\*\{?["\\\\]|^\W*(?:local )?\*|\*[a-z]\w*\b|\bl[ve]\(.*\) \S*= |\$\{"/m, qr/\bmain::ask\d\(/ );    # what each stage of version 3 reads
my @used   = (0) x @STAGES;
for my $seed ( $first .. $first + $programs - 1 ) {
    note "seed $seed" if $ENV{RHEI_SHOW};
    srand( $seed * 2654435761 % 2**32 );    # (the first numbers of seeds in a row are alike)
    my $code = program();
    my $whole = $code;    # with the files under it
    if ($files) {
        my $text = files();
        for my $name ( sort keys %$text ) {
            open my $fh, '>', "$Run::dir/$name" or die "$name: $!";
            print $fh '# line ' . ( 1 + $whole =~ tr/\n// ) . qq( "$Run::dir/program.pl"\n$text->{$name});
            close $fh or die "$name: $!";
            $whole .= $text->{$name};
        }
    }
    my $types = types_in($code);
    print $whole if $ENV{RHEI_SHOW};
    if ( !ref $types ) {
        if ( $types =~ /not checked: (.*?) at/ ) { $why{$1}{count}++; $why{$1}{seed} = $seed }
        elsif ( $types =~ /had compilation errors|^Can't "\w+" out of/m ) { $why{'no valid program'}{count}++; $why{'no valid program'}{seed} = $seed }    # (perl takes the `any` of sort((any { … for a sub)
        else { $wrong++; fail("seed $seed: no answer: $types") }
        next;
    }
    $read++;
    $whole =~ $STAGES[$_] and $used[$_]++ for 0 .. $#STAGES;
    my @missing = ( missing( $whole, all_types(), $code ), unsaid($whole) );
    next if !@missing;
    $wrong++;
    fail("seed $seed: $missing[0]");
    diag $whole if $wrong == 1;
    last if $wrong > 5;
}
is $wrong, 0, "no type is too narrow in $read programs";
diag "$read of $programs programs were read, and $certain certain lines, $of_arguments of arguments";
diag "$used[$_] of them use stage " . ( $_ + 1 ) for 0 .. $#STAGES;
diag "$why{$_}{count} $_, as with seed $why{$_}{seed}" for sort { $why{$b}{count} <=> $why{$a}{count} } keys %why;

done_testing;
