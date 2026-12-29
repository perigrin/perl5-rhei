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
    mkdir "$dir/A" if !-d "$dir/A";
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
gives_up "sub old { return 1 }\nrequire A::Again; old();", 'main::old, which a file defines again at \S+ line \d+', 'a file that defines a sub of the program again';
file 'A/Exit.pm', "package A::Exit; BEGIN { exit 3 } 1;\n";
gives_up 'require A::Exit;', 'A/Exit.pm, which ends the program when it is compiled at FILE line 2', 'a file that calls exit';
file 'A/Tie.pm', "package A::Tie; tie my \@x, 'A::One'; 1;\n";
gives_up 'require A::Tie;', '.*no rule for tie at \S+Tie.pm line 1', 'a file that cannot be read';
file 'A/subs.pl', "my \$x = shift; sub x_of { return \$x } 1;\n";
gives_up "do 'A/subs.pl', x_of() for 1, 2;", 'A/subs.pl, which makes its subs again at FILE line 2', 'subs of a file that runs again';

# Without -c, the program must not see that its files were read.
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
is $with[1], "FILE types OK\n$alone[1]", 'and says the same after the answer';
is $with[2], $alone[2], 'and ends the same way';

done_testing;
