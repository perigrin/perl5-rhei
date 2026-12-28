---
state: accepted
date: 2026-12-28
covers:
  - Rhei.xs
---

# 0003: Follow values to what they lead to, and subs from where they are called

## Context

Version 1 has one slot for each scalar variable and reads each sub once, for all of its callers together. That cannot hold
arrays, references, `@_` or objects. There one variable is reached by several names, and what a sub does depends on what it is given.

## Decision

1. **Cells and containers.** A cell holds one scalar. An array or a hash holds cells, by position or by key as far as those
   are known, and one more cell for all the rest. A name leads to a cell. So an alias (`foreach`, `map`, `@_`, `\$x`) is
   a second way to the same cell, and `local` leads the name to another one.
2. **A value knows where it leads.** Beside its type, a value has the set of containers, cells and subs that it may refer to,
   and the words that it may be, if they are constants of the program.
3. **One number for each place in the program that makes a thing.** If that place runs again while the first thing may still
   be in use, the number stands for all of them. Then a write adds to what is there and replaces nothing.
4. **A call is followed into the sub**, with the arguments and the state of that call. If a sub calls itself, the
   inner calls share one state, and the sub is read again until nothing is added.
5. **A sub that nothing calls** is read at the end with arguments of which nothing is known.
6. **States share what is the same.** A state is a tree that is never changed, so a copy costs nothing and two states
   meet only where they differ.
7. **What cannot be followed stops the check**, as before.

## What this costs

- The work grows with the number of calls that are followed, not with the size of the program.
- A type can be narrower than in version 1, as a call is read for its own arguments. Where a test of version 1 wanted the
  wider type or wanted "not checked" for something that now has a rule, the test changes. The report lists them.

## Acceptance criteria

- The six stages of version 2 pass their cases, or the report says why one does not.
- No type is too narrow in 5,000 random programs for each stage.
- The answers of version 1 keep their text and their exit status.
