# ABOUTME: Tests that each argument of a call is held to what the operators of the sub ask of that parameter.
# ABOUTME: A wrong one is said at the call, and not again in the sub.
use v5.44;
use Test2::V0;
use lib 't/lib';
use Run;

# The findings of a program, one in a line.
sub said ($code) { return join "\n", ( run_perl( "use v5.44;\n$code", '-c', '-MDevel::Rhei' ) )[1] =~ /^((?:certain|possible): .*)$/mg }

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

# What the sub does with the argument first counts, however it does it.
finds "$_\nf(my \$v = undef);", '', "nothing is wrong: $_" for
    'sub f { $_[0] = 1; return $_[0] + 1 }', 'sub f { ($_[0]) = (1); return $_[0] + 1 }', 'sub f { $_[0] //= 1; return $_[0] + 1 }', 'sub f { local $_[0] = 1; return $_[0] + 1 }',
    'sub f { my $i = 0; $_[$i] = 1; return $_[0] + 1 }', 'sub f { @_ = (1); return $_[0] + 1 }', 'sub f { @_ = (1); my ($n) = @_; return $n + 1 }', 'sub f { undef @_; @_ = 3; my $n = shift; return $n + 1 }',
    'sub f { my $r = \@_; $r->[0] = 1; return $_[0] + 1 }', 'sub f { my $r = \$_[0]; $$r = 1; return $_[0] + 1 }', 'sub f { my @a = \(@_); ${$a[0]} = 1; return $_[0] + 1 }',
    'sub f ($n, $m = ($n = 1)) { return $n + 1 }', 'sub f ($n, $m //= $n++) { return $n + 1 }', 'sub g { $_[0] = 1 } sub f ($n, $m = g($n)) { return $n + 1 }',
    'sub f { $_ = 1 for @_; return $_[0] + 1 }', 'sub g { $_[0] = 1 } sub f { &g; return $_[0] + 1 }', 'sub g { $_[0] = 1 } sub f { g(@_); return $_[0] + 1 }', 'sub f { unshift @_, 2; return $_[0] + 1 }',
    'sub f { @_[0, 1] = (1, 2); return $_[0] + 1 }', 'sub f ($n) { for $n (1, 2) { my $z = $n + 1 } return }', 'sub f ($n) { my sub in { $n = 1 } in(); return $n + 1 }', 'sub f { while (my $n = shift) { $n + 1 } return }';
finds "my \$x; sub f { \$x = 1; return \$_[0] + 1 } f(\$x);", '', 'the argument is written by its own name';
finds "my \$x; sub f { \$_[1] = 1; return \$_[0] + 1 } f(\$x, \$x);", '', 'and as another argument';
finds "sub f (\$n) { $_ } f({}); f([1]);", '', "a test of the kind: $_" for
    'if (ref($n) ne "ARRAY") { return $n } return $n->[0]', 'return ref $n eq "HASH" ? $n->{a} : ref $n eq "ARRAY" ? $n->[0] : $n', '$n = [$n] unless ref $n eq "ARRAY"; return $n->[0]',
    'return 0 unless ref $n eq "ARRAY"; for my $k (@$n) { my $z = $k } return';

# The line names the operator that perl complains of.
finds "sub f (\$n) {\nmy \$z = \$n->{a}; return \$n->[0] }\neval { f({}) };", 'certain: argument 1 of f: Not an ARRAY reference at FILE line 3, called at FILE line 4.', 'a hash is good for the first';
finds "sub f (\$n) {\nreturn ref \$n eq 'ARRAY' ? \$n->[0] : ref \$n eq 'HASH' ? \$n->{a} : \$n + 1 }\nf([1]); f({ a => 1 });\nf('x');",
    'possible: argument 1 of f: Argument $n isn\'t numeric in addition (+) at FILE line 3, called at FILE line 5.', 'what gets to an operator, and no more';
finds "sub f (\$n) {\nif (\@ARGV) { return \$n + 1 }\nreturn \$n * 2 }\nf(undef);",
    "possible: argument 1 of f: Use of uninitialized value \$n in addition (+) at FILE line 3, called at FILE line 5.\npossible: argument 1 of f: Use of uninitialized value \$n in multiplication (*) at FILE line 4, called at FILE line 5.", 'two ways with an operator each';
finds "sub f (\$n) {\nreturn \$n + 1 +\n\$n * 2 }\nf(undef);", 'certain: argument 1 of f: Use of uninitialized value $n in addition (+) at FILE line 3, called at FILE line 5.', 'one certain line is enough';
like( said($_), qr/^possible: argument 1 of f/, "not certain: $_" ) for 'sub f ($n) { return $n + 1 } f(undef, @ARGV ? () : 1);', 'sub f ($n, $m) { return $n + 1 } f(undef, @ARGV);', 'sub f ($n, %h) { return $n + 1 } f(undef, 1, @ARGV);', 'sub f ($n, $m = @ARGV ? 1 : die("x")) { return $n + 1 } f(undef);';
like( said($_), qr/^possible: argument 2 of f/m, "not certain: $_" ) for 'sub f ($h, $n) { my $z = $h->{a}; return $n + 1 } f(@ARGV ? {} : 1, undef);';

like( said($_), qr/^certain: argument 1 of f/, "certain: $_" ) for 'our $z = "b"; sub f ($n) { $z = "$z a"; $z = 1; return $n + 1 } f(undef);', 'sub f ($n) { my %h = (a => 1); my $x = $h{a} . "b"; if ($x) { $x = 2 } return $n + 1 } f(undef);';

# What cannot be said at a call is said in the sub.
finds "use Mod::Calls; sub f (\$n) {\nreturn \$n + 1 } Mod::Calls::go();", 'certain: Use of uninitialized value $n in addition (+) at FILE line 3.', 'a module makes the call';
finds "sub f (\$n) {\n\$n = undef if !\@ARGV;\nreturn \$n + 1 } f(1); f(undef);", 'possible: Use of uninitialized value $n in addition (+) at FILE line 4.', 'the sub itself makes it wrong';
finds "sub f (\$n, \$d) { return f(\$n, \$d - 1) if \$d;\nreturn \$n + 1 }\nf(undef, 3);", 'possible: argument 1 of f: Use of uninitialized value $n in addition (+) at FILE line 3, called at FILE line 4.', 'a sub that calls itself: once';
finds "sub f { my \$s = shift; unshift \@_, 5; my (\$a1, \$b1) = \@_;\nreturn \$b1 + \$a1 }\nf(1, undef);", 'certain: Use of uninitialized value $b1 in addition (+) at FILE line 3.', 'the places in @_ move';
finds "sub f (\$n, \$d) {\nreturn \$d ? g(\$n, \$d - 1) : \$n + 1 }\nsub g (\$m, \$d) {\nreturn \$d ? f(\$m, \$d - 1) : \$m . 'a' }\ng(undef, 0);",
    "possible: argument 1 of g: Use of uninitialized value \$n in addition (+) at FILE line 3, called at FILE line 6.\npossible: argument 1 of g: Use of uninitialized value \$m in concatenation (.) or string at FILE line 5, called at FILE line 6.", 'subs that call each other';
finds "sub f (\$n) { return \$n + 1 } f($_);", '', "a number in a string: $_" for q{'1.50'}, q{'007'}, q{'1e3'}, q{' 12 '}, qq{"12\\n"}, q{'0 but true'}, q{sprintf('%d', $ARGV[0])}, q{'1' . @ARGV}, q{time . ''}, q{"$$"}, q{$ARGV[0]}, q{$ENV{X}};
finds "sub f (\$n) { return \$n + 1 } if (\"\@ARGV\" =~ /(?<n>\\d+)/a) { f(\$1); f(\$+{n}) }", '', 'digits with a name';
like said("use Mod::Calls; Mod::Calls::quiet(undef);\nMod::Calls::loud(undef);"), qr/^certain: argument 1 of loud: Use of uninitialized value \$_\[0\] in addition \(\+\) at \S+Calls.pm line 8, called at FILE line 3\.$/, 'warnings are off in a sub of a module';
{
    my $subs = join "\n", map { my $m = $_ + 1; "sub f$_ (\$n) { return \@ARGV ? f$m(\$n) : f$m(\$n) }" } 1 .. 30;
    my $start = time;
    like( said("$subs\nsub f31 (\$n) { return \$n + 1 } f1(undef);"), qr/argument 1 of f1: Use of/, 'a long row of subs' );
    ok( time - $start < 20, 'does not take long' );
}

# From a second review.
finds "sub g (\$k) {\nreturn \$k + 1 }\nsub f (\$n) { my \$x = g(\$n);\nmy \$y = g(\$n); return \$x + \$y }\nf(undef);", 'certain: argument 1 of f: Use of uninitialized value $k in addition (+) at FILE line 3, called at FILE line 6.', 'two calls with one argument';
finds "sub num (\$x) {\nreturn \$x + 1 }\nsub g (\$w) { return num(\$w) }\ng('wide');\ng(1); g('5'); g(2.5);", q{certain: argument 1 of g: Argument $x isn't numeric in addition (+) at FILE line 3, called at FILE line 5.} =~ s/certain/possible/r, 'only the call that brings it, two calls away';
finds "sub h (\$x) {\nreturn \$x->[0] }\nsub g (\$w) { return h(\$w) }\neval { g({}) };\ng([1]);", 'possible: argument 1 of g: Not an ARRAY reference at FILE line 3, called at FILE line 5.', 'and the kind of reference';
finds "sub f (\$n, \$d) {\nreturn \$n + 1 if !\$d; return f(\$n, \$d - 1) }\nf(undef, 1);\nf(1, 1);", 'possible: argument 1 of f: Use of uninitialized value $n in addition (+) at FILE line 3, called at FILE line 4.', 'a sub that calls itself, with a good call too';
finds "sub f (\$n) {\nreturn \$n + 1 }\nf(undef);\n" . join( ' ', map { "f($_);" } 2 .. 43 ), 'certain: argument 1 of f: Use of uninitialized value $n in addition (+) at FILE line 3, called at FILE line 4.', 'many calls';
{
    my $all = said( join '', map { my $n = $_; "sub f$n (\$n, \$d) { return \$n + 1 if !\$d; " . join( ' ', map { "f$_(\$n, \$d - 1);" } 1 .. 6 ) . " return }\n" } 1 .. 6 ) . "f1(undef, 2);";
    ok( ( () = $all =~ /\n/g ) < 7, 'subs that all call each other' );
}
like( said($_), qr/^possible: argument 1 of f/m, "a warning may end it: $_" ) for q{use warnings FATAL => 'all'; sub f ($n) { my $z = join('', @ARGV) + 1; return $n + 1 } f(undef);}, q{$SIG{__WARN__} = sub { die @_ }; sub f ($n) { my $z = join('', @ARGV) + 1; return $n + 1 } f(undef);},
    q{use warnings FATAL => 'all'; sub f { my ($n, %h) = @_; return $n + 1 } f(undef, undef, 1);};
finds "sub f { state \$n = shift;\nreturn \$n + 1 } f(undef); f(1);", 'certain: Use of uninitialized value $n in addition (+) at FILE line 3.', 'a state variable';
{
    my $start = time;
    said( 'my $s = "' . 'a' x 50 . '"; $s =~ s/' . 'a?' x 28 . '[bc]/x/ if @ARGV > 9;' );
    said( 'sub f ($n) { my $s; ' . '$s = $n + 1; ' x 3000 . '} ' . 'f("@ARGV"); ' x 38 );
    ok( time - $start < 20, 'a slow pattern, and a long sub' );
}
is( ( run_perl( 'my $s = "ab"; if (@ARGV > 9) { $s =~ s/\p{IsFoo}/x/ } sub IsFoo { print "RUNS\n"; return "61\n" }', '-c', '-MDevel::Rhei' ) )[0], '', 'a property that the program makes' );

# Who writes 0 + $x asks for the number.
finds 'my $s = @ARGV ? undef : "abc"; ' . $_ . ';', '', "$_ is asked for" for '$s + 0', '0 + $s', '$s - 0', '1 * $s', '$s * 1', '$s / 1', 'my $t = "" . $s', 'my $t = $s . ""', 'my $t = !!$s';
finds "my \$s = \"abc\";\n$_;", "certain: Argument \$s isn't numeric in " . ( /-/ ? 'subtraction (-)' : /\// ? 'division (/)' : 'addition (+)' ) . ' at FILE line 3.', "$_ is not" for '0 - $s', '1 / $s', '$s + 1', '$s += 0';
finds "my \$s;\nmy \$t = \"\$s\";", 'certain: Use of uninitialized value $s in string at FILE line 3.', 'a text in quotes is not';
finds "sub f (\$n) { return 0 + \$n } my \$m = f(undef); f([]);\n\$m * 2;", '', 'an argument for it';
like said(q{use warnings FATAL => 'all'; sub f ($n) { my $z = 0 + "@ARGV"; return $n + 1 } f(undef);}), qr/^possible: argument 1 of f/m, 'and it may still end the sub';

# A pattern that only a number matches.
finds 'my $s = @ARGV ? "12" : "abc"; if ($s =~ /' . $_ . ') { my $n = $s * 2 }', '', "$_ finds numbers" for '^\d+$/a', '^[0-9]+$/', '\A-?[0-9]{1,3}\z/', '^[-+]?\d+(?:\.\d+)?$/a', '^([0-9]+)$/', '^[0-9]+\.[0-9]+\Z/';
like said( 'my $s = @ARGV ? "12" : "abc"; if ($s =~ /' . $_ . ') { my $n = $s * 2 }' ), qr/^possible: Argument \$s isn't numeric/m, "$_ finds more" for '^\d+$/', '^[0-9]*$/', '^[0-9]+$/m', '[0-9]+$/', '^[0-9]+/', '^[0-9]+|x$/';

# A version is an object with operators of its own.
finds "print 1 if $_;", '', "$_ is no number" for '$^V < v5.13.5', 'v5.13.5 <= $^V', '$^V > "5.8.1"', '($^V <=> v5.8.0) > 0';
finds 'my $v = $^V; print 1 if $v > v5.8.0; print 2 if version->parse($ARGV[0] // 1) < v1.2.3;', '', 'nor what comes from it';
finds "my \$n = 5;\nprint 1 if \$n < v5.13.5;", "certain: Argument isn't numeric in numeric lt (<) at FILE line 3.", 'but a number is no version';

# The text of an interpolated here-document stands after a mark.
finds "my \$i = 'a'; my \$t = $_ <<\"X\"" . ( /printf/ ? ', "k"' : '' ) . ";\n\$i %s\nX\nprint \$t;", '', "$_ of a here-document" for 'sprintf', 'scalar', 'lc', 'length', 'ord', '"b" .', '"b" x length';
is_types "my \$t = scalar <<\"X\";\n\$0 b\nX\nPROBE(\$t);", { 5 => 'Str' }, 'and it is a string';

done_testing;
