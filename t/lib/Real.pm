# ABOUTME: Gives a program a PROBE that prints the kinds of the values it gets.
# ABOUTME: For t/lib/Run.pm, which holds the types to them. A kind has its wider names after it.
package Real;
use v5.44;
use B ();
use builtin qw(is_bool created_as_number);
use Scalar::Util "looks_like_number";
no warnings 'experimental::builtin';

sub kind ($value) {
    local $SIG{__WARN__} = sub { };     # (-W)
    return 'Undef' if !defined $value;
    return $value ? 'True|Int|Num|Str' : 'False|DualVar' if is_bool($value);
    if ( defined reftype $value ) {     # (a class may be named 0)
        my ( $class, $type ) = ( blessed($value), reftype($value) );
        return ( $type eq 'HASH' ? 'Blessed[Ref[Hash]]|' : $type eq 'ARRAY' ? 'Blessed[Ref[Array]]|' : '' ) . 'Blessed[Ref]|Ref' if defined $class;
        return ( { ARRAY => 'ArrayRef', HASH => 'HashRef', CODE => 'CodeRef', GLOB => 'GlobRef' }->{$type} // 'ScalarRef' ) . '|Ref';
    }
    return 'Glob' if ref \$value eq 'GLOB';
    no warnings 'numeric';
    # a number and a text that are not the same one, as in $!. (A text that was read as a number has only its private flags, or the same one)
    my $flags = B::svref_2object( \$value )->FLAGS;
    if ( $flags & B::SVf_POK && $flags & ( B::SVf_IOK | B::SVf_NOK ) ) {
        my $text = "$value";
        return "DualVar" if !looks_like_number($text) || 0 + $value != 0 + $text && $value == $value;
    }
    return 'Str' if !created_as_number($value) && 0 + $value ne $value;
    return 'NaN|Str' if $value != $value;
    return 'Inf|Str' if abs($value) == 9**9**9;
    return int($value) == $value ? 'Int|Num|Str' : 'Num|Str';
}

# For xt/corpus.t: say each error, one that an eval catches too.
$SIG{__DIE__} = sub { print STDERR @_ } if $ENV{RHEI_SAY_ALL};

no strict 'refs';
*{'main::PROBE'} = sub { my $said = 'real ' . (caller)[2] . ': ' . join( ', ', map { kind($_) } @_ ) . "\n"; print STDERR $said; return };
*{"${_}::PROBE"} = \&main::PROBE for qw(C1 C2 C3 Pt Kid);    # the classes of xt/random.t
1;
