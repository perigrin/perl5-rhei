# ABOUTME: Tests that each argument of a call is held to what the operators of the sub ask of that parameter.
# ABOUTME: A wrong one is said at the call, and not again in the sub.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

my $wrong = 'certain: argument 1 of f: Reference $n used as a number in addition (+) at FILE line 3, called at FILE line 4.';
finds "sub f { my (\$n) = \@_;\nreturn \$n + 1 }\nf([]);",                    $wrong, 'a reference for a number';
finds "sub f (\$n) {\nreturn \$n + 1 }\nf([]);",                               $wrong, 'with a signature';
finds "sub f { my \$n = shift;\nreturn \$n + 1 }\nf([]);",                     $wrong, 'with shift';
finds "sub f { my \$m = shift; my \$n = shift;\nreturn \$n + 1 }\nf([], 2);",  '',     'only the argument that is used so';
finds "sub f {\nreturn \$_[0] + 1 }\nf([]);", $wrong =~ s/\$n/\$_[0]/r, 'an element of @_';
finds "sub f (\$n) {\nreturn \$n + 1 }\nf('abc');\nf(3);",
    'certain: argument 1 of f: Argument $n isn\'t numeric in addition (+) at FILE line 3, called at FILE line 4.', 'only the call that is wrong';
finds "sub f (\$n) {\nreturn \$n + 1 }\nf(\@ARGV ? 1 : undef);",
    'possible: argument 1 of f: Use of uninitialized value $n in addition (+) at FILE line 3, called at FILE line 4.', 'one of two values';
finds "sub f (\$n) {\nreturn 0 unless defined \$n; return \$n + 1 }\nf(undef); f(1);", '', 'a test lets an undef by';
finds "sub f (\$n) {\nif (ref \$n) { return \$n->[0] } return \$n + 1 }\nf([1]); f(1);", '', 'a test with ref lets both by';
finds "sub f (\$n //= 2) {\nreturn \$n + 1 }\nf(undef);", '', 'a default lets an undef by';
finds "sub f (\$n ||= 2) {\nreturn \$n + 1 }\nf(''); f(undef);", '', 'and one for what is false';
finds "sub f (\$n) {\nreturn 1 if \@ARGV; return \$n + 1 }\nf([]);", $wrong =~ s/certain/possible/r, 'not on every way';
finds "sub f (\$n) {\ndie if \@ARGV; return \$n + 1 }\nf([]);",      $wrong =~ s/certain/possible/r, 'not if the sub may end before';
finds "sub f (\$r, \$n) {\n\$\$r; return \$n + 1 }\nf(\@ARGV ? \\1 : 'a', []);", "possible: argument 1 of f: Can't use string (\"a\") as a SCALAR ref at FILE line 3, called at FILE line 4.\npossible: argument 2 of f: Reference \$n used as a number in addition (+) at FILE line 3, called at FILE line 4.", 'nor after a dereference that may die';
finds "sub f (\$n) {\nmy \$x = \@ARGV && \$n + 1; return \$n + 2 }\nf([]);", $wrong =~ s/certain/possible/r, 'the first operator that is wrong is not the same on every way';
finds "sub f (\$n) {\n\$n = 1; return \$n + 1 }\nf([]);", '', 'a parameter that is written before';
finds "sub g (\$m) { return f(\$m) }\nsub f (\$n) {\nreturn \$n + 1 }\ng([]);",
    'certain: argument 1 of g: Reference $n used as a number in addition (+) at FILE line 4, called at FILE line 5.',
    'a call hands on what it asks';
finds "sub f (\$h) {\nreturn \$h->{a} }\nf([]);", 'certain: argument 1 of f: Not a HASH reference at FILE line 3, called at FILE line 4.', 'a dereference';
finds "sub f (\$h) {\n\$h->{a} = 1; return }\nf(undef);", '', 'one that makes the hash';
finds "sub f (\$n) {\nreturn \$n + 1 }\n\"\@ARGV\" =~ /(.*)/; f(\$1);",
    'possible: argument 1 of f: Argument $n may be no number in addition (+) at FILE line 3, called at FILE line 4.', 'a string for a number';
finds "sub f (\$n) {\nreturn \$n + 1 }\n\"\@ARGV\" =~ /(\\d+)/a or exit; f(\$1);", '', 'a string of digits';
finds "use Scalar::Util 'looks_like_number'; sub f (\$n) {\nreturn \$n + 1 }\n\"\@ARGV\" =~ /(.*)/; my \$m = \$1; f(\$m) if looks_like_number(\$m);", '', 'a test before the call';
finds "sub f (\$n) {\nreturn \"a\$n\" }\nf([]);", 'certain: argument 1 of f: Reference $n used as a string in concatenation (.) or string at FILE line 3, called at FILE line 4.', 'a string';
finds "sub f (\$n) {\nreturn \$n + 1 }\nmy \$g = \\&f; \$g->([]);",
    'certain: Reference $n used as a number in addition (+) at FILE line 3.', 'a call by a reference is said in the sub';
finds "sub f (\$n) {\nreturn \$n + 1 } sub g (\$m) { return f(\$m) }", '', 'a sub that nothing calls gives what is asked';
gives_up "sub f (\$n) { return \$n + 1 } f([]);\ntie my \$t, 'T';", 'no rule for tie at FILE line 3', 'a program with a cause gets no such line';

done_testing;
