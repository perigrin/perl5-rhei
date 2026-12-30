# ABOUTME: Holds the hook to two promises: it reads every sub of the program, and the program does not notice.
# ABOUTME: Each program runs in a perl of its own.
use v5.44;
use Config;
use Test2::V0;
use lib 't/lib';
use Run;

is_types <<~'P', { 4 => 'Int', 5 => 'Str', 6 => 'ArrayRef', 7 => 'HashRef', 8 => 'Num' }, 'each kind of sub is read';
    use Carp;
    sub later;
    sub named { PROBE(1) }
    my $anon = sub { PROBE("s") };
    sub later { PROBE([]) }
    sub outer { sub inner { PROBE({}) } }
    PROBE(1.5); named(); later(); inner();
    P
is_types <<~'P', { 3 => 'Int', 4 => 'Int, Str' }, 'one variable in nested subs, in a sub that was declared first';
    sub f; my $x = 1;
    sub f { my $z = 1; my $s = sub { sub { PROBE($z = 2) } }; PROBE($z);
    { my $x = "s"; PROBE($z, $x) } } f();
    P
gives_up "my \$x = 1;\n#line 90 \"other\"\nsub f { my \$r = setpgrp 0, \$x }", 'no rule for setpgrp at other line 90', 'a sub that says it is in another file';

my %program = (
    'output and exit code' => q{use v5.44; my $x = []; say ref $x; exit 3},
    'types that are bad'   => q{use v5.44; no warnings; my $x; say $x + 1; exit 3},
    'a die'                => q{use v5.44; my $x = 1; die "out\n"},
    'a syntax error'       => q{use v5.44; sub f { 1 } my $x = ; },
    'an undeclared name'   => q{use v5.44; sub f { 1 } $nope = 1; sub g { 2 } },
    '$@ and $! in BEGIN'   => q{use v5.44; BEGIN { $@ = 'kept'; $! = 13 } sub f { 1 } BEGIN { print "$@ ", $!+0, "\n" }},
    '$@ and $! at the start' => q{print "[$@]", $!+0; sub f { 1 }},
    'handlers'             => q{use v5.44; BEGIN { $SIG{__DIE__} = $SIG{__WARN__} = sub { print "handler\n" } } my $x; sub f { $x . 1 } f(); say 'end'},
    'closures'             => q{use v5.44; my @s = map { my $n = $_; sub { $n } } 1, 2; say $_->() for @s},
    'line numbers'         => qq{use v5.44;\nsub f { 1 }\nBEGIN { warn 'here' }\nwarn 'there';},
    'objects end in time'  => q{use v5.44; sub DESTROY { print "gone\n" } BEGIN { my $x = bless []; my $f = sub { $x } } { my $x = bless {}; } our $o = bless []; print "end\n";},
    'code in a regex'      => q{use v5.44; my $n = 0; 'aaa' =~ /(?:a(?{ $n++ }))*/; my $p = '(?{ $n++ })'; use re 'eval'; 'a' =~ /a$p/; say $n; my @l = (1 .. 3); say "@l"},
    'code compiled late'   => q{use v5.44; eval 'sub late { 4 } 1' or die; say late(); say eval '1 +'; print $@ ? "err\n" : ''},
    'a format'             => qq{our \$x = 'a';\nformat STDOUT =\n@<<\n\$x\n.\nwrite;},
    'strict not loaded'      => q{BEGIN { strict->import } $x = 1; print "$x\n"},
    'XSLoader not loaded'    => q{print defined &XSLoader::load ? 1 : 0; XSLoader::load('List::Util')},
    'XSLoader loaded late'   => q{require XSLoader; require List::Util; print List::Util::sum(1, 2)},
    'DynaLoader loaded late' => q{require DynaLoader; require POSIX; print POSIX::floor(1.5)},
    'what is loaded'         => q{print join ' ', grep { !m{^Devel/Rhei} } sort keys %INC},
    'nothing at all'       => q{},
    'a sub alone'          => q{sub f { 1 }},
    'an integer stays one' => q{use B; our $i; BEGIN { $i = 42 } print ref B::svref_2object( \$i )},
    'END and CHECK'        => q{use v5.44; END { say 'end' } CHECK { say 'check' } INIT { say 'init' } say 'run'},
    'an exit in BEGIN'     => q{sub f { 1 } BEGIN { print "a"; exit 4 }},
);
$program{'threads'} = q{use v5.44; use threads; my $x = 1; BEGIN { threads->create( sub { eval 'sub g { 1 }'; print "in\n" } )->join } threads->create( sub { $x++; print "in $x\n" } )->join; say $x}
    if $Config{useithreads};
$program{"$_, and a new line"} = "$program{$_}\n\n" for keys %program;    # perl clears $! at the end of a file, so an error must come before
for my $name ( sort keys %program ) {
    my @with = run_perl( $program{$name}, '-MDevel::Rhei' );
    $with[1] =~ s/^(?:FILE types |certain: |possible: ).*\n//mg;
    is \@with, [ run_perl( $program{$name} ) ], "$name: the same without the module";
}

done_testing;
