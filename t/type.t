# ABOUTME: Holds types and lists to what they mean: which values are in them, and that a join loses none.
# ABOUTME: Has no need of the optree.
use v5.44;
use Test2::V0;
use B::Rhei::Type;
use B::Rhei::List;

sub type (@names) { return B::Rhei::Type->of(@names) }
sub list ( $always, $rest, @types ) {
    return B::Rhei::List->new( at => [ map { type( split / \| / ) } @types ], always => $always, rest => $rest && type($rest) );
}

my @literal = (
    [ 1, 'Int' ], [ '42', 'Int' ], [ 1.5, 'Num' ], [ 10**308, 'Int' ], [ 9**9**9, 'Inf' ], [ -sin( 9**9**9 ), 'NaN' ],
    [ 'cat', 'Str' ], [ '', 'Str' ], [ undef, 'Undef' ], [ !!1, 'True' ], [ !!0, 'False' ],
    map { [ $_, 'Str' ] } '007', '3.0', '1e3', ' 3', '+3', '-0', 'Inf', 'NaN', "3\n", '0x10',
);
is( B::Rhei::Type->of_literal( $_->[0] )->show, $_->[1], 'the literal ' . ( $_->[0] // 'undef' ) . " is $_->[1]" ) for @literal;

is type()->show, 'None', 'no member is None';
is type(qw(Int ArrayRef))->show, 'ArrayRef | Int', 'a union keeps its members';
is type(qw(Int Str))->show, 'Str', 'a member under another is dropped';
is type(qw(True Int False))->show, 'False | Int', 'True is an Int, and False is not';
is type(qw(ArrayRef Ref HashRef))->show, 'Ref', 'each kind of reference is a Ref';
is type(qw(Undef Str DualVar Glob Ref))->show, 'Scalar', 'all of them are Scalar';
is type('Scalar')->show, 'Scalar', 'and Scalar is all of them';
is type(qw(Scalar Int))->show, 'Scalar', 'a join with Scalar';

is type(qw(Undef Int ArrayRef False))->if_true->show, 'ArrayRef | Int', 'what is true is not undef and not False';
is type(qw(Undef Int ArrayRef False))->if_false->show, 'False | Int | Undef', 'what is false is no reference';
is type('ArrayRef')->if_false->show, 'None', 'an array reference is never false';
is type('True')->if_false->show, 'None', 'nor is True';

{
    my @names = qw(Undef True False Int Num Inf NaN Str DualVar Glob ArrayRef HashRef CodeRef Ref);
    my $wrong = 0;
    for my $x (@names) {
        for my $y (@names) {
            my $xy = type($x)->join( type($y) );
            $wrong++ if $xy->show ne type($y)->join( type($x) )->show;
            $wrong++ if $xy->join( type($x) )->show ne $xy->show;
            $wrong++ if type($x)->join( type($y)->join( type('Int') ) )->show ne $xy->join( type('Int') )->show;
        }
    }
    is $wrong, 0, 'the order does not matter, and joining again adds nothing';
}

is list( 2, undef, 'Int', 'Undef' )->show, 'List[Int, Undef]', 'a list of two';
is list( 0, undef )->show, 'List[]', 'the empty list';
is list( 1, undef, 'Int', 'Str' )->show, 'List[Int, Str?]', 'the second may be absent';
is list( 0, 'Str', 'Str' )->show, 'List[Str...]', 'a position like the rest is left out';
is list( 1, undef, 'Int' )->join( list( 2, undef, 'Str', 'ArrayRef' ) )->show, 'List[Str, ArrayRef?]', 'a join goes by position';
is list( 0, 'Int' )->join( list( 2, undef, 'Str', 'ArrayRef' ) )->show, 'List[Str?, ArrayRef | Int?, Int...]', 'a rest joins the positions of the other';
is list( 1, undef, 'Int' )->append( list( 1, undef, 'Str' ) )->show, 'List[Int, Str]', 'one list after another';
is list( 0, undef, 'Int' )->append( list( 1, undef, 'ArrayRef' ) )->show, 'List[ArrayRef | Int, ArrayRef?]', 'each length of the first';
is list( 0, 'HashRef', 'ArrayRef' )->append( list( 1, undef, 'Str' ) )->show, 'List[ArrayRef | Str?, HashRef | Str...]', 'after a rest';
is list( 9, undef, ('Int') x 8, 'Str' )->show, 'List[' . 'Int, ' x 8 . 'Str...]', 'a ninth position goes to the rest';

is list( 1, undef, 'Int', 'Str' )->at(1)->show, 'Str | Undef', 'a position that may be absent gives undef too';
is list( 1, undef, 'Int' )->at(1)->show, 'Undef', 'past the end is undef';
is list( 1, 'Str', 'Int' )->at(5)->show, 'Str | Undef', 'in the rest';
is list( 2, undef, 'Int', 'Str' )->last->show, 'Str', 'the last value';
is list( 0, undef, 'Int', 'Str' )->last->show, 'Str | Undef', 'the last value, or undef for none';
is list( 1, 'ArrayRef', 'Int' )->last->show, 'ArrayRef | Int', 'the last value may be in the rest';
is list( 1, 'ArrayRef', 'Int' )->any->show, 'ArrayRef | Int', 'any value';

done_testing;
