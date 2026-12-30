# ABOUTME: Tests of files that the program reads when it runs: require and do FILE.
# ABOUTME: The files are compiled and not run, and what they do is followed where the program reads them.
use v5.44;
use Test2::V0;
use File::Temp 'tempdir';
use lib 't/lib';
my $dir;
BEGIN { $dir = tempdir( CLEANUP => 1 ) }
use lib $dir;
use Run;

# Writes a file that the programs can find
sub file ( $name, $code ) {
    -d "$dir/$_" or mkdir "$dir/$_" for qw(A B);
    open my $fh, '>', "$dir/$name" or die "$name: $!";
    print $fh $code;
    close $fh or die "$name: $!";
    return;
}

file 'A/Plain.pm', <<~'F';
    package A::Plain; use v5.44;
    our $x = 5; our @list = ( 1, 'a' );
    my $own = []; my $late;
    sub own { return $own } sub late { return $late } sub set { $late = shift; return }
    sub name { return 'plain' }
    F
is_types <<~'P', { 2 => 'Undef', 4 => 'Int, Str', 5 => 'ArrayRef, Undef, Str', 7 => 'HashRef' }, 'a module that the program requires';
    PROBE($A::Plain::x);
    require A::Plain;
    PROBE($A::Plain::x, $A::Plain::list[1]);
    PROBE(A::Plain::own(), A::Plain::late(), A::Plain->name);
    A::Plain::set({});
    PROBE(A::Plain::late());
    P
is_types <<~'P', { 4 => 'ArrayRef', 6 => 'ArrayRef' }, 'it runs once';
    require A::Plain;
    $A::Plain::x = [];
    PROBE($A::Plain::x);
    require A::Plain; require 'A/Plain.pm';
    PROBE($A::Plain::x);
    P
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'it may have run';
    require A::Plain if @ARGV;
    $A::Plain::x = [] if !@ARGV; require A::Plain if !@ARGV;
    PROBE($A::Plain::x // 1);
    P
is_types <<~'P', { 2 => 'True', 3 => 'True' }, 'what require gives';
    PROBE(scalar require A::Plain);
    PROBE(scalar require A::Plain);
    P

file 'A/Kid.pm', <<~'F';
    package A::Kid; use strict; use parent 'A::Base';
    sub new { my $class = shift; return bless { n => 1 }, $class }
    1;
    F
file 'A/Base.pm', <<~'F';
    package A::Base; use strict; our $count = 0; my %seen = ( a => [] );
    sub n { my $self = shift; $count++; return $self->{n} } sub seen { return $seen{a} } sub DESTROY { }
    1;
    F
is_types <<~'P', { 4 => 'Int, ArrayRef, Int' }, 'a module that uses another';
    require A::Kid;
    my $kid = A::Kid->new;
    PROBE($kid->n, $kid->seen, $A::Base::count);
    P
finds <<~'P', 'certain: Use of uninitialized value in addition (+) at FILE line 4.', 'and a finding in the program';
    require A::Kid;
    my $kid = A::Kid->new; $kid->{n} = undef;
    say $kid->n + 1;
    P

file 'A/config.pl', "my \$n = 1;\n{ port => 80, list => [ \$n ], home => \$ENV{HOME} }\n";
file 'A/list.pl',   "( 1, 'a', undef )\n";
file 'A/dies.pl',   "our \$left = []; die 'no' if \@ARGV; \$left = 1; 'text'\n";
is_types <<~'P', { 3 => 'HashRef, ArrayRef | Str | Undef, ArrayRef | Str | Undef', 5 => 'Str | Undef', 7 => 'Str | Undef, ArrayRef | Int' }, 'do FILE';
    my $c = do 'A/config.pl';
    PROBE($c, $c->{port}, $c->{list});
    my @l = do 'A/list.pl';
    PROBE($l[ @ARGV ]);
    our $left; my $d = do 'A/dies.pl';
    PROBE($d, $left);
    P
is_types <<~'P', { 2 => 'Undef', 4 => 'Int, Str', 5 => 'None' }, 'files that are not there';
    PROBE(scalar do 'A/none.pl');
    my $has = eval { require A::None; 1 } ? 'yes' : 2;
    PROBE($has, "$@");
    require A::None; PROBE(1);
    P
file 'A/False.pm', "package A::False; our \$x = 1; 0;\n";
file 'A/Bad.pm',   "package A::Bad; use strict; \$x = 1; 1;\n";
is_types <<~'P', { 3 => 'Int | Undef, Int | Undef', 5 => 'Undef' }, 'a file that gives a false value, and one that does not compile';
    my $r = eval { require A::False; 1 };
    PROBE($A::False::x, $r);
    my $s = eval { require A::Bad; 1 };
    PROBE($s);
    P

file 'A/One.pm', "package A::One; our \$x = 1; 1;\n";
file 'A/Two.pm', "package A::Two; our \$x = 'two'; 1;\n";
is_types <<~'P', { 4 => 'Int', 7 => 'Int, Str | Undef' }, 'a name in a variable';
    my $file = 'A/One.pm';
    require $file;
    PROBE($A::One::x);
    for my $f ( 'A/One.pm', 'A/Two.pm' ) { require $f }
    my $or = @ARGV ? 'A/One.pm' : 'A/Two.pm'; require $or;
    PROBE($A::One::x, $A::Two::x);
    P

file 'A/Round.pm', "package A::Round; our \$x = 1; require A::About; our \$y = \$A::About::y; 1;\n";
file 'A/About.pm', "package A::About; require A::Round; our \$y = [\$A::Round::x]; 1;\n";
is_types <<~'P', { 3 => 'Int, ArrayRef' }, 'two that require each other';
    require A::Round;
    PROBE($A::Round::x, $A::Round::y);
    P
file 'A/Begin.pm', "package A::Begin; my \$x; BEGIN { \$x = []; \$A::Begin::y = 1; push \@main::seen, 'x' } sub x { return \$x } 1;\n";
is_types <<~'P', { 3 => 'Undef, Undef', 6 => 'ArrayRef, Int, Str', 9 => 'Str | Undef' }, 'a BEGIN block of the file';
    our @seen;
    PROBE($seen[0], $A::Begin::y);
    @seen = ();
    require A::Begin;
    PROBE(A::Begin::x(), $A::Begin::y, $seen[0]);
    require A::One; @seen = ();
    if (@ARGV) { $A::Begin::y = {} }
    PROBE($seen[0]);
    P
is_types <<~'P', { 4 => 'Str' }, 'a file that is used by another one that was read';
    require A::Kid; require A::Base;
    my $n = 'x'; $A::Base::count = $n;
    PROBE($A::Base::count);
    P

file 'A/bare.pl', <<~'F';
    use v5.44; our $x = 5; our @list = ( our $seen );
    sub bare { return [] }
    F
is_types <<~'P', { 3 => 'True', 5 => 'Undef, Int', 7 => 'Str' }, 'a file has the package of the code that reads it';
    our $x = 'a'; our $seen = 1; package Other { our $seen = {}; sub in { no strict 'refs';
        PROBE(scalar require 'A/bare.pl');
    } } Other::in();
    PROBE($main::list[0], $Other::x);
    package main;
    PROBE($x);
    P
is_types <<~'P', { 4 => 'HashRef | Undef, ArrayRef' }, 'and a do FILE';
    package Other; our $seen = {};
    do 'A/bare.pl';
    main::PROBE($Other::list[0], Other::bare());
    P
gives_up <<~'P', 'A/bare.pl, which uses the package that reads it at FILE line 3', 'a file that two packages may read';
    package Other { sub in { require 'A/bare.pl' } }
    @ARGV ? Other::in() : require 'A/bare.pl';
    P
file 'A/late.pm', <<~'F';
    use strict; use warnings; package A::late; our $x = 5;
    1;
    F
is_types <<~'P', { 4 => 'Int' }, 'a file with a package of its own';
    package Other { sub in { require A::late } }
    @ARGV ? Other::in() : require A::late;
    PROBE($A::late::x);
    P
file 'A/imports.pm', <<~'F';
    use Scalar::Util 'blessed'; package A::imports; our $x = 5;
    1;
    F
gives_up <<~'P', 'A/imports.pm, which uses the package that reads it at FILE line 3', 'a file that imports before its package';
    package Other { sub in { require A::imports } }
    @ARGV ? Other::in() : require A::imports;
    P
file 'A/into.pm', <<~'F';
    package A::into; use v5.44; no strict 'refs';
    sub import { my $c = caller; push @{ ${"${c}::list"}[0] }, 's' if @{"${c}::list"} }
    1;
    F
file 'A/imports_into.pm', <<~'F';
    use A::into; package A::imports_into; our $x = 5;
    1;
    F
gives_up <<~'P', 'A/imports_into.pm, which uses the package that reads it at FILE line 4', 'and one that changes what an element of its reader refers to';
    our $l; BEGIN { our @list = ([1]); $l = $list[0]; @Other::list = ([1]) }
    package Other { sub in { require A::imports_into } }
    @ARGV ? Other::in() : require A::imports_into;
    print $l->[1];
    P
gives_up 'my $f = shift; require $f;', 'a file that is read when the program runs at FILE line 2', 'a name that is not known';
gives_up "unshift \@INC, 'x';\nrequire A::One;", 'a file that is read when the program runs, which @INC may change at FILE line 3', '@INC changes';
is_types <<~'P', { 3 => 'Int' }, 'a dot leaves @INC, which has none';
    { local @INC = @INC; pop @INC if @INC && $INC[-1] eq '.'; require A::One }
    PROBE($A::One::x);
    P
file 'A/count.pl', '$main::n = defined $main::n ? $main::n + 1 : 0; 1;';
is_types <<~'P', { 3 => 'True, Undef', 4 => 'Str', 6 => 'True' }, 'what %INC says';
    BEGIN { $INC{'A/None.pm'} = 1 } $INC{'A/Two.pm'} = 1; my $r = require A::Two;
    PROBE($r, $A::Two::x); require A::One;
    PROBE($INC{'A/One.pm'}); 
    $r = require A::None;
    PROBE($r);
    P
is_types <<~'P', { 3 => 'Inf | Int' }, 'a do counts for a require';
    { our $n; do 'A/count.pl'; require 'A/count.pl'; do 'A/count.pl'; }
    PROBE($main::n);
    P
is_types <<~'P', { 3 => 'Int' }, 'other places while a sub runs';
    require A::One; { local @INC = ('x'); push @INC, 'y' }
    PROBE($A::One::x);
    P
file 'A/Asks.pm', "# line 9 \"$Run::dir/program.pl\"\npackage A::Asks; my \$x = \$main::y; main::PROBE(\$x); 1;\n";
is_types <<~'P', { 3 => 'ArrayRef', 9 => 'Int' }, 'a file may ask too';
    BEGIN { our $y = 1 } require A::Asks; my $z = [];
    PROBE($z);
    P
file 'A/fails.pl', 'die "no\n"; 1;';
is_types <<~'P', { 3 => 'Scalar', 4 => 'Scalar' }, 'a file that died is not read again';
    eval { require 'A/fails.pl' }; my $first = $@; eval { require 'A/fails.pl' };
    PROBE($first);
    PROBE($@);
    P
file 'A/Again.pm', "package A::Again; sub main::old { return 'new' } 1;\n";
is_types <<~'P', { 3 => 'Int, Int', 5 => 'Int, Str' }, 'a file that defines a sub of the program again';
    sub old { return 1 } sub calls { return old() } my $first = old(); my $r = \&old;
    PROBE($first, calls());
    if (@ARGV) { require A::Again }
    PROBE($r->(), do { require A::Again; old() });
    P
file 'A/Meth.pm', "package A::Meth; no warnings; sub A::Early::name { return [] } sub late { return A::Early->name } 1;\n";
is_types <<~'P', { 3 => 'Int', 4 => 'ArrayRef, ArrayRef' }, 'and a method';
    package A::Early { sub name { return 1 } sub other { return $_[0]->name } } my $first = A::Early->other;
    PROBE($first); require A::Meth;
    PROBE(scalar A::Early->other, scalar A::Meth::late());
    P
file 'A/Exit.pm', "package A::Exit; BEGIN { exit 3 } 1;\n";
gives_up 'require A::Exit;', 'A/Exit.pm, which ends the program when it is compiled at FILE line 2', 'a file that calls exit';
file 'A/Tie.pm', "package A::Tie; tie my \@x, 'A::One'; 1;\n";
gives_up 'require A::Tie;', '.*no rule for tie at \S+Tie.pm line 1', 'a file that cannot be read';
file 'A/subs.pl', "my \$x = shift; sub x_of { return \$x } 1;\n";
gives_up "do 'A/subs.pl', x_of() for 1, 2;", 'A/subs.pl, which makes its subs again at FILE line 2', 'subs of a file that runs again';

# What the BEGIN blocks of a file use must be what it was when the file was compiled for the check.
file 'B/Base.pm', "package B::Base; use Exporter 'import'; our \@EXPORT_OK = qw(foo); our \$VERSION = 3; our \$x = []; sub foo { return [] } 1;\n";
file 'B/Kid.pm',  "package B::Kid; use B::Base qw(foo); our \$v = foo(); 1;\n";
file 'B/Kid2.pm', "package B::Kid2; use B::Base 2; our \$v = 1; 1;\n";
file 'B/Kid3.pm', "package B::Kid3; our \$v; BEGIN { \$v = \$B::Base::x ? 'a' : 5 } 1;\n";
gives_up 'require B::Base; my $r = eval { require B::Kid; 5 };', 'B/Kid.pm, which uses B/Base.pm, a file .* at FILE line 2', 'a file that uses one that was compiled only';
gives_up 'require B::Base; my $r = eval { require B::Kid2; 5 };', 'B/Kid2.pm, which uses B/Base.pm, a file .* at FILE line 2', 'and its version';
gives_up 'require B::Base; require B::Kid3;', 'B/Kid3.pm, whose BEGIN blocks use .* at FILE line 2', 'and its variable';
file 'B/Debug.pm', "package B::Debug; use constant DEBUG => \$main::DEBUG; our \$v; if (DEBUG) { \$v = [] } else { \$v = 1 } 1;\n";
gives_up 'our $DEBUG = 1; require B::Debug;', 'B/Debug.pm, whose BEGIN blocks use \$DEBUG, which the program may have changed at FILE line 2', 'a variable of the program';
gives_up 'our $DEBUG; BEGIN { $DEBUG = 0 } $DEBUG++; require B::Debug;', 'B/Debug.pm, whose BEGIN blocks use \$DEBUG, .* at FILE line 2', 'one that has another number';
is_types <<~'P', { 3 => 'ArrayRef' }, 'one that stays as it was';
    our $DEBUG; BEGIN { $DEBUG = 1 } my $n = $DEBUG; require B::Debug;
    PROBE($B::Debug::v);
    P
file 'B/Env.pm', "package B::Env; our \$v; BEGIN { \$v = \$ENV{RHEI_T} ? [] : 1 } 1;\n";
gives_up '$ENV{RHEI_T} = 1; require B::Env;', 'B/Env.pm, whose BEGIN blocks use %ENV, .* at FILE line 2', 'the environment';
file "B/Lists.pm", "package B::Lists; use List::Util qw(sum); 1;\n";
is_types q{$SIG{USR1} = sub { }; require B::Lists; PROBE(1);}, { 2 => "Int" }, "Exporter asks for a handler";
is_types <<~'P', { 3 => 'Int' }, 'and one that stays';
    require B::Env;
    PROBE($B::Env::v);
    P
file 'B/Ready.pm', "package B::Ready; BEGIN { die if !\$main::ready } our \$v = 1; 1;\n";
gives_up 'our $ready = 1; require B::Ready;', 'B/Ready.pm, whose BEGIN blocks use \$ready, .* at FILE line 2', 'a BEGIN block that dies';
file 'B/Undef.pm', "package B::Undef; BEGIN { undef \$main::g; \@main::l = (); delete \$main::h{k} } 1;\n";
gives_up 'our $g = 1; our @l = (1); our %h = (k => 1); require B::Undef;', 'B/Undef.pm, whose BEGIN blocks use .* at FILE line 2', 'writes that leave what was there';
file 'B/Push.pm', "package B::Push; BEGIN { push \@main::l, [] } 1;\n";
gives_up "our \@l = ('a'); require B::Push;", 'B/Push.pm, whose BEGIN blocks use @l, .* at FILE line 2', 'an array of the program';
file 'B/Call.pm', "package B::Call; BEGIN { main::cb([]) } 1;\n";
gives_up 'my $my = 1; sub cb { $my = $_[0] } require B::Call;', 'B/Call.pm, whose BEGIN blocks use \$my, .* at FILE line 2', 'a sub of the program, and its variable';
file 'B/A.pm', "package B::A; sub f { 1 } BEGIN { \$X::v = [] } 1;\n";
file 'B/B.pm', "package B::B; our \$b; BEGIN { \$b = defined &B::A::f ? [] : 1 } 1;\n";
file 'B/C.pm', "package B::C; our \$c = \$X::v; 1;\n";
gives_up "if (\@ARGV) { require B::A }\nrequire B::B;", 'B/B.pm, whose BEGIN blocks use B::A::f at FILE line 3', 'a sub of a file that may not be there';
gives_up "if (\@ARGV) { require B::A }\nrequire B::C;", 'B/C.pm, which uses \$X::v as the BEGIN blocks of B/A.pm left it at FILE line 3', 'a variable that another file may not have made yet';
file 'B/twice.pl', "BEGIN { \$main::n = defined \$main::n ? [] : 1 } 1;\n";
gives_up "do 'B/twice.pl';\ndo 'B/twice.pl'; PROBE(\$main::n);", 'B/twice.pl, whose BEGIN blocks use \$n, .* at FILE line 3', 'BEGIN blocks that run again';
file 'B/Inc.pm', "package B::Inc; our \$n; \$n = 5; our \$has = \$INC{'threads.pm'} ? 1 : 0; 1;\n";
is_types <<~'P', { 3 => 'Int' }, '%INC in the file only';
    require B::Inc;
    PROBE($B::Inc::n);
    P
file 'B/Loc.pm', "package B::Loc; BEGIN { \$main::g = [] } 1;\n";
gives_up 'our $g = 1; { local $g = 2; require B::Loc; PROBE($g) }', 'B/Loc.pm, whose BEGIN blocks use \$g, .* at FILE line 2', 'a variable that is local';

# A method that a file makes hides one that was there.
file 'B/Hides.pm', "package B::Hides; sub Kd::hi { return [] } 1;\n";
is_types <<~'P', { 3 => 'ArrayRef | Int', 4 => 'ArrayRef' }, 'a method that comes with a file';
    sub P1::hi { 1 } BEGIN { @Kd::ISA = 'P1' } my $q = Kd->hi; if (@ARGV) { require B::Hides }
    PROBE($q); require B::Hides;
    PROBE(scalar Kd->hi);
    P

# Files whose place or text the program decides
gives_up 'open my $f, ">", "/tmp/none"; my $r = do "./none.pl";', '\./none.pl, which is not there yet at FILE line 2', 'a file that the program may write';
gives_up 'chdir "/"; my $r = do "./none.pl";', '\./none.pl, which depends on the directory at FILE line 2', 'a file in another directory';

# Without -c, no file is read: the program must not see any of it.
file 'A/Seen.pm', "package A::Seen; BEGIN { print qq(compiled\\n); warn qq(warned\\n); \$main::n++ } print qq(ran\\n); 1;\n";
my $code = <<~'P';
    use v5.44;
    BEGIN { $SIG{CHLD} = sub { print "a child\n" } }
    our $n = 0;
    say join ',', grep { /^A/ } keys %INC;
    require A::Seen;
    say $n, wait, ' ', scalar <STDIN> // 'no more';
    my $f = 'A/One.pm'; require $f;
    END { say "end $$" =~ s/\d+/N/r }
    P
my @alone = run_perl($code);
my @with  = run_perl( $code, '-MDevel::Rhei' );
is $with[0], $alone[0], 'without -c the program prints the same';
is $with[1], "FILE types not checked: a file that is read when the program runs, which only a check with -c reads at FILE line 5.\n$alone[1]", 'and says the same after the answer';
is $with[2], $alone[2], 'and ends the same way';

file 'Redo.pm', "sub main::old { return [] } 1;\n";
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'a file that defines again a sub with two names';
    no warnings; sub old { return 1 } sub other { return 's' } *other = *old;
    require Redo; my $z = other();
    PROBE($z);
    P
file 'Fresh.pm', "sub Fr::fresh { return [] } 1;\n";
is_types <<~'P', { 4 => 'ArrayRef | Int' }, 'can, before a file has the sub';
    package Fr { } my $z = Fr->can('fresh') ? 1 : [];
    require Fresh;
    PROBE($z);
    P

# Nothing makes an object of the class here, so the module does, with what the class has from another file.
file 'A/Block.pm', "use v5.44; use experimental 'class'; class A::Block { field \$x; ADJUST { \$x = 1 } method x { return \$x } }\n1;\n";
is_types <<~'P', { 3 => 'Int | Undef' }, 'a class that nothing uses, and an ADJUST block of its parent';
    use experimental 'class'; use A::Block; class Kid :isa(A::Block) {
    method y { PROBE($self->x); return } }
    P

# (before any text of the program, so without `use v5.44`)
for my $version ( 'v5.10', '5.10.1', '5.010' ) {
    my ( $out, $err, $status ) = run_perl( "my \$y = require $version;", '-c', '-MDevel::Rhei' );
    is $err, "FILE types OK\nFILE syntax OK\n", "require $version is no file";
}

# A name that only this file sees, as builtin::export_lexically gives it.
file 'A/Lexical.pm', "package A::Lexical; use v5.44; no warnings;\nsub import { builtin::export_lexically( three => \\&three, '\$four' => \\my \$x ) }\nsub three (\$n = 3) { return \$n }\n1;\n";
is_types <<~'P', { 3 => 'Int', 4 => 'Str', 5 => 'Int' }, 'a sub that a module exports to the scope of the file';
    use A::Lexical;
    PROBE(three());
    PROBE(three('a'));
    sub f { return three() } PROBE(f());
    P

file 'A/Inner.pm', "use v5.44; use experimental 'class'; class A::Inner { my sub three (\$n = 3) { return \$n } method get { return three() } }\n1;\n";
is_types <<~'P', { 3 => 'Int' }, 'a `my sub` in a class of another file';
    use A::Inner;
    PROBE(A::Inner->new->get);
    P

# What a third review found.
file 'A/Holds.pm', "package A::Holds; use v5.44;\n{ my \$w = [1]; my sub in { return \$w } sub out { return in() } }\n1;\n";
gives_up "use A::Holds;\nPROBE(A::Holds::out());", '&in, which holds variables that were there before the program ran at \S+ line \d+', 'a `my sub` of a module that holds a variable';
is_types <<~'P', { 5 => 'Str', 6 => 'ArrayRef', 9 => 'Str' }, 'closures that are exported to a file, with their own variables';
    no warnings;
    sub mk { my $x = shift; return sub { return $x } }
    BEGIN { builtin::export_lexically(one => mk("a"), two => mk([])) }
    PROBE(one());
    PROBE(two());
    BEGIN { my $n = 0; builtin::export_lexically(inc => sub { return ++$n }, '$sc' => \$n) }
    $sc = "q";
    PROBE(inc());
    P
is_types <<~'P', { 4 => 'Int', 6 => 'Int, Str', 7 => 'Int' }, 'a `my sub` of the program itself that holds a variable';
    my $x = 1;
    my sub in { return $x }
    PROBE(in());
    sub f ($n) { my sub in { return $n } return in() }
    PROBE(f(1), f('a'));
    my @l; { my sub add { push @l, 1 } add(); } PROBE($l[0]);
    P
gives_up <<~'P', '&in, which holds variables of a closure at FILE line \d', 'a state sub that holds a variable of a closure';
    sub mk { my $v = shift; return sub { state sub in { return $v } return in() } }
    my $a = mk(1); my $b = mk([]);
    PROBE($b->());
    P
file 'own.pl', "package Own; our \$x = 1; 1;\n";
is_types "use utf8; no warnings;\npackage Caf\xc3\xa9 { require 'own.pl' }\nPROBE(\$Own::x);", { 4 => 'Int' }, 'a file for a package whose name is in Latin-1';
file 'same.pl', "no warnings; sub same () { 'from file' } package Xx; 1;\n";
gives_up <<~'P', 'same.pl, which uses the package that reads it at FILE line \d', 'a file that replaces a sub in each package that reads it';
    package A1 { sub same { [] } sub r { require "same.pl" } }
    package A2 { sub same { [] } sub r { require "same.pl" } }
    @ARGV ? A1::r() : A2::r(); PROBE(A1::same(), A2::same());
    P
file 'A/Imp.pm', <<~'F';
    package A::Imp; no strict 'refs';
    sub import {
        my $p = caller;
        if ($_[1] eq 'isa') { @{"${p}::ISA"} = 'Other' } elsif ($_[1] eq 'glob') { *{"${p}::x"} = \my $y }
        elsif ($_[1] eq 'value') { ${"${p}::x"} = 'new' } else { ${"${p}::x"}[0] = 'new' }
    }
    1;
    F
for my $how (qw(isa glob value element)) {
    file "imp_$how.pl", "use A::Imp '$how'; package Xx; 1;\n";
    gives_up <<~"P", "imp_$how.pl, which uses the package that reads it at FILE line \\d", "a file whose import changes its caller: $how";
        package Bse { sub new { return 1 } } package Other { sub new { return [] } }
        package A1 { BEGIN { our \@ISA = 'Bse'; our \$x; our \@x = 1 } sub r { require "imp_$how.pl" } }
        package A2 { BEGIN { our \@ISA = 'Bse'; our \$x; our \@x = 1 } sub r { require "imp_$how.pl" } }
        \@ARGV ? A1::r() : A2::r(); PROBE(A1->new, \$A1::x, \$A1::x[0], \$A2::x, \$A2::x[0]);
        P
}
file 'gone.pl', "BEGIN { delete \$main::{'A1::'} } 1;\n";
gives_up 'package A1 { sub r { require "gone.pl" } } A1::r();', 'gone.pl, which removes the package that reads it at FILE line 2', 'a file that removes the package that reads it';
file 'inherits.pl', "package Xx; our \$x; BEGIN { \$x = A2->new } 1;\n";
gives_up <<~'P', 'inherits.pl, .* at FILE line \d', 'a file that calls a method that the program gave to a class';
    package Bse { sub new { return 1 } }
    package A2 { our @ISA; @ISA = 'Bse'; require 'inherits.pl' }
    PROBE($Xx::x);
    P
file 'isa.pl', "use parent -norequire, 'Bse'; package Xx; 1;\n";
gives_up <<~'P', 'isa.pl, which uses the package that reads it at FILE line \d', 'and one that gives it a parent';
    package Bse { sub new { return "obj" } }
    package A1 { our @ISA; sub r { require "isa.pl" } }
    package A2 { our @ISA; sub r { require "isa.pl" } }
    @ARGV ? A1::r() : A2::r(); PROBE(scalar eval { A2->new });
    P

# What only its BEGIN blocks do in the package that reads it
file 'A/block.pm', "BEGIN { \$A::block::x = __PACKAGE__ eq 'main' ? 1 : [] } package A::block; 1;\n";
file 'A/tells.pm', "package A::tells; sub import { \$A::tells::x = \$_[1] eq 'main' ? 1 : [] } 1;\n";
file 'A/told.pm', "use A::tells __PACKAGE__; package A::told; 1;\n";
gives_up <<~"P", "A/$_.pm, which uses the package that reads it at FILE line 3", "a file that two packages read: $_" for qw(block told);
    package Other { sub in { require A::$_ } }
    \@ARGV ? Other::in() : require A::$_;
    P

done_testing;
