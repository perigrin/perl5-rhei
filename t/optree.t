# ABOUTME: Holds the copy of the ops to what the program says: names, constants, labels, lines, variables.
# ABOUTME: Each program runs in a perl of its own, and t/lib/Tree.pm prints the copy.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

sub tree ($code) { return ( run_perl( $code, '-It/lib', '-MTree' ) )[1] }

{
    my $got = tree("use v5.44;\nour \$g = 'text';\nLOOP: while (\@ARGV) { next LOOP }\nsub f { return 42 }\n");
    like $got, qr/== sub f\n/,                                     'a named sub';
    like $got, qr/== main /,                                       'the main program';
    like $got, qr/sassign[^\n]*line=2\n\s+const [^\n]*const=text/, 'a constant and its line';
    like $got, qr/gv [^\n]*global=main::g/,                        'a package variable';
    like $got, qr/next label=LOOP line=3/,                         'a label that is jumped to';
    like $got, qr/nextstate label=LOOP line=3/,                    'a label on a statement';
    like $got, qr/return line=4\n\s+pushmark[^\n]*\n\s+const [^\n]*const=42/, 'what a return gives';
}
{
    my $got = tree('use v5.44; my $x = 1; my $s = sub { sub { $x = 2 } }; sub f { $x = 3 } { my $x = 4; }');
    my @id = $got =~ /id=(\$x\S+)/g;
    is scalar(@id), 4, 'each mention of $x is there';
    my %count;
    $count{$_}++ for @id;
    is [ sort { $a <=> $b } values %count ], [ 1, 3 ], 'one name, two variables: subs share the outer one, the block has its own';
}
{
    my $got = tree('use v5.44; sub f; my $x = 1; sub g { my $y = 1; my $s = sub { $y = 2 } } sub f { my $z = 1; my $s = sub { $z = 2 } }');
    for my $name (qw(y z)) {
        my %id = map { $_ => 1 } $got =~ /id=(\$$name\S+)/g;
        is scalar( keys %id ), 1, "\$$name is one variable" . ( $name eq 'z' ? ', in a sub that was declared first' : '' );
    }
}
{
    my $got = tree('use v5.44; my $x = []; my $h = {}; $x = {};');
    is scalar( () = $got =~ /emptyavhv line=1 var=\$/g ), 3, 'an op that writes to a variable by itself names it';
}
{
    my ( undef, $got ) = run_perl( 'use v5.44; sub f { 1 }', '-It/lib', '-MTree', '-MBreaks' );
    like $got, qr/== sub f failed: it broke/, 'a sub that cannot be read is remembered as such';
}

done_testing;
