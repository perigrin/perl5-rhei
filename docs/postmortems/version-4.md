---
date: 2026-12-30
covers:
  - Rhei.xs
  - t/reviewed.t
  - xt/corpus.t
---

# Milestone version-4: postmortem

Seven of the nine issues are done. The other two came up during the work, and moved to version 5. The results are in
[report 0004](../reports/0004-version-4.md).

## What worked

- Real programs as the measure. Chalk's source showed what random programs had not, and each step was counted on it.
- Measuring before designing. Report 0003 said that calls of code that cannot be read take most of the time. That was taken from one file, and it was wrong.
- A build in which every call shares its reading. It showed errors that hide in a normal build, as sharing starts only after many calls.
- Three reviewers, each with a part of its own. They found three wrong answers that 29,777 real programs had not shown.

## What did not

- The review came at the end. Its corrections cost ten files that had been counted as won, and all long runs had to be made again.
- I misread my own measurement of those ten files. The script showed only the end of the last line, and a finding looks like a stop there. One part of the
  report was wrong until I ran it again.
- The crash when the stack of C runs out was there in version 3. Two limits were each checked alone, and nobody asked what both together can use.

- `xt/core.t` ran last, and I closed the milestone before it had ended. Then it showed a crash with `-causes`. The tests used that option only
  on programs that were too small to show it.

## What puzzles us

- Why two files of Chalk have a new "possible" line. At least one of them cannot happen.

## What to change

- Close a milestone only when each run that was started for it has ended.
- Review a change to how calls are read when it is made, and count Chalk's files after the review.
- A script that measures says the kind of the result in full: read, with findings, or the limit.
- For each limit, ask what is used when all limits are reached at once.
