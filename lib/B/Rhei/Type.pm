# ABOUTME: A type is a set of members, such as Int and ArrayRef, and its values are those of all of them.
# ABOUTME: A join is the union. A type never changes: each method gives a new one.
use v5.44;
use experimental 'class';

class B::Rhei::Type {
    no warnings 'experimental::builtin';
    use builtin qw(is_bool created_as_number);

    # What each member is under. Scalar and Boolean are names for several members, and are none themselves.
    my %ABOVE = (
        True => [qw(Int Num Str)], Int => [qw(Num Str)], Num => ['Str'], Inf => ['Str'], NaN => ['Str'],
        False => ['DualVar'],
        map { $_ => ['Ref'] } qw(ArrayRef HashRef CodeRef),
    );
    my @SCALAR = qw(Undef Str DualVar Glob Ref);

    field $members :param;

    sub of ( $class, @names ) {
        my %has = map { $_ => 1 } map { $_ eq 'Scalar' ? @SCALAR : $_ } @names;
        for my $name ( keys %has ) {
            delete $has{$name} if grep { $has{$_} } ( $ABOVE{$name} // [] )->@*;
        }
        return $class->new( members => \%has );
    }

    # The type of a constant. A string is a number only if it is what perl prints for that number.
    sub of_literal ( $class, $value ) {
        return $class->of('Undef') if !defined $value;
        return $class->of( $value ? 'True' : 'False' ) if is_bool($value);
        no warnings 'numeric';
        my $number = 0 + $value;
        return $class->of('Str') if "$number" ne $value || $value eq '-0' || !created_as_number($value) && $value =~ /inf|nan/i;
        return $class->of( $number != $number ? 'NaN' : abs($number) == 9**9**9 ? 'Inf' : int($number) == $number ? 'Int' : 'Num' );
    }

    method names () { return sort keys %$members }
    method join (@others) { return __CLASS__->of( $self->names, map { $_->names } @others ) }
    method is_none () { return !%$members }
    method show () {
        return 'Scalar' if @SCALAR == grep { $members->{$_} } @SCALAR;
        return join( ' | ', $self->names ) || 'None';
    }

    # What is left of it where a test of the value holds, and where it fails. An object may overload the test,
    # but a program that makes objects has an op without a rule.
    method if_true ()  { return __CLASS__->of( grep { !/^(?:Undef|False)$/ } $self->names ) }
    method if_false () { return __CLASS__->of( grep { !/^(?:True|\w*Ref)$/ } $self->names ) }
}

1;
