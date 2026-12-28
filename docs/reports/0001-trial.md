---
date: 2026-12-28
covers:
  - Rhei.xs
  - xt/cases.t
---

# Report 0001: the trial

**The optree keeps enough for flow analysis of what the trial covers.** All 15 shared cases on paths pass, and
nothing that the analysis must have was missing. The open question is not the optree. It is how much of Perl still has no rule.

**It is not useful on real programs yet.** Of the 29 Perl scripts that come with perl 5.44, it can read none. Each gets
"types not checked", with the cause.

## What passes

| Check | Result |
|---|---|
| Shared cases on paths | 15 of 15 |
| All other shared cases | 41 pass, 385 are not checked, as they have something without a rule, 3 get a type that is right and wider than the case wants |
| Random programs, with each type held to the values perl has | more than 30,000 programs. A type was too narrow in some, for four different reasons; all are dealt with |
| `make test`, `make distcheck`, `make disttest` on perl 5.44.0 with threads | pass |

Two notes on how the cases are counted:

- A case may accept a wider type than perl can show. The module sometimes gives a narrower one, such as
  after a `local` ends. That passes only if it leaves out no value that perl has when the case runs.
- The three wider types are safe answers. They are not among the 15.

The random programs come from `xt/random.t`. They found faults that neither the cases nor the hand-written tests had.
The four reasons: `defer` when a sub dies; `exit` with a `defer` open; a variable that a list assignment sets
twice; and `defer` in a block without a scope, which is perl's own fault (below). A shared case that is not on paths gave
a fifth: a value that `local` hides before it is read.

Then an independent review tried to break the module by hand, with what the random programs do not have. It found 16 more faults. The worst:

- `my $y` was taken to clear what another sub had written to `$y`. It does not;
- `last`, `die` or `return` out of `for $x (…)` did not give `$x` its old value back;
- the second use of a word as a number was "certain", and perl warns only for the first;
- some lines were wrong after a nested block.

All are fixed, each with a test. **So expect more faults of
this kind.** They come from what perl does and hardly anyone writes down, not from the method.

## What the optree has lost

None of these stopped the analysis. The first is the one to know about.

### Code that perl removed

    if (0) { my $y; say $y + 1 }

The block is gone before the hook runs, so the answer is "types OK". The same is true of `if (DEBUG)` with a
false constant. "OK" is about this compile only.

### Sums and joins of constants

    my $x = "3" + "4";

Only `7` is left. perl does not fold a constant expression that warns, so a bad one stays: `"abc" + 1` is found.

### The names of constants

    use constant WIDTH => 5;
    say WIDTH * $n;

The op has the value 5 and no name. A message cannot say `WIDTH`.

### Exact lines

    say 1,
      2,
      $u + 1;

There is one line number for each statement, so this says line 3, where the statement starts according to perl. perl's own warning
has the same line, so the two agree. The module cannot do better without the source.

### How it was written

`unless` and `if (!…)`, or `while (1)` and `for (;;)`, are the same ops. This changes no type. Comments are gone, so types that a
person writes in a comment would have to come from the source.

### One join for several

`"a$x" . "b"` is one op before the peephole optimiser runs. It keeps each part, in order, so nothing is lost.

## Two faults in perl 5.44.0

The random programs found these. Neither needs this module. I have not looked for earlier reports of them.

**A `defer` block that runs late.** This prints "after" and then "defer":

    use v5.44; use feature 'defer'; no warnings;
    my $x = 1;
    if ($x) { defer { say "defer" } }
    say "after";

perl gives a block a scope of its own only if something in it needs one, and `defer` does not count as such. With a `my` in the
block, the order is right. The optree shows this, so the module says "types not checked".

**Memory that is used after it is freed.** This ends with a segmentation fault:

    use v5.44; use feature 'defer'; no warnings;
    my $calls = 0;
    sub f {
        return if $calls++ > 100;
        defer { for my $i (1) { eval { f() } } }
        die "x\n";
    }
    eval { f() };

`die` runs the `defer` blocks while it holds a pointer into perl's context stack. If a block needs a larger stack, the
stack moves. valgrind shows the read in `Perl_dounwind`. With a limit of 20 calls
in place of 100 there is no crash, and valgrind still shows the fault. With 10 there is none.

## What is possible next

In order of how many of the shared cases each one holds up. A case may need more than one.

| Next | Held up first by it | In the optree? |
|---|---|---|
| Arrays, hashes and their elements | 142 | Yes: constant keys and indexes are constants in the op |
| Objects: `bless`, `class`, methods | 62 | Partly: the name of a method is there, the class must be inferred |
| Signatures and `@_` | 56 | Yes: 5.44 has ops for the parameters and their defaults |
| `BEGIN` blocks and modules | 42 | The subs of a module can be read from memory if it is Perl. C code cannot |
| References to variables, closures that are called | 29 | Yes, but one unknown reference can write any variable that was given out |
| `defined`, `ref`, `length` and other functions | 29 | Yes, a rule for each |
| Regular expressions and `s///` | 11 | The op is there. Code in a pattern is there too |
| Other: `state`, `try`, a format and more | 14 | Yes, a rule for each |

I would take arrays and hashes first, then signatures. They hold up the most cases, and objects need both. For real
programs `BEGIN` blocks and modules come first: 23 of the 29 scripts stop there, before anything else is tried.

Not possible from the optree, whatever the effort:

- string `eval`, and names that are made at run time: the code does not exist yet;
- what a C function returns or changes, unless somebody writes it down;
- a tied variable, a signal handler or an overloaded operator from a module that cannot be read: any of them can run
  code at an ordinary read. The honest answer is a wide type or "not checked";
- blocks that perl removed, and types in comments (above).

## Known limits

- One op without a rule stops the whole program. "Possible" and "certain" need all of the writes to be known.
- `$x--` on a word gives -1 without a warning from perl. The module says nothing about it either.
- "Certain" means that the place goes wrong if the program comes to it, not that the program does.
- The cost grows with variables times branches, as each state has a slot for every variable. About 4,000 statements with a variable each is the
  most it reads. It then says that it takes too much memory. Nested `defer` blocks get there much earlier.
- A program that prints `%INC` sees `Devel/Rhei.pm` there. It sees no other module that it did not load.
- Code in a module that perl runs at any time (a handler, a tie, an `INIT` block) stops the check.
- A program with a `BEGIN` block of its own is not checked. This is what stops most of the 29 scripts.
- It is tied to perl 5.44. Another version may have other ops.

## Quantity of code

| Part | Lines |
|---|---|
| `Rhei.xs`, all of the module | 1964 |
| `lib/Devel/Rhei.pm` without its documentation | 17 |
| Tests in `t/` | 589 |
| Checks in `xt/` | 199 |

The first draft was in Perl with a hook in C. It was replaced, as the module was to be all C.

## Earlier work on CPAN

`B::TypeCheck` (in the `Devel-TypeCheck` distribution) also inferred types from the optree. It joined all uses of a variable to
one type for the whole program. This module gives one at each point, which is what Perl's reuse of variables needs.
