---
state: accepted
date: 2026-12-28
covers:
  - lib/B/Rhei.pm
---

# 0002: A type check that works like `perl -c`

## Context

`perl -c` says whether perl can read a program. It says nothing about values. perigrin wants the same kind of
answer one level up: are there places we know of where perl makes a bad value, because it converts one that
was not meant to be converted?

## Decision

`perl -MO=Rhei program.pl` finds the types, checks each conversion against them, and gives one of three answers:

| Answer | Meaning | Exit |
|---|---|---|
| `program.pl types OK` | all of the program was read, and no bad conversion was found | 0 |
| a line for each finding | *certain*: no value that can get there is good. *possible*: some are good and some are not | 1 |
| `program.pl not checked` and why | the program has something there is no rule for | 2 |

A conversion is bad if perl complains about it, or if it silently gives something useless, such as the address
of an array where the program wanted a count.

**It never says OK about a program it could not read to the end.** "OK" means that nothing was found, not that
the program is right.

## Acceptance criteria

- Each answer has its text and its exit status.
- Each finding that is certain is confirmed by a test that runs the program.

The trial does this for arithmetic, comparisons and joining strings. The other operators come later.
