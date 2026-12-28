---
state: accepted
date: 2026-12-28
covers:
  - Rhei.xs
  - lib/Devel/Rhei.pm
---

# 0002: A type check that works like `perl -c`

## Context

`perl -c` says whether perl can read a program. It says nothing about values. perigrin wants the same kind of
answer one level up: are there places we know of where perl makes a bad value, because it converts one that
was not meant to be converted?

## Decision

`perl -c -MDevel::Rhei program.pl` finds the types, checks each conversion against them, and gives one of three answers:

| Answer | Meaning | Exit |
|---|---|---|
| `program.pl types OK` | all of the program was read, and no bad conversion was found | 0 |
| a line for each finding | *certain*: no value that can get there is good. *possible*: some are good and some are not | 1 |
| `program.pl types not checked:` and why, with the line | the program has something there is no rule for | 2 |

A conversion is bad if perl complains about it, or if it silently gives something useless, such as the address
of an array where the program wanted a count.

**It never says OK about a program it could not read to the end.** "OK" means that nothing was found, not that
the program is right.

A finding of undef or of a word has the text of perl's own warning. A reference that becomes its address has a text of ours,
as perl says nothing about it. *Possible* is kept for a bad value that the program itself makes. Without that rule each
value from outside would be a finding.

Without `-c`, the answer is printed and the program then runs as it would have. Its exit status is its own.

`Devel::` is the right place for it: it is a tool to use on a program while you write it, and `B::` modules are
for a look at the compiled program itself.

The trial does this for arithmetic, comparisons, joining strings and `print`. The other operators come later.

## Acceptance criteria

- Each answer has its text and its exit status.
- Each kind of finding that is certain, of undef or of a word, has a test that runs the program: perl warns on the same line.
