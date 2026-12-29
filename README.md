# Devel::Rhei

Finds the type of each variable in a Perl program before the program runs, and then each place where
perl makes a bad value because it converts one that does not fit.

    $ cat -n people.pl
         1  use v5.44;
         2  use List::Util qw(max);
         3
         4  my %age = ( ada => 36, alan => 'unknown' );
         5
         6  sub oldest (%of) {
         7      return max( values %of );
         8  }
         9  say "The oldest is ", oldest(%age);
        10  say "Grace is $age{grace}";

    $ perl -c -MDevel::Rhei people.pl
    possible: Argument isn't numeric in subroutine entry at people.pl line 7.
    certain: Use of uninitialized value $age{"grace"} in concatenation (.) or string at people.pl line 10.

Both are true: run it, and perl gives the first warning and the second.

It is like `perl -c`, one level up. It reads the ops that perl compiled the program to, so it has no
parser of its own.

**This is version 3, and it is not on CPAN.** It reads what real programs are made of: arrays, hashes, references, closures,
signatures and `@_`, objects (`bless` and `class`), patterns, globs, handlers in `%SIG`, the subs of modules, and the files that a
program loads while it runs. **It still cannot read most large programs.**
When it finds something that it has no rule for, it says what and where, and gives no other answer. It reads 182 of perl's own 756 core
modules that compile, and one of the 29 scripts that come with perl. [The report](https://github.com/perigrin/perl5-rhei/blob/main/docs/reports/0003-version-3.md)
has the causes for each of the others.

## Try it

Needs perl 5.44 and a C compiler.

    perl Makefile.PL && make && make test
    perl -Mblib -c -MDevel::Rhei program.pl

| Answer | Meaning | Exit status |
|---|---|---|
| `program.pl types OK` | It read all of the program and found nothing | 0 |
| `certain: …` or `possible: …`, a line for each place | A bad conversion or a call that dies, always or on some ways through the program | 1 |
| `program.pl types not checked: …` | The cause, and its line | 2 |

`-MDevel::Rhei=PROBE` also prints the types that the arguments of each call of `PROBE(…)` have there.
`perldoc lib/Devel/Rhei.pm` has the rest.

Like `perl -c`, it runs the `BEGIN` blocks and `use` lines of the program.
**Do not use it on code you do not trust.**

## The name

*Rhei* (ῥεῖ, said like "ray") is Greek for "it flows". It comes from *panta rhei*, "everything flows",
the saying that sums up the philosophy of Heraclitus: you cannot step into the same river twice.

A Perl variable is such a river. It may hold a number on one line and an array reference on the
next, so asking for *the* type of `$x` has no good answer. `Devel::Rhei` follows the flow of the program, and
gives `$x` a type at each point instead.

`Devel::` is where CPAN keeps the tools that you use on a program while you write it.

## Licence

The same terms as Perl 5 itself.
