# ABOUTME: Writes random programs from what Devel::Rhei has rules for, and holds its answers to what perl does.
# ABOUTME: RHEI_PROGRAMS is how many, and RHEI_SEED the seed of the first, to run one again.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

my $programs = $ENV{RHEI_PROGRAMS} // 300;
my $first    = $ENV{RHEI_SEED}     // 1;

our @VARS = qw($a1 $b1 $g1 $h1);
our @ARRAYS = qw(@l1 @k1);    # a `my` and an `our`, as the hashes are
my @HASHES = qw(%m1 %n1);
our ( $depth, $in_loop, $in_sub, $in_defer );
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
        'sort(' . pick( '', '{ $a <=> $b } ', '{ $b cmp $a } ', 'f1 ', '{ ' . expr(0) . ' } ' ) . pick( @ARRAYS, 'keys ' . pick(@HASHES), list() ) . ')',
        '@l1[0, 1]', '@k1[1, -1]', '@m1{"a", "c"}', '@n1{' . pick(@VARS) . ', "b"}', '%m1{"a", "b"}', '%l1[0, 1]',
        '@$ra', '@{$ra}[0, 1]', 'keys %$rh', 'values %$rh', '%$rh', '$rf->(' . expr(0) . ')',
        'splice(' . pick(@ARRAYS) . pick( '', ', 1', ', 0, 1', ', 1, 1, ' . expr(0) ) . ')',
        'delete @m1{"a", "b"}', '(' . list() . ')[' . pick( '0', '1', '0, 1', '-1' ) . ']',
    );
}

# $ra, $rh, $rs and $rf always lead to an array, a hash, a scalar and a sub
sub ref_expr ($l) {
    return pick(
        '$$rs', '($$rs ' . pick( '=', '.=', '||=' ) . ' ' . expr($l) . ')', 'scalar(@$ra)', '$#$ra', '$rf->(' . pick( '', list() ) . ')', '&$rf()',
        '\\' . place(), '\\' . pick( @ARRAYS, @HASHES ), 'sub { ' . expr($l) . ' }', '$ra', '$rh', '$rs', '$rf', '\\&f1', '\\"abc"', '(\\(' . items() . '))[0]',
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

sub data_expr ($l) {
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
    return 'local ' . pick( '$k1[0]', '$k1[1]', '$n1{a}', '$n1{b}', '@k1', '%n1' ) . pick( '', ' = ' . expr(0) ) . ";\n" if $way == 9 && $depth;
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
    return $first . 'PROBE(); $z1 = ' . pick( $l . pick( ' + ', ' * ', ' . ', ' == ', ' eq ', ' <=> ' ) . $r, "-($l)", "join(\"\", $l)", "uc($l)", "int($l)" ) . ";\n";
}

sub expr ( $left = 2 ) {
    local $nest = $nest + 1;
    return rand() < .6 ? pick(@VARS) : constant() if $left <= 0 || $nest > 5;
    my $l = $left - 1;
    return data_expr($l) if rand() < .35;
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
    return call_to( 'f' . pick( 1, 2, 3 ) ) if $way == 24;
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
    return data_statement() if rand() < ( $depth > 3 ? 0 : .4 );
    my $way = int rand( $depth > 3 ? 8 : 25 );
    my $guard = sub { 'last if $turns++ > 60;' };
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
    return 'local ' . pick( '$g1', '$h1' ) . pick( '', ' = ' . expr(1) ) . ";\n" if $way == 21 && $depth;
    if ( $way == 22 && $depth ) {
        local ( $in_loop, $in_defer ) = ( 0, 1 );
        return 'defer ' . block('1;') . "\n";    # (caller gives a wrong line for a lone statement)
    }
    return pick( '', pick(@VARS) . ' = ', '(' . join( ', ', pick(@VARS), 'undef', pick(@VARS) ) . ') = ' ) . call_to( 'f' . pick( 1, 2, 3 ) ) . ";\n";
}

sub program () {
    ( $depth, $in_loop, $in_sub, $in_defer ) = ( 0, 0, 0, 0 );
    my $code = "use v5.44; use feature 'defer'; no warnings \"experimental\";\nmy \$turns = 0; my \$calls = 0;\nmy (\$a1, \$b1);\nour (\$g1, \$h1);\n";
    $code =~ s{our \(\$g1, \$h1\);}{our \$g1; our \$h1; my \$c1; our \$d1; my \$z1; my \@l1; our \@k1; my %m1; our %n1;\nmy \$ra = [1, "a"]; our \$rh = {a => 1}; my \$rs = \\\$b1; my \$rf = sub { \$_[0] };};
    $code .= statement() for 1 .. 4;
    for my $n ( 1 .. 3 ) {
        local $in_sub = 1;
        local $depth  = 1;
        my ( $signature, $start, @names ) = parameters();
        local @VARS   = ( @VARS, @names, rand() < .5 ? @ARGUMENTS : () );
        local @ARRAYS = rand() < .5 ? ( @ARRAYS, '@_' ) : @ARRAYS;
        $code .= "sub f$n $signature { ${start}my \$own = " . constant() . ";\n" . ( rand() < .2 ? "state \$st = " . expr(0) . ";\nPROBE(\$st); \$st = " . expr(0) . ";\n" : '' );
        local @VARS = ( @VARS, '$own' );
        $code .= statement() for 1 .. 3;
        $code .= "}\n";
    }
    $code .= statement() for 1 .. 4;
    return $code . "PROBE(\$c1, \$d1);\n" . q{PROBE(} . join( ', ', @VARS ) . ");\n";
}

my $certain = 0;

# What the check calls certain at the line of a checked op, and perl does not say when it runs that line.
sub unsaid ($code) {
    my @lines = split /\n/, $code;
    my ( undef, $err ) = run_perl( $code, '-c', '-MDevel::Rhei=PROBE' );
    my @unsaid;
    while ( $err =~ /^certain: (.*) at FILE line (\d+)\.$/mg ) {
        my ( $what, $line ) = ( $1, $2 );
        next if $lines[ $line - 1 ] !~ /^PROBE\(\);/;
        next if $what =~ /^Reference/;    # perl has no warning for that
        $certain++;
        my ( $how, $op ) = $what =~ /^(Use of uninitialized value|Argument).*? (?:isn't numeric )?in (.*)/;
        for my $said (@Run::SAID) {
            my @turns = split /^real $line: *$/m, $said;
            shift @turns;
            splice @turns, 1 if $what =~ /^Argument isn't/;    # a constant then has its number
            push @unsaid, "line $line: certain, but perl does not say: $what" if grep { !/^$how\b.* in \Q$op\E at FILE line $line\b/m } @turns;
        }
    }
    return @unsaid;
}

# (A call goes only 8 deep: perl 5.44.0 uses freed memory when a defer block that runs for a die needs a larger stack.)
my ( $read, $wrong, %why ) = ( 0, 0 );
for my $seed ( $first .. $first + $programs - 1 ) {
    note "seed $seed" if $ENV{RHEI_SHOW};
    srand $seed;
    my $code = program();
    $code =~ s/^PROBE\(/PROBE(/mg;
    my $types = types_in($code);
    print $code if $ENV{RHEI_SHOW};
    if ( !ref $types ) {
        if ( $types =~ /not checked: (.*?) at/ ) { $why{$1}{count}++; $why{$1}{seed} = $seed }
        else { $wrong++; fail("seed $seed: no answer: $types") }
        next;
    }
    $read++;
    my @missing = ( missing( $code, $types ), unsaid($code) );
    next if !@missing;
    $wrong++;
    fail("seed $seed: $missing[0]");
    diag $code if $wrong == 1;
    last if $wrong > 5;
}
is $wrong, 0, "no type is too narrow in $read programs";
diag "$read of $programs programs were read, and $certain certain lines";
diag "$why{$_}{count} $_, as with seed $why{$_}{seed}" for sort { $why{$b}{count} <=> $why{$a}{count} } keys %why;

done_testing;
