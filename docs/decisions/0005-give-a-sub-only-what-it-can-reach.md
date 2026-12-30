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
