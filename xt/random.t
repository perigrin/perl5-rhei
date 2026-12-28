# ABOUTME: Writes random programs from what Devel::Rhei has rules for, and holds its answers to what perl does.
# ABOUTME: RHEI_PROGRAMS is how many, and RHEI_SEED the seed of the first, to run one again.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

my $programs = $ENV{RHEI_PROGRAMS} // 300;
my $first    = $ENV{RHEI_SEED}     // 1;

our @VARS = qw($a1 $b1 $g1 $h1);
our ( $depth, $in_loop, $in_sub, $in_defer );

sub pick (@from) { return $from[ rand @from ] }

sub constant () { return pick( qw(1 0 2.5 (undef) [] {} "w" "" "7" "0" !!1 !!0 9**9**9), '-3', '"3.0"' ) }

sub expr ( $left = 2 ) {
    return rand() < .6 ? pick(@VARS) : constant() if $left <= 0;
    my $l = $left - 1;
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
    return 'f' . pick( 1, 2, 3 ) . '()' if $way == 24;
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
        return 'defer ' . block() . "\n";
    }
    return pick( '', pick(@VARS) . ' = ', '(' . join( ', ', pick(@VARS), 'undef', pick(@VARS) ) . ') = ' ) . 'f' . pick( 1, 2, 3 ) . "();\n";
}

sub program () {
    ( $depth, $in_loop, $in_sub, $in_defer ) = ( 0, 0, 0, 0 );
    my $code = "use v5.44; use feature 'defer'; no warnings;\nmy \$turns = 0; my \$calls = 0;\nmy (\$a1, \$b1);\nour (\$g1, \$h1);\n";
    $code =~ s/our \(\$g1, \$h1\);/our \$g1; our \$h1; my \$c1; our \$d1;/;
    $code .= statement() for 1 .. 4;
    for my $n ( 1 .. 3 ) {
        local $in_sub = 1;
        local $depth  = 1;
        $code .= "sub f$n { return if \$calls++ > 8; my \$own = " . constant() . ";\n";
        local @VARS = ( @VARS, '$own' );
        $code .= statement() for 1 .. 3;
        $code .= "}\n";
    }
    $code .= statement() for 1 .. 4;
    return $code . "PROBE(\$c1, \$d1);\n" . q{PROBE(} . join( ', ', @VARS ) . ");\n";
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
    my @missing = missing( $code, $types );
    next if !@missing;
    $wrong++;
    fail("seed $seed: $missing[0]");
    diag $code if $wrong == 1;
    last if $wrong > 5;
}
is $wrong, 0, "no type is too narrow in $read programs";
diag "$read of $programs programs were read";
diag "$why{$_}{count} $_, as with seed $why{$_}{seed}" for sort { $why{$b}{count} <=> $why{$a}{count} } keys %why;

done_testing;
