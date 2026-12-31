---
state: accepted
date: 2026-12-31
covers:
  - Rhei.xs
---

# 0006: Read each sub once for each pattern of its calls, and fill in the rest at the end

## Context

Version 5 follows a call into the sub, with the arguments and the state of that call ([0003](0003-follow-values-and-calls.md), point 4). It reads 195 of the 220
files of Chalk's source; 19 stop at a limit of time or memory. In those 19, 59% of the time passes the state into and out of calls, and 28% reads a sub again.
[Report 0005](../reports/0005-version-5.md) and [the count](../../scripts/count/README.md) have the numbers.

[The design for two passes](../designs/two-pass-type-checking.md) proposes the way out. It left four questions open. This decision answers them. Where the two
differ, this one holds.

## Decision

1. **Two passes.** The first makes a summary of each sub from the copy of its ops, when it is first needed. What the sub gets from outside is a hole with a name: an
   argument, a capture, a package variable, a field, and what they lead to. The second runs where the check runs now. It settles what holds for the whole program,
   binds the names of subs, fills the holes, and lists the findings. A hole that is not filled means "anything".

   *Changed on 2026-12-31, after the count of stage 1:* **a summary keeps the types that came in.** It has what the sub read, with its types and constants, what
   it wrote, and what it gave. Only the things themselves are holes: the summary names them by the way that leads there, so that it also holds for other things.
   A call that finds the same in all that the sub read gets the same answer as if it was followed. The rules for the ops stay as they are. Types are left open only
   if stage 3 shows that subs which call subs need too many summaries.
2. **A summary keeps its writes to package variables and fields in order, and does not join them.** With each write goes whether it always happens; the calls and the
   places where the sub may die stand between them. The caller of a sub gets only what is left of the list at the end.
3. **A summary is for one pattern of calls, and not for all calls.** The pattern says
   - which of the holes lead to the same thing, for any two holes: two arguments, or an argument and a package variable, a capture or a field;
   - how the tests on its arguments come out, such as `defined $n` and `ref $x`, where the types of the caller decide that;
   - which subs it calls through its arguments: `$cb->()`, `$obj->method`.

   A call with a pattern that was there before reads the summary. One with a new pattern has the sub read once more, for that pattern.
4. **Past a number of patterns, one summary serves the rest.** In it each two holes that may lead to the same thing do, a write to one of them adds to the
   other and replaces nothing, and both ways of a test are open. That is wider, and never too narrow. The number is **16**, from
   [the count of stage 1](../../scripts/count/README.md#the-patterns-of-calls).
5. **A call is followed as now only where a summary cannot say what happens.** Each such case is named in the code.
6. **A part of the program that cannot be read still stops the check.** Rhei shows no findings of the rest. This is looked at again after stage 4, as a decision of
   its own.

### How this answers the open questions

| Question of the design | Answer |
|---|---|
| Must stage 4 give the same findings? | Yes: see the criteria. More files read is not enough |
| What if any two holes lead to one thing? | That is part of the pattern (points 3 and 4). To follow all of these calls would lose most of the gain in the hardest files, where they are 38% to 87% |
| What if a test on an argument leaves most of a sub open? | Its outcome is part of the pattern too |
| Are findings shown when a part cannot be read? | No, as now (point 6) |

## What was not chosen

- **Follow each call that is hard to answer.** It is the simplest. But in five files of `LLVM/Builder/` 85% to 100% of the calls are hard, so nothing would be won there.
- **One summary for all calls.** It is the fastest. But it gives false "possible" lines wherever two callers differ, and version 5 does not give those.
- **More small steps in version 5.** They won 21 files, and the last ones almost none.

## What this replaces

- 0003, point 4, a call is followed into the sub: replaced by points 3 to 5.
- [0005](0005-give-a-sub-only-what-it-can-reach.md), point 2, what a sub can reach, and its result as its summary: taken further. The state that goes in is no longer joined from all callers.
- The rest of 0001 to 0005 stays, with the limits.

## The steps

Each step leaves the module working. Each new kind of summary is held against following the call, before anything uses it.

| Stage | Work | It is done when |
|---|---|---|
| 1. Summaries on the side | Make them for subs that call nothing. Count the patterns of each sub, on Chalk's 220 files | For the same call, what following gives is inside of what the summary says. The number in point 4 is chosen and written down here |
| 2. Use them | Calls of those subs read the summary | The findings on the real programs are the same, and no file of Chalk is lost |
| 3. The climb | Subs that call subs, recursive groups, closures, methods | The same |
| 4. Holes | Package variables, fields and elements are filled over the program | See the criteria |
| 5. Tidy | Remove what nothing needs any more, such as the rule of 40 and 12 calls | The same answers, with less code |

### Stage 1, done on 2026-12-31

A build with `-DHOLD_SUMMARIES` makes the summaries, up to 16 for each sub, and follows each call all the same. If following gives anything that the summary does not
say, the check stops and names the sub. The normal build makes none.

| Programs | Summaries made | Calls held to one | Do not hold |
|---|---|---|---|
| Chalk, the 201 files that are not hard | 17,164 | 69,345 | 0 |
| Chalk, the 19 hard files, up to where they stop | 37,889 | 89,552 | 0 |
| The other real programs (`xt/corpus.t`) | not counted | not counted | 0 |
| The modules that come with perl (691 of 763 load) | 2,302 | 6,853 | 0 |

What the real programs showed, and the tests that were written before them did not (each has a test now, in `t/summaries.t`):

- A thing gets older only on the ways out that come after it is made again. A sub that dies before that leaves it as it was.
- A thing that the sub wrote to can still get older later in the same call.
- What was not written on one way out must stay as the caller has it, and not as the first caller had it.
- A method of an object that may be any depends on which objects there are. Its summary holds until there is a new one.

### Stage 2, in progress (paused on 2026-12-31)

A call of a sub that calls nothing now reads the summary, if one fits. This is in the normal build. The build with `-DHOLD_SUMMARIES` reads the summary, follows
the call too, and compares.

A summary now also has what the sub does that no variable shows:

- what each op read for this caller, and what is wrong with the call;
- what a thing had for a while, before the sub wrote over it (code that perl may call at any time can see that);
- what goes to a handler, the patterns that matched, and the objects that got a class;
- the marks on a thing: a reference to it was taken, it is weak, it cannot be written to.

Three rules came out of the work:

- **A summary lasts until there is news.** News is what Rhei finds out for the whole program, such as that a thing may become undef at any time. Then the summaries
  that were made before are dropped. This costs about 10% of the calls that a summary answers.
- **A call that a summary answers does not count for the rule of 40 and 12 calls.** So a sub with few patterns is never shared now.
- **The wider summary of point 4 is the sharing that was there before.** After 16 summaries each new pattern is followed, and past 40 of those the calls share one state.

The checks on the hard files of Chalk, the other real programs and the modules of perl must still be run again with the last changes, and so must the comparison of the findings with version 5.

The comparison found two errors that the tests did not show:

- A summary did not know that a thing was made weak after it. The type was too narrow. (New in this stage, and never released.)
- What an operator cannot use was taken from the call that was read last. So `f(*foo); f([1])` gave a "certain" line that is not true. **Version 5 has this error too.**

## What must stay true

- No type is narrower than what perl has, and no "certain" line is untrue.
- The limits stay as they are.
- The order of hashes in a run changes no answer that it does not change now.

## What this costs

- **There are two ways to answer a call until stage 5,** and they must agree. That is more code at first, in a file of 21,469 lines.
- **The gain is not known.** If each sub was read once, the 19 files would be at best 6 times faster. Making summaries, filling holes and reading for more than one
  pattern all take from that. Six times may not be enough for each of the 19, as most stop before they are once through their main program.
- **Point 3 stood on an assumption: that a sub has few patterns.** The count of stage 1 says that it is so: 77% of the subs have one, and 99.6% have 16 or fewer.
  This holds only if the types of what comes in stay open in the summary. As they are kept (point 1), a sub that calls nothing needs about 10, and 16 serve 89%
  of the readings. The rest get the one wider summary of point 4. How many a sub that calls subs needs is not known before stage 3.
- **`LLVM/Node` needs something else too.** It spends 61% of its time on the arguments of calls, because its sets are very large. It may stop still.
- Six files stop for other reasons, such as a name that is made at run time. This does nothing for them.

## Acceptance criteria

- `make test` passes, and so does it with a build that answers each call that it can from a summary, and with one that follows each call.
- On the real programs (`xt/corpus.t`) nothing is wrong, and each line that is not as in version 5 was looked at and is explained in the report.
- No file of Chalk that version 5 reads is lost, and more than 195 of the 220 are read. If they are not, the report says why, and whether the two passes stay.
- Each thing that a summary depends on (the list is in the design) has a test in which only that thing changes.
- Each new "certain" line in the core modules was looked at.
- `make distcheck` passes.
