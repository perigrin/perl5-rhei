---
state: accepted
date: 2026-12-30
covers:
  - Rhei.xs
---

# 0005: Give a sub only what it can reach

## Context

Version 3 reads 141 of the 221 files of Chalk's source that compile alone. 64 of the other 80 stop at a limit of time, memory or classes. The report
of version 3 says that calls of code that cannot be read take most of the time. That was taken from one file, and it is wrong:

| Measured on files that stop at a limit | Result |
|---|---|
| 96 samples of the C stack, in eight files | none is in a call of code that cannot be read |
| Where they are | calls of subs that can be read: the state of a call is joined with that of the calls before it |
| Memory, the 57 files that stop for it, at the moment that they stop | 99.5% can no longer be reached. What is in use is 2.6 MB in half of them, and 10.7 MB at most |
| What was made | 43% inner nodes of maps from atoms to values, 35% lists of what an array or a hash has |
| Waste | 34% are lists that were made to join two, and that turned out to be the same as the first; 14% are writes of what is there already |
| Twelve files with six times the memory and 16 times the work, in at most 100 seconds | six are read, in 9 to 96 seconds; two need still more memory, and four more time |

Each state is a map of the whole program. A call hands all of it to the sub, and takes all of it back. So a small sub that is called from many
places is read again for each change anywhere, also of things that it cannot get to.

One cost was no part of the design: the set for an older thing was built member by member. It is now built once. No file stops for time any more; they
stop for memory.

## Decision

1. **Keep less.** A join that changes nothing makes no list, a write that changes nothing makes no new map, and what no state needs any more is
   freed while the program is read.
2. **A call gives the sub only what it can reach**: its arguments, the variables around it and the package variables, and what these lead to. What
   it cannot reach goes past the call as it is. The result of a sub is what it returned, what it wrote, and whether it may die. This is
   the summary of the sub. It is made again only when something that the sub can reach has changed.
3. **One thing stands for all that code which cannot be read may have.** This was to come first. It comes last, if a measurement still asks for it.

After each step the files of Chalk's source are counted again.

## What must stay true

- No type gets narrower than what perl has. Point 2 changes which calls share a state, so an answer can change; each that does is examined.
- The limits stay as they are. A file that is read only because a limit is higher does not count.

## What this costs

- To find what a sub can reach takes time at each call.
- A sub that reaches everything, by a name made at run time or through an object that holds the whole program, gains nothing from point 2. How many of
  the 64 files are like that is not known.

## What came of it

Measured on Chalk's source, 221 files that compile alone, with the limits as they were:

| Step | Files read | Stop at a limit of time or memory |
|---|---|---|
| Version 3 | 142 | 57 |
| All of point 1, and point 2 | 168 | 31 |
| Point 3, and calls of a sub that is nowhere | 184 of 220 | 32 |
| The corrections of the review | 174 of 220 | 41 |

(One of the 221 does not compile alone after all, so the total is 220 from then on. More files stop at a limit in the last row than in the one
before, as files that stopped early for another reason now get that far. The corrections of the review cost ten files, as the check follows what it left out before,
and two of the 41 take longer than the minute that each file gets.)

Before the corrections of the review, no file that was read before was lost. In the 14 files that had findings before, one line is gone, and it was a false one.

- **What a sub can reach is not the small part that was hoped for.** It was 7% to 52% of the state in six files. So the state is not only cut on the
  way in. On the way back only what the sub, or what it calls, may have written is put into the state of the caller. That is found while the sub is
  read.
- **In a large program a sub shares its calls after 12 of them, where it was 40.** With 40 a sub cost more before it shared than after. In
  a small program 40 stays: with 12, six of 25,900 small programs got a false line or were not read.
- **Where the time went** was the search for what is still in use, and the renaming of older things in large sets. Both now skip what
  cannot matter.
- **Point 3 was needed.** In four files that stopped, nearly all work was in calls of methods of an object of any class. Code that is not
  seen may call every sub that it can reach, and all of that was read again at each such call. Now that code counts as one sub, whose calls share a
  reading under the same rule. It is read again only when it is given something new.
- A program that stops at the limit of time may take longer than before to get there, as a step of work is now cheaper than what the limit counts.

Wrong answers that this step found, all older than it, and all in calls that share a reading. They are corrected:

- a value that was read before the call and used after it did not get what the call wrote;
- a sub that no call had run yet lost what another sub had put in its variables.

They showed when the module was built so that every call shares (`perl Makefile.PL DEFINE=-DMOST_TIMES=0`). Built like that, it now agrees with perl in all
tests, and in all programs of the three sets of real programs.

Known limit: one name stands for all objects that one place in the program makes. If a call makes such an object, what was read from an older one
before the call may get the type of the new one too. Some files of Chalk have a false "possible" line for this. Version 3 could not read them.
