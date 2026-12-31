---
date: 2026-12-31
covers:
  - Rhei.xs
  - t/findings.t
  - t/coerce.t
  - xt/core.t
---

# Milestone version-5: postmortem

Three of the four issues are done. The fourth, the files of Chalk that stop at a limit, is done in part and stays open: 41 files stopped there, and 19 still do. The results are
in [report 0005](../reports/0005-version-5.md).

## What worked

- Measuring first, again. Between 27% and 49% of the work was reading a sub from what it had been read from before, and that was the first thing to go.
- The build in which every call shares its reading. It showed a wrong type during the work that all other checks passed.
- Reviewers who read the code. One found the error with handlers that 29,777 real programs had not shown.
- Counting where the time goes before the next design. It says how much there is to win, and which files are hard.

## What did not

- **Two false "certain" lines were there since version 4 at least.** Report 0004 looked at the findings of 17 modules, and all of its checks passed. The programs that
  are run have few here-documents and no `$^V`, so many programs are not the same as many kinds of code.
- The review came at the end again, though the last postmortem said to review each change when it is made.
- For the test that was owed since the shared readings, the first two tries expected wrong types. It was written at the very end, and not with the correction.
- Small steps won 21 files, and the last ones won almost none.

## What puzzles us

- Whether the second false "possible" line, from inner calls that end early, could be more exact.
- How many of the "possible" lines in core modules can happen.

## What to change

- Look at every new "certain" line in the core modules before a version is closed, and before the review.
- Write the test together with the correction, also if only a special build shows the error.
- Do not go on with small steps for the 19 files. Decide on the two passes first.
