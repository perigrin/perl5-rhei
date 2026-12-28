# B::Rhei

**Coming soon.** This is a trial, and is not on CPAN yet.

Finds the type of each variable in a Perl program, at each point of the program, before it runs.
It reads perl's own optree, so it needs no parser.

The trial answers one question: does the optree keep enough detail for flow analysis?
It reports types only where you ask for them, and does not report errors yet.

## Try it

    perl Makefile.PL && make && make test
    perl -Mblib -MO=Rhei,PROBE program.pl

`PROBE` is the name of any function your program calls. For each call, `B::Rhei` prints
the types its arguments have there. `-MO=Rhei` compiles the program and does not run it.
`-MB::Rhei=PROBE` prints the same, and then runs the program.

Both run the program's `BEGIN` blocks and `use` lines, as `perl -c` does.
**Do not use it on code you do not trust.**

## The name

*Rhei* (ῥεῖ, said like "ray") is Greek for "it flows". It comes from *panta rhei*, "everything flows",
the saying that sums up the philosophy of Heraclitus: you cannot step into the same river twice.

A Perl variable is such a river. It may hold a number on one line and an array reference on the
next, so asking for *the* type of `$x` has no good answer. `B::Rhei` follows the flow of the program, and
gives `$x` a type at each point instead.

The `B::` is where perl keeps the modules that read a compiled program.

## Licence

The same terms as Perl 5 itself.
