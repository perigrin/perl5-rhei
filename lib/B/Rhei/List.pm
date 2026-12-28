# ABOUTME: The type of a list: a type to each position, how many positions are always there, and a rest.
# ABOUTME: A list never changes: each method gives a new one.
use v5.44;
use experimental 'class';

class B::Rhei::List {
    use B::Rhei::Type;
    use List::Util qw(max min);

    my $MOST = 8;    # positions that are kept; later ones go to the rest

    field $at     :param;                    # the type of each position
    field $always :param :reader;            # so many of them are always there
    field $rest   :param :reader = undef;    # what may come after them, or undef if nothing does

    ADJUST {
        if ( @$at > $MOST ) {
            my @more = @$at[ $MOST .. $#$at ];
            $rest   = none()->join( @more, $rest // () );
            $at     = [ @$at[ 0 .. $MOST - 1 ] ];
            $always = min( $always, $MOST );
        }
    }

    sub none () { return B::Rhei::Type->of }
    sub of ( $class, @types ) { return $class->new( at => \@types, always => scalar @types ) }

    method join ($that) {
        my $last = max( scalar @$at, scalar( () = $that->positions ) ) - 1;
        my @rest = grep { defined } $rest, $that->rest;
        return __CLASS__->new(
            at     => [ map { $self->position($_)->join( $that->position($_) ) } 0 .. $last ],
            always => min( $always, $that->always ),
            rest   => @rest ? none()->join(@rest) : undef,
        );
    }

    # This list with $that one after it. Each length that this one may have moves $that one.
    method append ($that) {
        if ($rest) {
            my $any = $that->any;
            return __CLASS__->new(
                at     => [ map { $_ < $always ? $at->[$_] : $at->[$_]->join($any) } 0 .. $#$at ],
                always => $always,
                rest   => $rest->join($any),
            );
        }
        my $all;
        for my $length ( $always .. @$at ) {
            my $one = __CLASS__->new(
                at     => [ @$at[ 0 .. $length - 1 ], $that->positions ],
                always => $length + $that->always,
                rest   => $that->rest,
            );
            $all = $all ? $all->join($one) : $one;
        }
        return $all;
    }

    method positions ()  { return @$at }
    method position ($i) { return $at->[$i] // $rest // none() }
    method any ()        { return none()->join( @$at, $rest // () ) }

    # What reading position $i gives.
    method at ($i) { return $i < $always ? $at->[$i] : $self->position($i)->join( B::Rhei::Type->of('Undef') ) }

    # What the list gives where one value is wanted: its last.
    method last () {
        my $from = max( $always - 1, 0 );
        my $last = none()->join( @$at[ $from .. $#$at ], $rest // () );
        return $always ? $last : $last->join( B::Rhei::Type->of('Undef') );
    }

    method show () {
        my @show = map { $at->[$_]->show . ( $_ < $always ? '' : '?' ) } 0 .. $#$at;
        if ($rest) {
            my $like = $rest->show . '?';
            pop @show while @show && $show[-1] eq $like;
            push @show, $rest->show . '...';
        }
        return 'List[' . CORE::join( ', ', @show ) . ']';
    }
}

1;
