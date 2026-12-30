# ABOUTME: Code that perl calls by itself: phase blocks, handlers in %SIG, DESTROY, and AUTOLOAD in its place.
# ABOUTME: What such code writes may be there after any operator.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

# ---- blocks that run before the main program

is_types 'our $x; INIT { $x = [] } PROBE($x);', { 2 => 'ArrayRef' }, 'an INIT block runs before the main program';
is_types 'our $x; INIT { $x = 1 } INIT { $x = [] } PROBE($x);', { 2 => 'ArrayRef' }, 'the first INIT block first';
is_types 'our $x; CHECK { $x = 1 } CHECK { $x = [] } PROBE($x);', { 2 => 'Int' }, 'the last CHECK block first';
is_types 'our $x; UNITCHECK { $x = 1 } UNITCHECK { $x = [] } PROBE($x);', { 2 => 'Int' }, 'so with UNITCHECK blocks';
is_types "our \$x = 1; INIT { PROBE(\$x); \$x = {} }\nPROBE(\$x); CHECK { \$x = [] }", { 2 => 'ArrayRef', 3 => 'Int' }, 'CHECK before INIT, and that before the main program';
is_types 'my $x; sub f { $x = "s" } INIT { f() } PROBE($x);', { 2 => 'Str | Undef' }, 'a block that calls the program';
is_types 'our $x; BEGIN { $x = 1 } INIT { $x .= "a" if @ARGV } PROBE($x);', { 2 => 'Str' }, 'BEGIN before that';
is_types 'use lib "t/lib"; use Mod::Late; PROBE($Mod::Late::x, $Mod::Late::y);', { 2 => 'ArrayRef, HashRef' }, 'the blocks of a module';
finds "our \$x;\nINIT { print \$x . 'a' }", q{certain: Use of uninitialized value $x in concatenation (.) or string at FILE line 3.}, 'a finding in a block';

# ---- handlers in %SIG

is_types <<~'P', { 3 => 'ArrayRef | Int', 5 => 'Int | Undef' }, 'a signal may come at any time';
    my $x = 1; $SIG{USR1} = sub { $x = [] }; kill USR1 => $$ if @ARGV; $x = 2;
    PROBE($x);
    my $y = 1; my $z; $SIG{USR2} = sub { $y = undef; $z = $x };
    kill USR2 => $$ if @ARGV; PROBE($y); 
    P
is_types <<~'P', { 3 => 'Int | Undef' }, 'and undo what a test proved';
    our $x = 1; $SIG{USR1} = sub { undef $x };
    if (defined $x) { kill USR1 => $$ if @ARGV; PROBE($x) }
    P
is_types <<~'P', { 3 => 'ArrayRef | HashRef | Int' }, 'handlers by their names';
    our $x = 1; sub a1 { $x = [] } sub a2 { $x = {} } $SIG{USR1} = 'a1'; $SIG{USR2} = 'main::a2'; $SIG{HUP} = 'IGNORE'; $SIG{INT} = 'DEFAULT';
    PROBE($x);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'a handler that is local';
    our $x = 1; sub f { local $SIG{USR1} = sub { $x = [] }; kill USR1 => $$ if @ARGV; } f();
    PROBE($x);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'one that a sub or a slice sets';
    our $x = 1; sub f ($h) { @SIG{qw(USR1 USR2)} = ($h) x 2 } f( sub { $x = [] } ); kill USR1 => $$ if @ARGV;
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int | Undef', 4 => 'Str' }, 'a handler that dies ends an eval at any place';
    my $y; my $r = eval { local $SIG{ALRM} = sub { die "late\n" }; kill ALRM => $$ if @ARGV; $y = 1; 1 };
    PROBE($r);
    $SIG{USR1} = sub ($name) { PROBE($name) }; kill USR1 => $$;
    P
is_types <<~'P', { 2 => 'Str', 4 => 'ArrayRef | Int' }, 'a handler for warnings';
    my $x = 1; $SIG{__WARN__} = sub { $x = []; PROBE("$_[0]") };
    { use warnings; my $s = $ARGV[0] . "a"; }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'a handler for errors';
    my $x = 1; local $SIG{__DIE__} = sub { $x = [] }; eval { die "a\n" if @ARGV };
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Str | Undef' }, 'a handler that turns a warning into an error';
    use warnings; my ($x, $r); $SIG{__WARN__} = sub { die @_ }; $r = eval { $x = undef; $x = $x . "a"; [] };
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int' }, 'what no handler writes keeps its type';
    my $x = 1; my $n = 0; $SIG{USR1} = sub { $n++ };
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int | Undef', 4 => 'ArrayRef | Int' }, 'a handler that writes what a handler reads';
    our ($p, $q) = (undef, 1); $SIG{USR1} = sub { $q = $p }; $SIG{USR2} = sub { $p = 1 }; if (@ARGV) { kill USR2 => $$; kill USR1 => $$ }
    PROBE($p);
    our ($s, $t) = (1, 1); $SIG{HUP} = sub { $t = $s if ref $s }; $SIG{QUIT} = sub { $s = [] }; if (@ARGV) { kill QUIT => $$; kill HUP => $$ } PROBE($t);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int | Undef, Int' }, 'elements and arrays';
    my %h = (a => 1); my @q; $SIG{USR1} = sub { $h{a} = []; push @q, 1 }; kill USR1 => $$ if @ARGV;
    PROBE($h{a}, scalar(@q));
    P
is_types <<~'P', { 2 => 'Str | Undef' }, 'the same match in a handler writes over its groups';
    sub m1 { return $_[0] =~ /(a)|(b)/ } $SIG{USR1} = sub { m1('b') }; if (m1('a') && 'a' =~ /(a)|(b)/ && defined $1) { kill USR1 => $$ if @ARGV; PROBE($2) }
    P
gives_up '$SIG{USR1} = $ARGV[0];', 'a handler in %SIG whose name is not known at FILE line 2', 'a handler that is not known';
gives_up 'for (1, 2) { $SIG{USR1} = sub { no warnings; last }; }', 'last leaves the sub at FILE line 2', 'a handler that leaves a loop';
is_types 'my $x = $SIG{INT}; PROBE($x); $SIG{INT} = "IGNORE";', { 2 => 'Str | Undef' }, 'what %SIG has';
finds "our \$x = 1;\n\$SIG{USR1} = sub { \$x = undef };\nprint \$x + 1;", q{possible: Use of uninitialized value $x in addition (+) at FILE line 4.}, 'what a handler writes may not fit';

# ---- DESTROY

is_types <<~'P', { 2 => 'Blessed[Ref[Hash]], Int | Undef', 5 => 'ArrayRef | Int' }, 'a DESTROY that writes';
    our $x = 1; package Dog { sub new { return bless { n => 1 }, shift } sub DESTROY { my $self = shift; main::PROBE( $self, $self->{n} ); $x = [] } }
    { my $d = Dog->new; }
    1;
    PROBE($x);
    P
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'one of a class above';
    our $x = 1; package Dog { sub new { return bless {}, shift } sub DESTROY { $x = [] } }
    package Pup { our @ISA; BEGIN { @ISA = 'Dog' } } { my $d = Pup->new; }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'ArrayRef | Int' }, 'one of a class with fields';
    our $x = 1; use experimental 'class'; class Dog { field $n = 1; method DESTROY { $x = [] if $n } } { my $d = Dog->new; }
    PROBE($x);
    P
is_types <<~'P', { 2 => 'Int | Undef' }, 'an object that is not whole yet';
    use experimental 'class'; class Dog { field $f = main::f(); field $n = 1; method DESTROY { main::PROBE($n) } }
    sub f { die if @ARGV; 1 } eval { Dog->new };
    P
is_types <<~'P', { 3 => 'Str', 5 => 'ArrayRef | Int' }, 'AUTOLOAD in its place';
    our $x = 1; package Dog { our $AUTOLOAD; sub new { return bless {}, shift } sub AUTOLOAD {
        main::PROBE($AUTOLOAD); $x = [] } }
    { my $d = Dog->new; }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int' }, 'a DESTROY of a class that has no object';
    our $x = 1; package Dog { sub DESTROY { $x = [] } }
    PROBE($x);
    P
is_types <<~'P', { 3 => 'Int' }, 'one that dies ends no eval';
    package Dog { sub DESTROY { die } } no warnings; my $r = eval { my $d = bless [], 'Dog'; 1 };
    PROBE($r // 1);
    P
finds <<~'P', '', 'what it writes into its object is no finding elsewhere';
    package Dog { sub new { return bless { fh => 1 }, shift } sub fh { return $_[0]{fh} + 1 } sub DESTROY { my $self = shift; $self->{fh} = undef } }
    my $d = Dog->new; print $d->fh;
    P
finds <<~'P', '', 'when the program ends, another object may be gone first';
    package Log { sub new { return bless [], shift } sub put { } } our $log = Log->new;
    package Dog { sub DESTROY { $log->put('x') if $log } } my $d = bless [], 'Dog';
    P
is_types <<~'P', { 4 => 'Str | Undef', 7 => 'Int | Undef', 9 => 'ArrayRef | Int | Undef' }, 'a handler that writes what was there once';
    our $x = 1; $SIG{USR1} = sub { $x = undef; return };
    local $x = "l"; kill USR1 => $$;
    PROBE($x);
    my ( $p, $q ); my $ref = @ARGV ? \$p : \$q; $SIG{USR2} = sub { $$ref = undef; return };
    $p = $q = 5; kill USR2 => $$;
    PROBE($p);
    our @l = (1); $SIG{HUP} = sub { $l[0] = [] if !@ARGV }; kill HUP => $$;
    PROBE($l[0]);
    P
is_types <<~'P', { 4 => 'Int | Undef' }, 'a DESTROY that takes out of a list';
    my $h = [ 1, 2 ]; sub It::DESTROY { pop @{ $_[0]{l} }; return }
    { my $i = bless { l => $h }, 'It'; }
    PROBE($h->[1]);
    P
is_types 'our $x = 1; sub w { $x = undef; return } ' . 'w(); ' x 45 . "\n" . <<~'P', { 4 => 'Int | Undef' }, 'a sub that is called often, by a handler too';
    $SIG{USR1} = sub { w(); return }; $x = 2; kill USR1 => $$;
    PROBE($x);
    P
is_types <<~'P', { 4 => 'Blessed[Ref[Hash]] | HashRef | Undef', 5 => 'Int | Undef' }, 'an object that DESTROY keeps';
    my $x; sub H::hi { return 1 } { my $h = bless { a => 1 }, "H"; }
    sub H::DESTROY { $x = $_[0]; return }
    PROBE($x);
    if ($x) { $x->hi; PROBE( $x->{a} ) }
    P
is_types <<~'P', { 4 => 'Inf | Int | Undef' }, 'a reference to an argument that the program keeps';
    our $g; sub G::DESTROY { my $r = $g; $$r = undef; return }
    sub h { my $o = bless [], "G"; return }
    sub f { $g = \$_[0]; h(); PROBE($_[0]); return } my $n = 5; f( $n + 1 );
    P
finds <<~'P', '', 'a write into an object that lives on';
    my $l = bless { x => 1 }, 'L'; sub L::hi { return $_[0]{x} } sub N::DESTROY { $_[0]{l}{x} = 1; return }
    my $r = bless { l => $l }, 'N'; $l->hi; undef $r; $l->hi;
    our %reg; sub T::new { my $s = bless { id => 1 }, shift; $reg{ $s->{id} } = $s; return $s } sub T::name { return 't' } sub T::DESTROY { my $s = shift; delete $reg{ $s->{id} }; return }
    my $t = T->new; print $t->name;
    P
finds <<~'P', '', 'a DESTROY that takes a part of its own object away';
    package M { sub new { return bless { p => bless( [], 'P' ) }, shift } sub P::hi { return 1 } sub hi { return $_[0]{p}->hi } sub DESTROY { my $s = shift; $s->{p} = undef; return } }
    my $m = M->new; print $m->hi;
    P

gives_up <<~'P', 'a layer for files that is written in Perl.*', 'perl calls the methods of a layer';
    our @seen; package Up { sub PUSHED { return bless [] } sub WRITE { push @main::seen, 'a'; return length $_[1] } }
    open my $out, '>:via(Up)', '/dev/null' or die; print $out 'x'; close $out;
    PROBE(@seen);
    P

done_testing;
