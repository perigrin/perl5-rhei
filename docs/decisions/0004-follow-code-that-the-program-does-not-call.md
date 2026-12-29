---
state: accepted
date: 2026-12-29
covers:
  - Rhei.xs
---

# 0004: Follow code that the program does not call, load or name in its text

## Context

Version 2 reads 150 of the 756 core modules that compile. Most of the others stop at code that is there, but that no
call in the text of the program leads to: a block or a handler that perl runs, a file that is loaded when the program runs, a sub
or a variable that gets its name by an assignment to a glob. Decision 0003 follows calls. This one says where such code runs.

## Decision

1. **Blocks run where perl runs them.** `UNITCHECK`, `CHECK` and `INIT` blocks are read in that order before the main
   program, and what they leave is what it starts with.
2. **A handler may run after any operator.** That holds for a handler in `%SIG`, for a `DESTROY`, and for the `AUTOLOAD` that perl
   calls in its place. It is read from all that anything ever has, as a sub that nothing calls. What it writes joins
   the state after each operator that is read, from the start of the program on. Nothing that a test proved of
   such a place is kept. When a handler writes more than before, the program is read again.
   - A handler that may die can end any `eval`. A `DESTROY` cannot, as perl catches that.
   - An object that is destroyed is one that nothing else leads to. So what a `DESTROY` writes into the object itself joins the
     type of that place, but is no finding elsewhere.
   - A match that a handler may run counts as a write to the groups of that match, as it does for a call.
3. **A file with a known name is compiled, and not run.** Its text is read as a sub that `require` or `do` calls, once for
   `require`. Compiling it changes the program, as it makes subs and runs `use` lines. So without `-c` this is done in a child process,
   which gives the answer, and the program itself goes on as if nothing had been read. If the name is not known, or a hook in `@INC` may
   answer, the check stops. perl compiles the file in the package of the code that reads it, so the check does too; if two packages
   may read it and it uses that package, the check stops.
4. **A glob is a set of names.** `*x = \$y` leads the name `$x` to the cell of `$y`, as an alias does now. The sub of a
   glob is one more name of that kind, but only for globs that something assigns to. A method of that name may be each sub that was ever
   assigned to it. An lvalue sub gives the cells and not their values.
5. **A name made at run time is followed if each text it can be is known.** Else the check stops.
6. **What a sub needs of an argument is found from the sub alone**, before any type: what its operators read a parameter as,
   on every way through it. A call is then held to that, and the finding is at the call and not in the sub.
7. **What cannot be followed stops the check**, as before.

## What this costs

- A place that a handler writes is never narrower than what the handler gives it. It could be in simple cases: an object goes when the last
  reference to it does (`perlobj`, "Destructors"). But that needs counting references, and this does not. `perlobj` also says that a
  `DESTROY` can be called at any time, and that the order in the global destruction at the end is unpredictable. It promises no order for
  several objects that go together. So no answer depends on an order.
- A program with a handler is read at least twice.
- An argument that does not fit moves from a line in the sub to a line at the call, so some answers of version 2 change. The report
  lists them.

## Amended while it was built

- Point 3: without `-c`, such a file is not read at all. A child process would run the `BEGIN` blocks and `use` lines of the file before the
  program does, and what they do outside the process stays. The answer is then `types not checked`. With `-c`, a child process reads the program again
  each time that it finds a name for which perl must make a variable or a sub.
- Point 6: only a call by the name of the sub is held to what the sub needs. The arguments of the others are held to it in the sub, as before.
  So no test of version 2 had to change for this.
- What a sub needs is not worked out from its ops alone. The first build did that beside the reading of the program, and gave lines that were wrong:
  it did not know what the reading knows of writes and tests. Now each operator keeps what it got for each call, and a line at a call only moves
  a finding that is there. The ops are asked just one thing: does the sub always come to that operator? If not, the line says "possible".
- An operator with the value that changes nothing, as in `0 + $x`, is no finding: it only converts, and that is what the author wrote. perl still warns.

## Other ways that were weighed

- *Loading the file with `require` at check time* runs its code, which `perl -c` never does.
- *Counting references* to know when a `DESTROY` runs: a type would then depend on each temporary value of perl.
- *Reading a handler once for each operator* in the state of that moment: the work would be the product of both.

## Acceptance criteria

- The five stages of version 3 pass their cases, or the report says why one does not.
- No type is too narrow in random programs, 5,000 or more of them with the features of each stage.
- Without `-c`, a program runs as it does without the module.
