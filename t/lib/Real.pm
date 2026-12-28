# ABOUTME: Gives a program a PROBE that prints the kinds of the values it gets.
# ABOUTME: For t/lib/Run.pm, which holds the types to them. A kind has its wider names after it.
package Real;
use v5.44;
use builtin qw(is_bool created_as_number);
no warnings 'experimental::builtin';

sub kind ($value) {
    return 'Undef' if !defined $value;
    return $value ? 'True|Int|Num|Str' : 'False|DualVar' if is_bool($value);
    return { ARRAY => 'ArrayRef', HASH => 'HashRef', CODE => 'CodeRef' }->{ ref $value } . '|Ref' if ref $value;
    return 'Glob' if ref \$value eq 'GLOB';
    no warnings 'numeric';
    return 'Str' if !created_as_number($value) && 0 + $value ne $value;
    return 'NaN|Str' if $value != $value;
    return 'Inf|Str' if abs($value) == 9**9**9;
    return int($value) == $value ? 'Int|Num|Str' : 'Num|Str';
}

no strict 'refs';
*{'main::PROBE'} = sub { say STDERR 'real ', (caller)[2], ': ', join ', ', map { kind($_) } @_; return };
1;
