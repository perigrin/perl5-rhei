---
date: 2026-12-29
covers:
  - Rhei.xs
  - xt/random.t
  - t/reviewed.t
---

# Milestone version-2: postmortem

All 6 issues are done. The results are in [report 0002](../reports/0002-version-2.md).

## What worked

- A review at the end of each stage, as the postmortem of the trial asked for. The six reviews found 98 errors, while the stage was still fresh.
- Each new construct went into `xt/random.t` with its rule, or soon after.
- The random programs now compare the "certain" lines with perl's own warnings. That showed wrong messages, not only wrong types.
- The engine of cells and containers was made once, in stage 1, and carried the other five stages.

## What did not

- The reviews did not find fewer errors over time. The last stage added the most rules for single functions at once, and its
  review found the most errors, 28.
- Time and memory were looked at late. About a quarter of the random programs stop at a limit.
- A full random run takes more than an hour, and each correction after it makes a new one necessary.
- Only 1 of the 29 scripts can be read. The stages followed what the language has, not what holds up those scripts.

## What puzzles us

- A few random programs take far longer than others of the same size. The sets of things that a value may lead to get very
  large in them. There is a limit now, but I do not know what makes those programs different.

## What to change

- Choose the next work by what holds up real programs. Run the 29 scripts at the start, and after each step.
- For a rule about a function in C, read its C code first, not its documentation.
- Set a limit for time and memory before the first random run.
