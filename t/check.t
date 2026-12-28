# ABOUTME: The answers of the check: types OK, a line for each bad conversion, or not checked.
# ABOUTME: What it calls certain is held to what perl says when the program runs.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

sub answer ($code) {
    my ( undef, $err, $status ) = run_perl( "use v5.44;\n$code", '-c', '-MDevel::Rhei' );
    return ( $err, $status >> 8 );
}

{
    my ( $err, $status ) = answer(q{my $x = 1; say $x + 1, " $x";});
    is $err, "FILE types OK\nFILE syntax OK\n", 'nothing found';
    is $status, 0, 'and its status';
}

# Undef and strings that are no number: perl warns in the same words, if not with the string in place of the variable.
my %certain = (
    'undef in arithmetic'      => [ 'my $x;' . "\n" . 'my $y = $x + 1;', 'Use of uninitialized value $x in addition (+)' ],
    'on the right'             => [ 'my $x;' . "\n" . 'my $y = 2 - $x;', 'Use of uninitialized value $x in subtraction (-)' ],
    'undef in a comparison'    => [ 'my $x;' . "\n" . 'say "a" if $x < 1;', 'Use of uninitialized value $x in numeric lt (<)' ],
    'undef in eq'              => [ 'my $x;' . "\n" . 'say "a" if $x eq "a";', 'Use of uninitialized value $x in string eq' ],
    'undef in quotes'          => [ 'my $x;' . "\n" . 'my $y = "a$x";', 'Use of uninitialized value $x in concatenation (.) or string' ],
    'undef alone in quotes'    => [ 'my $x;' . "\n" . 'my $y = "$x";', 'Use of uninitialized value $x in string' ],
    'undef in a print'         => [ 'our $x;' . "\n" . 'print "a", $x, "\n";', 'Use of uninitialized value $x in print' ],
    'undef in a say to STDERR' => [ 'my $x;' . "\n" . 'say STDERR $x;', 'Use of uninitialized value $x in say' ],
    'undef after both arms'    => [ 'my $x = 1; if (@ARGV) { $x = undef } else { $x = undef }' . "\n" . 'my $y = $x * 2;', 'Use of uninitialized value $x in multiplication (*)' ],
    'what a sub gives'         => [ 'sub f { return }' . "\n" . 'my $y = f() + 1;', 'Use of uninitialized value in addition (+)' ],
    'a word'                   => [ 'my $x = "abc";' . "\n" . 'my $y = $x + 1;', q{Argument $x isn't numeric in addition (+)} ],
    'a word written there'     => [ "my \$x = 1;\n" . 'my $y = $x + "3 apples";', q{Argument isn't numeric in addition (+)} ],
    'a word in =='             => [ 'my $x = "abc";' . "\n" . 'say 1 if $x == 0;', q{Argument $x isn't numeric in numeric eq (==)} ],
    'a word in +='             => [ 'my $x = "abc";' . "\n" . '$x += 1;', q{Argument $x isn't numeric in addition (+)} ],
    'undef in *='              => [ 'my $x;' . "\n" . '$x *= 2;', 'Use of uninitialized value $x in multiplication (*)' ],
    'undef on the right of .=' => [ 'my $x; my $y = "a";' . "\n" . '$y .= $x;', 'Use of uninitialized value $x in concatenation (.) or string' ],
    'undef in an elsif'        => [ 'my $x; my $z = 1; if ($z == 2) { print 1 }' . "\n" . 'elsif ($x + 1) { print 1 }', 'Use of uninitialized value $x in addition (+)' ],
    'undef in minus'           => [ 'my $x;' . "\n" . 'my $y = -$x;', 'Use of uninitialized value $x in negation (-)' ],
);
for my $name ( sort keys %certain ) {
    my ( $code, $text ) = $certain{$name}->@*;
    my ( $err, $status ) = answer($code);
    is $err, "certain: $text at FILE line 3.\n", $name;
    is $status, 1, "$name: status 1";
    my ( undef, $perl ) = run_perl( "use v5.44;\n$code", );
    $perl =~ s/Argument ".*?" isn't/Argument isn't/;
    like $perl, qr/^\Q@{[ $text =~ s{Argument \$x isn't}{Argument isn't}r ]}\E at FILE line 3\.$/m, "$name: perl says so too";
}

# perl says nothing about a reference that becomes its address.
for (
    [ 'my $x = [];' . "\n" . 'say "many" if $x > 10;', 'Reference $x used as a number in numeric gt (>)', 'as a number' ],
    [ 'my $x = {};' . "\n" . 'say "it is $x";',        'Reference $x used as a string in concatenation (.) or string', 'as a string' ],
    [ 'my $x = {};' . "\n" . '$x++;',                  'Reference $x used as a number in preincrement (++)', 'in ++' ],
) {
    my ( $code, $text, $name ) = @$_;
    is [ answer($code) ], [ "certain: $text at FILE line 3.\n", 1 ], "a reference $name";
    is( ( run_perl("use v5.44;\n$code") )[1], '', 'and perl is silent' );
}

is [ answer("my \$x; \$x = 1 if \@ARGV;\nmy \$y = \$x + 1;") ],
    [ "possible: Use of uninitialized value \$x in addition (+) at FILE line 3.\n", 1 ], 'undef on one way only';
is [ answer("my \$x = 1; \$x = 'abc' if \@ARGV;\nmy \$y = \$x + 1; \$y = \$x . 'a';") ],
    [ "possible: Argument \$x isn't numeric in addition (+) at FILE line 3.\n", 1 ], 'a word on one way only';
is [ answer("my \$x;\nfor my \$i (1, 2) { my \$y = \$x . 'a'; \$x = 1 }") ],
    [ "possible: Use of uninitialized value \$x in concatenation (.) or string at FILE line 3.\n", 1 ], 'undef in the first turn only is not certain';
is [ answer("my \$x;\nmy \$y = \$x + 1;\n\$y = \$x . 'a';") ],
    [ "certain: Use of uninitialized value \$x in addition (+) at FILE line 3.\ncertain: Use of uninitialized value \$x in concatenation (.) or string at FILE line 4.\n", 1 ],
    'each place has its line';

for (
    [ 'my $x; $x += 1; $x -= 1; my $y; $y .= "a"; my $z; $z++; my $w; $w--;', 'operators that may start with undef' ],
    [ q{my $x; if ($x) { } my $y = !$x;}, 'a test of undef' ],
    [ 'my $x = !!0; my $y = $x + 1; say "a$x";',                       'false is a good 0 and a good empty string' ],
    [ 'my $x = "3.0"; my $y = $x + " 4 ";',                            'a string that is a number to perl' ],
    [ 'for my $x (@ARGV) { my $y = $x + 1; }',                         'an argument, which nobody knows' ],
    [ 'my $x = eval { die "a\n"; }; if ($x) { say $x + 1 }',           'code that is never reached' ],
    [ 'my $x; $x = 1 if @ARGV; $x //= 2; say $x + 1;',                 'undef that is tested away' ],
    [ q{eval { die "a\n" }; say "it was $@";}, 'a variable of perl' ],
) {
    my ( $code, $name ) = @$_;
    is [ answer($code) ], [ "FILE types OK\nFILE syntax OK\n", 0 ], "good: $name";
}

{
    my ( $err, $status ) = answer("my \$x;\nmy \$y = \$x + 1;\nmy \@a = (1);");
    is $err, "FILE types not checked: no rule for an assignment to padav at FILE line 4.\n", 'not checked, though there is something to find';
    is $status, 2, 'and its status';
}
{
    my ( $err, $status ) = answer('my $x = ;');
    unlike $err, qr/types/, 'a syntax error is left to perl';
    is $status, 255, 'and its status';
    unlike( ( answer( "f();\nsub f { --3 }" ) )[0], qr{types}, 'also an error that perl finds late' );
    unlike( ( answer('BEGIN { exit 3 }') )[0], qr/types/, 'an exit while it compiles leaves nothing to say' );
}
{
    my ( $err, $status ) = answer('sub f { my $x; return $x + 1 }');
    like $err, qr/certain: .*line 2/, 'a program that has subs and nothing else is checked too';
    is [ ( run_perl( 'sub f { my $x; return $x + 1 }', '-c', '-MDevel::Rhei' ) )[ 1, 2 ] ],
        [ 'certain: Use of uninitialized value $x in addition (+) at FILE line 1.' . "\n", 256 ], 'also without a use line';
    is( ( run_perl( '', '-c', '-MDevel::Rhei' ) )[1], "FILE types OK\nFILE syntax OK\n", 'and one with nothing at all' );
}
{
    my ( $out, $err, $status ) = run_perl( "use v5.44; my \$x; no warnings; my \$y = \$x + 1; say 'ran'; exit 5", '-MDevel::Rhei' );
    is [ $out, $status >> 8 ], [ "ran\n", 5 ], 'without -c the program runs, and has its own status';
    like $err, qr/^certain: /, 'after the answer';
}

done_testing;
