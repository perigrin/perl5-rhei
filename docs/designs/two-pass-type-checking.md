---
date: 2026-12-31
state: proposed
covers:
  - Rhei.xs
---

# Design: two-pass type checking

**This is a proposal, and nothing of it is built.** It needs a decision record before any code. The part on the order of writes, and
the last two, on the first count and on what is open, were added after the design was written.

## It works for Rhei, and Rhei already has both hooks

The idea: look at each scope once, as perl finishes compiling it, and write down a short answer for it. Then go over the whole program once at the end. Rhei can do this because it already copies every sub at the first moment and does all its checking at the second. The new part is the short answer, which this doc calls a **summary**.

Today Rhei follows each call into the sub, carrying the state of the whole program with it. With summaries, a call reads what the sub does and moves on.

Three things to get right:

1. **Use the hook Rhei uses now, `PL_peepp`.** The recursive one, `rpeep`, fires for each branch inside a sub, so it never sees a finished scope.
1. **A summary has to list everything it depends on.** The one serious fault that version 5's review found came from missing that: what a handler in `%SIG` or a `DESTROY` writes.
1. **Keep today's call-following as the way out.** Some calls can't be answered by a summary, and following those is safer than guessing.

It is written against version 5, at `43e7536`.

## Version 5 is already part of the way there

|  | Version 5 today | This design |
|---|---|---|
| In the hook | Copies the ops | Copies the ops. The summary is made from that copy |
| At the end | Reads the main program and follows each call, with that call's arguments and state | Fills what the summaries still wait for, then lists the findings |
| A sub called often | After 40 calls, or 12 in a large program, all its calls share one reading | One summary from the start |
| When it's read again | When its input grew, a callee gave more, or a handler did more | Only while its own recursive group settles |
| What a reading keeps | What it returned, what it wrote, which subs it entered, whether it may die | The same, plus what it read and what it waits for |

So the shared reading (`struct run` in `Rhei.xs`) is already half a summary. The difference is its input. Today that's one state joined from every caller. A summary leaves the input open, as named holes, so it never has to be read again because one more caller turned up.

### What it should fix

Version 5 reads 195 of the 220 Chalk files. 19 of the other 25 stop on size: 8 at the work limit, 6 on memory and 5 on time.

Measurements say most of the cost was copies of the same state. They also say those 19 don't share one cause:

- **Copies of the state tree,** in files such as `WireAliases` and `Builder/Calls`. This design goes straight at those, because a call no longer hands the state over.
- **Very large sets of possible values,** as in `LLVM/Node`. Summaries alone don't fix this. It needs a limit on how many separate things one hole can hold before they become "any object of this class".

The other six stop on names made at run time, or on an operation without a rule. This design doesn't change those.

## Pass one: from the peephole hook, once for each scope

Perl has two hooks here. Both were logged on perl 5.38 with a small program, so check this once on 5.44.

|  | `PL_peepp` | `PL_rpeepp` |
|---|---|---|
| Called | Once for each sub, file and main program | Again for each branch and loop inside a sub |
| What it's handed | The start of a complete scope | A piece of one, half optimised |
| `multideref`, `padrange`, `aelemfast` | Not made yet | Already made in earlier branches |

Even at `PL_peepp` some work is done: constants are folded, branches that can't run are gone, and a chain of string joins is already one `multiconcat`.

### What is known at that moment

| Scope | When the hook is called | What isn't known yet |
|---|---|---|
| A named sub | At its closing brace | Any sub further down the file |
| A closure | Before the sub around it | What its captures hold |
| A `BEGIN` block or `use` | Just before it runs, and it runs at once. All of a module's subs come through before the next line | Nothing: what it did is real values in memory by the end |
| A method in a `class` | At its closing brace | Fields and methods further down |
| A string `eval` or `require` in a `BEGIN` | While that block runs | Nothing more than for a module |
| The main program | After every sub, and before any `UNITCHECK`, `CHECK` or `INIT` block | Only code that loads at run time |

Three rules follow.

- **Name the callee, don't bind it.** A later `BEGIN` can replace a sub that was already compiled. Perl calls the new one (checked). So the summary says "calls `main::g`", and pass two looks up which sub that is.
- **Leave calls to later subs open.** So are recursive groups, class fields, `@ISA` and overloading. Pass two settles them, when everything is there.
- **Make the summary when it's first needed.** A single `use` can bring in dozens of subs that the program never calls. The hook should only copy, as now. The answer is the same and most of the work never happens.

### How a sub is read

Once, forwards, with today's rules for each op. Parameters, captures and package variables start as holes. A loop is read again until its variables stop growing, as now.

Keep a table of the last write to each variable and element while going forwards. Rhei's state tree does this job today, and inside one sub it can stay as it is.

## What a summary holds

```perl
our $rate = 2;
sub half  ($n)     { return $n / 2 }
sub label ($h, $k) { $h->{seen}++; return "$k: $h->{$k}" }
sub cost  ($n)     { return $n * $rate }
```

| Part | `half` | `label` | `cost` |
|---|---|---|---|
| **Wants** of each argument | 1: a number, always | 1: a hash; 2: nothing special | 1: a number, always |
| **Gives**, for each context | Num | Str | Num |
| **Touches** | nothing | reads any key of argument 1, writes its `seen` | reads `$main::rate` |
| **Lets out** | nothing | nothing | nothing |
| **Waits for** | argument 1 | argument 1 and what it leads to, argument 2 | argument 1, and `$main::rate` on entry |

A hole read before it's filled means "anything", never "nothing". In Rhei's rules an empty type means that the program never gets there, so an empty hole would hide findings.

### Writes keep their order

**A summary keeps the writes to package variables and fields in order, as a list. It does not join them.** Pass two goes through the list in that order. So
after `$x = undef; $x = 5; f()`, the sub `f` gets 5 for `$x`, and not "undef or 5". This was decided after the design was written.

The order alone is not enough to be right. The list also needs:

- **Whether each write always happens.** After `if (...) { $x = undef } else { $x = 5 }` the last write in the list is 5, and `$x` may be undef. A write that
  may not happen adds to what was there. Only one that always happens, to one known thing, replaces it. The writes of a loop may come again.
- **The calls, at their place between the writes.** A sub that is called there sees what was written before, and its own writes come before the next one.
- **The places where the sub may die.** An `eval` outside of it sees only the writes up to there.

What has no order is still joined: what handlers and `DESTROY` write, and what code that nobody can see may run at any time.

### A checker needs more than a compiler does

For a compiler, too wide a type only costs speed. For Rhei it's a false line, or a fault it misses. So a summary also keeps:

- **Where a bad value came from.** Rhei says "possible" only about values that the program itself makes.
- **Whether the sub always reaches the operator.** That separates "certain" from "possible".
- **The operator and its line,** so a finding can still say "argument 1 of half ... called at line 7".
- **An answer for each kind of caller.** `half(8)` is fine and `half('eight')` isn't. Run the caller's argument types through the few open steps and remember the result. After some number of different answers, join them. That number has to be tuned, as 40 and 12 were.

**"Wants" must come from the full reading of the sub.** Decision 0004 records that working it out from the ops alone gave wrong lines, because that ignored writes and tests.

### Everything a summary depends on

If one of these changes, what was worked out from it has to be worked out again:

- the subs it names, and any glob assigned to one of those names
- its holes: arguments, captures, package variables, fields, and what they lead to
- the context: void, scalar, list, or a call that may write to the result
- `@ISA`, and whether a class overloads anything
- what signal handlers and `DESTROY` may write, and whether a handler may die
- in a file that is read later, the package it's compiled in

Version 5 keeps counters for some of these (`read_at`, `got_at`, `gave_at`, `news_at`). The list belongs in one place in the code, next to the summary.

## Pass two: over everything, once compiling is done

Rhei checks when the main program reaches the hook, just before `CHECK`. Keep that moment. The program's own `CHECK` blocks haven't run yet, so they can be read as code, as now. Rhei's own `CHECK` block stays for a file that has nothing but subs.

1. **Settle the program-wide facts.** Which handlers and `DESTROY` subs exist, what is tied or overloaded, what each `@ISA` holds, and which globs are assigned to.
1. **Bind the names.** Find the sub, or subs, behind each call. A method of an unknown class may be any method of that name.
1. **Finish recursive groups.** Subs that call each other go round among themselves until nothing grows.
1. **Fill the holes.** Start from what is in perl's memory, then go through the writes and calls of each summary in their order, until nothing grows. What a sub finds in a package variable or a field when it starts is what is there at its calls, and not every write of the program. This still goes round more than once, but over holes and not over the program.
1. **List the findings,** from each summary's wants against what its callers give.

### Code that isn't there yet

| Code | Version 5 | This design |
|---|---|---|
| `require` or `do` of a file with a known name, with `-c` | Compiles the file without running it, and reads it | The same. Its subs come through the hook, and steps 1 to 4 go on until no new file turns up |
| The same without `-c`, or with a name Rhei can't work out | "types not checked", with the line | The same |
| String `eval` at run time | "types not checked", with the line | The same |
| A call that only `AUTOLOAD` can answer | "types not checked" | The same |

String `eval` and `AUTOLOAD` are out of scope for now. Rhei should go on refusing them by name. In version 4's report, string `eval` was the first thing that stopped 163 of 562 unread core modules, so this design won't make those readable.

## Hard cases

| Case | What to do |
|---|---|
| `f(\%a, \%a)`: two arguments lead to the same thing | A write through one changes what the other reads. If a caller's arguments may overlap, don't use the summary for that call: follow it |
| Deep access, `$h->{a}{b}{c}` | Name what an argument leads to by its path, to a fixed depth, with one name for the rest |
| A sub that calls what it's given, `$cb->($x)` | The summary says "calls argument 1 with ...". The caller fills it in. If too much hangs on it, follow the call |
| `$_[0] = ...` | "Writes argument 1". The caller's variable gets it |
| `local $x` | Subs called in between see the new value, so `$x` on their entry joins both |
| A closure that escapes | Each captured variable that anyone writes is a hole that joins every write. A test on it holds until the next call that may run a writer |
| A closure that doesn't escape | The sub around it fills its captures |
| `*name = sub {...}` at compile time | It has happened by pass two, so the new sub is simply there |
| The same at run time | The name may be any sub that was ever given to it, as now |
| Handlers and `DESTROY` | May run after any op. What they write joins those places for the whole program, as in decision 0004 |
| Plain or blessed | "Unblessed" is one of the possible classes, not an empty list. Otherwise "a plain array or a `Foo`" can't be told from "a `Foo`". `bless` changes the thing itself, so every reference to it sees the new class |

**The first row matters most.** Today's reading gets it right, because it works on real cells. A summary made without the caller can't know.

## What stays and what changes

Most of `Rhei.xs` is rules for perl's ops, and those stay. The change is in the parts on calls and on the whole program, about 1,700 and 2,700 of its 21,451 lines, and not all of either.

| Decision in the repo | Under this design |
|---|---|
| 0001: infer from the optree, copy before the peephole pass, give up out loud, all in C | Kept. "Analyse once" becomes two passes |
| 0002: works like `perl -c`, three answers | Kept |
| 0003, point 4: a call is followed into the sub | **Replaced** by the summary. Following stays as the way out |
| 0004: handlers, files, globs | Kept |
| 0005: a sub gets what it can reach, and its result is its summary | **Taken further.** The input is left open, and isn't one state joined from all callers |

This needs a new decision record in the repo before any code.

## Stages that can each be tested

Version 5 is the yardstick throughout. Each stage leaves Rhei working.

| Stage | Work | Passes when |
|---|---|---|
| 0. Count | On Chalk's 220 files: how often each sub is read today, and how many subs could be answered by a summary | You know what share of the time goes on re-reading. This is done: see the end |
| 1. Summaries on the side | Make them for subs that call nothing. Don't use them | Whatever a followed call gives is inside what the summary says for the same arguments |
| 2. Use them | Calls of those subs read the summary | Same findings on the real programs, and no Chalk file lost |
| 3. The climb | Subs that call subs, recursive groups, closures, methods | The same |
| 4. Holes | Package variables, fields and elements filled across the program. Calls are followed only as the way out | More than 195 of 220 Chalk files are read |
| 5. Tidy | Drop the 40 and 12 rule if little still needs it | The same, in less code |

### How to know it's right

- **All 1,953 tests, and the real programs with their known findings.** Any line that changes is looked at against real perl.
- **A build that answers every call from a summary,** and one that follows every call. Where they differ, one of them is wrong. The present build that shares every call has already caught faults this way.
- **Don't lean on random programs.** About 12,000 of them missed version 5's one serious fault. A reviewer found it by reading.
- **Tests written for each line of the list of dependencies above.** That's where the risk is.

## What the first count said

Stage 0 was run on the 19 files of Chalk that stop on size, with a build that charges each moment to one activity. Only one of the 19,
`DefinedOrFold`, gets through its main program once, so this is the work up to where each one stops.

| Activity | Share of the time | In this design |
|---|---|---|
| Passing the state into and out of calls | 59% | gone |
| Reading a sub again | 28% | gone |
| The arguments and variables of a call | 6% | mostly gone |
| Recursive subs that settle | 2% | stays |
| Reading a sub for the first time | 3% | stays |
| The rest | 2-3% | stays |

If each sub was read once, at its dearest reading, about 17% of the time would be left. That is at best 6 times faster, and the cost of making summaries
and filling holes comes on top.

A call is harder to answer from a summary if it writes to something that two ways lead to, or if its sub tests its argument or calls a method on it:

| Files | Calls that are harder |
|---|---|
| `LLVM`, `LLVM/Builder`, `LLVM/Lower`, `LLVM/Node`, `DefinedOrFold`, `NodeFactory` | 3-9% |
| `WireAliases`, `WireReads`, `WireCheck`, `Earley`, `Regex/Graph`, `Ownership`, `Perl/Actions`, `BNF/Actions` | 17-58% |
| `Calls`, `Control`, `Regex`, `Values` and `Variables` in `LLVM/Builder/` | 85-100% |

The count is information. It does not decide by itself whether this is built. The calls were sampled, and it was not checked whether what was written is read
again by the other way.

## What is still open

(The order of writes was open too. It is decided now: see "Writes keep their order".)

[Decision 0006](../decisions/0006-read-each-sub-once-and-fill-in-the-rest.md) proposes an answer to each of these.

1. **Stage 4 must also give the same findings on the real programs,** and not only read more files.
2. **Two arguments are not the only way to one thing.** An argument may lead to what the sub also reaches as a package variable, a capture or a field, as in
   `f(\$main::x)`. The same rule must hold for any two holes. In the hardest files above, 38-87% of the calls write to such a thing, and to follow all of
   them would lose most of the gain there.
3. **The "few open steps" may be most of a sub,** after a test such as `defined $n` or `ref $x`, or a method call on an argument.
4. **When part of a program can't be read, does Rhei show what it is sure of?** Today it does not. Keep that rule at least until stage 4 works.
