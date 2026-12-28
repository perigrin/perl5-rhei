---
date: 2026-12-28
covers:
  - Rhei.xs
  - xt/random.t
---

# Milestone trial: postmortem

All 8 issues are done. The results are in [report 0001](../reports/0001-trial.md).

## What worked

- Each `PROBE` test also runs the program and compares the types with the real values. A wrong expectation in a test shows at once.
- Random programs found faults that no hand-written test had, for little code.
- An op without a rule stops the check. Most of Perl is missing, and it is missing safely.

## What did not

- The first draft was in Perl. It was thrown away when the module became all C. Its tests carried over; its code did not.
- The independent review came last and found 16 faults, after the milestone looked finished. The random programs could
  not find them, as they never had `for $x`, a module that leaves something behind, or a second use of the same word.
- The roles of crochet ran in one session, one after another. Only the last review had fresh eyes.

## What puzzles us

- perl itself has two faults with `defer`. Random programs met both before any person did.

## What to change

- For each new rule, add its construct to `xt/random.t` in the same commit.
- Have the independent review at the end of each group of ops, not at the end of the milestone.
- Compare messages with perl's warnings in the random programs too. Now only the types are compared.
