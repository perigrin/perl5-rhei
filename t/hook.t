# ABOUTME: Holds the hook to two promises: it sees every sub that compiles, and the program does not notice.
# ABOUTME: Each program runs in a perl of its own.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

sub seen (@how) {
    my ( $out, $err ) = run_perl( <<~'PERL', '-It/lib', '-MSeen', @how );
        use v5.44;
        sub later;
        sub named { my $anon = sub { 1 }; return $anon }
        sub later { 2 }
        BEGIN { eval 'sub inner { 3 }; 1' or die }
        print "ran\n";
        eval 'sub too_late { 4 }';
        PERL
    return ( $out, join ' ', sort $err =~ /^seen: (\S+)$/mg );
}

for my $how ( '-MB::Rhei', '-MO=Rhei' ) {
    my ( $out, $seen ) = seen($how);
    like $seen, qr/\b\Q$_\E\b/, "$how sees $_" for qw(sub:named sub:__ANON__ sub:later sub:inner main);
    unlike $seen, qr/too_late/, "$how is gone when the program runs";
    is $seen =~ s/main//gr, D(), 'the main program is seen';
    is( () = $seen =~ /main/g, 1, "$how sees the main program once" );
    is $out, $how =~ /O=/ ? '' : "ran\n", "$how " . ( $how =~ /O=/ ? 'does not run the program' : 'runs the program' );
}

my %program = (
    'output and exit code' => q{use v5.44; my $x = []; say ref $x; exit 3},
    'a die'                => q{use v5.44; my $x = 1; die "out\n"},
    'a syntax error'       => q{use v5.44; sub f { 1 } my $x = ; },
    'an undeclared name'   => q{use v5.44; sub f { 1 } $nope = 1; sub g { 2 } },
    '$@ and $! in BEGIN'   => q{use v5.44; BEGIN { $@ = 'kept'; $! = 13 } sub f { 1 } BEGIN { print "$@ ", $!+0, "\n" }},
    '$@ at the start'     => q{print "[$@]"; sub f { 1 }},
    'a __DIE__ handler'    => q{use v5.44; BEGIN { $SIG{__DIE__} = sub { print "handler\n" } } sub f { 1 } say 'end'},
    'warnings'             => q{use v5.44; use warnings; my $x; print "a$x"; },
    'closures'             => q{use v5.44; my @s = map { my $n = $_; sub { $n } } 1, 2; say $_->() for @s},
    'line numbers'         => qq{use v5.44;\nsub f { 1 }\nBEGIN { warn 'here' }\nwarn 'there';},
);
for my $name ( sort keys %program ) {
    is [ run_perl( $program{$name}, '-MB::Rhei' ) ], [ run_perl( $program{$name}, '-MB' ) ], "$name: the same without the module";
    is [ run_perl( $program{$name}, '-MB::Rhei', '-It/lib', '-MDies' ) ], [ run_perl( $program{$name}, '-MB' ) ],
        "$name: the same with a callback that dies";
}

done_testing;
