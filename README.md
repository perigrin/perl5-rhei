# Devel::Rhei

Finds the type of each variable in a Perl program before the program runs, and then each place where
perl makes a bad value because it converts one that does not fit.

    $ cat -n total.pl
         1  use v5.44;
         2  my $total;
         3  $total = 10 if @ARGV;
         4  say $total * 2;

    $ perl -c -MDevel::Rhei total.pl
    possible: Use of uninitialized value $total in multiplication (*) at total.pl line 4.

It is like `perl -c`, one level up. It reads the ops that perl compiled the program to, so it has no
parser of its own.

**This is a trial, and is not on CPAN.** It can read only simple programs: scalars, branches, loops, `eval`, and
subs without arguments. When it finds something that it has no rule for, it says so and gives no other
answer. Today that is what you get for most real programs. [The report](https://github.com/perigrin/perl5-rhei/blob/main/docs/reports/0001-trial.md) has the details.

## Try it

Needs perl 5.44 and a C compiler.

    perl Makefile.PL && make && make test
    perl -Mblib -c -MDevel::Rhei program.pl

| Answer | Meaning | Exit status |
|---|---|---|
| `program.pl types OK` | It read all of the program and found nothing | 0 |
| `certain: …` or `possible: …`, a line for each place | A bad conversion, always or on some ways through the program | 1 |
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
