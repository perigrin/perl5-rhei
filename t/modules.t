# ABOUTME: Tests of BEGIN blocks, of modules, and of the rules for subs that are written in C.
# ABOUTME: perl has run all that comes before the program, so the values are those in its memory.
use v5.44;
use Test2::V0;
use FindBin '$Bin';
use lib "$Bin/lib";
use Run;

is_types <<~'P', { 4 => 'Int, ArrayRef, Int', 5 => 'HashRef, Str', 7 => 'Int | Undef' }, 'what a BEGIN block left';
    our ( $p, @q ); my ( $x, $y, %h );
    BEGIN { $x = 5; $y = []; %h = ( a => 1 ); $p = {}; @q = 'text' }
    PROBE($x, $y, $h{a});
    PROBE($p, $q[0]);
    for ( 1, 2 ) { my $z; BEGIN { $z = 5 }
        PROBE($z); $z = 7 }
    P
is_types <<~'P', { 4 => 'ArrayRef', 6 => 'Int' }, 'a BEGIN block links two variables';
    my $x = 1; my $r;
    BEGIN { $r = \$x }
    $$r = []; PROBE($x);
    BEGIN { *f = sub { return 1 } }
    PROBE(f());
    P
is_types <<~'P', { 3 => 'Int, ArrayRef | Str', 4 => 'Int, ArrayRef', 5 => 'ArrayRef' }, 'the data of a module';
    use Mod::Data;
    PROBE(Mod::Data::count(), @Mod::Data::list);
    PROBE($Mod::Data::table{a}, $Mod::Data::table{b}{c});
    PROBE($Mod::Data::table{code}->(1));
    P
is_types <<~'P', { 3 => 'Undef', 4 => 'HashRef', 6 => 'Int, Int', 8 => 'Str', 11 => 'ArrayRef', 13 => 'HashRef' }, 'the lexicals of a module';
    use Mod::Data;
    PROBE(scalar Mod::Data::keep({}));
    PROBE(scalar Mod::Data::keep(1));
    my $d = Mod::Data::data();
    PROBE($d->{n}, $d->{list}[1]);
    $d->{n} = 'x';
    PROBE(Mod::Data::data()->{n});
    PROBE(Mod::Data::number()) if 0;
    Mod::Data::renumber(1);
    PROBE(Mod::Data::number());
    my $v = 1; Mod::Data::set($v);
    PROBE($v);
    P
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef | Int', 5 => 'Int', 6 => 'ArrayRef | Str', 7 => 'ArrayRef | Str' }, 'closures and an object of a module';
    use Mod::Data;
    PROBE(Mod::Data::first_maker()->());
    PROBE(Mod::Data::maker(scalar @ARGV)->());
    PROBE(Mod::Data::thing()->size);
    PROBE(scalar Mod::Data::twice());
    PROBE(scalar Mod::Data::twice());
    P
gives_up "use Mod::Data;\nmy \$x = Mod::Data::odd(1); PROBE(\$x);", 'no rule for rv2gv at \S+Data.pm line \d+', 'a sub of a module that cannot be read, when it is called';
is_types "use Mod::Data;\nmy \$x = 1; PROBE(\$x);", { 3 => 'Int' }, 'and when it is not';
is_types <<~'P', { 3 => 'Str, ArrayRef, Str', 4 => 'Int, Str, Int', 6 => 'Int' }, 'what a module gives to the package';
    use Mod::Export qw(name $shared made ARRAY LIST);
    PROBE(name(), made(), $shared);
    PROBE(ARRAY->[0], ARRAY->[1], LIST);
    $shared = 1;
    PROBE($Mod::Export::shared);
    P
is_types <<~'P', { 4 => 'Blessed[Ref[Hash]]', 5 => 'Int' }, 'a class whose parent is in another file';
    package Kid { use parent -norequire, 'Mod::Data::Thing'; use Mod::Data; sub new { return bless { size => 1 }, shift } }
    my $k = Kid->new;
    PROBE($k);
    PROBE($k->size);
    P
gives_up 'sub f { my $x; BEGIN { $x = 5 } return $x } my $y = f();', '\$x, a variable of a sub that a BEGIN block wrote at FILE line 2', 'a BEGIN block that writes a variable of a sub';
is_types <<~'P', { 3 => 'True' }, 'a module that is there already';
    use Mod::Data; my $x = require Mod::Data;
    PROBE($x);
    P
gives_up 'require Mod::Later;', 'a file that is read when the program runs at FILE line 2', 'and one that is not';
is_types <<~'P', { 3 => 'Str, Undef, Str', 5 => 'Int', 6 => 'False | True' }, 'Scalar::Util';
    use Scalar::Util qw(blessed reftype refaddr looks_like_number); my $o = bless [], 'A';
    PROBE(blessed($o), blessed(1), reftype($o));
    my $x = @ARGV ? [] : 1;
    if ( !reftype($x) ) { PROBE($x) }
    PROBE(looks_like_number('x'));
    P
is_types <<~'P', { 3 => 'Int | Undef', 4 => 'ArrayRef | Int | Str', 6 => 'ArrayRef', 7 => 'False | True', 8 => 'Int', 9 => 'Int, Int', 10 => 'Str' }, 'List::Util';
    use List::Util qw(first sum max reduce any uniq shuffle min pairs); my @l = ( 1, 2 );
    PROBE(first { $_ > 1 } @l);
    PROBE(scalar reduce { ref $a ? 'x' : [ $a, $b ] } 1, 2, 3);
    my $x = 1;
    my $f = any { $x = []; 1 } @l; PROBE($x) if ref $x;
    PROBE($f);
    PROBE(scalar(@{[ uniq @l ]}));
    my ( $p, $q ) = shuffle @l; PROBE($p // 1, $q // 1);
    my ($pair) = pairs a => 1; PROBE($pair->[0]) if $pair;
    P
is_types <<~'P', { 3 => 'Int | Undef' }, 'the variable of a block in List::Util is the element';
    use List::Util 'first'; my @l = ([]);
    no warnings; my $f = first { $_ = 1 } @l; PROBE($l[0]) if !ref $l[0];
    P
is_types 'our $g; BEGIN { $g = 1; Internals::SvREADONLY($g, 1) } eval { $g = [] }; PROBE($g);', { 2 => 'ArrayRef | Int' }, 'a variable that cannot be written';

done_testing;
