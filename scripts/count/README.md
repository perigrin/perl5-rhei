# Where the time of a check goes

This builds a copy of `Rhei.xs` with a count in it, runs it on files, and sums up what it says. The module itself is not changed.

    perl scripts/count/count.pl --out /tmp/count --lib /path/to/chalk/lib $(cat scripts/count/chalk-files)
    perl scripts/count/count.pl --out /tmp/count --sum    # only the tables, from the runs that are there

`--out` must be a new directory. Each file is run three times: for the time, to look at the calls, and to follow each call of
the subs that call nothing (`reads`), as these take time themselves. A run stops after
90 seconds of reading; `CNT_T` in the environment changes that. `--jobs` says how many run together (3). All 19 files take about 15 minutes.

`example.pl` is a small program to try it on: `--lib scripts/count example.pl`.

## The first count, to compare with

| | |
|---|---|
| Date | 2026-12-31 |
| Rhei | `43e7536` (version 5) |
| Chalk | `5b84640c57a9b056a23159a72dde4b461f08a344`, of 2026-12-29, branch `pu` |
| Files | the 19 in `chalk-files`: those that stopped at a limit of time or memory |
| Machine | 4 processors, 15 GB, perl 5.44.0 with threads |

| Activity | Name in the table | Share of all time |
|---|---|---|
| Passing the state into and out of calls | state | 59.0% |
| Reading a sub again, for one call | follo | 10.6% |
| Reading a sub again that many calls share | share | 17.0% |
| The arguments and variables of a call | args | 5.8% |
| Reading a sub for the first time | first | 2.6% |
| Recursive subs that settle | settl | 2.3% |
| All the rest | join, any, other | 2.6% |

[The design for two passes](../../docs/designs/two-pass-type-checking.md) says what follows from it.

## What the second table says

The share of the calls that a summary of the sub could not answer as it is:

- **overlap**: the call writes to something that two ways lead to, such as two arguments, or an argument and a package variable;
- **tested**: the sub tests its argument, calls it, or calls a method on it;
- **either**: one of the two, or both.

## The patterns of calls

The third table is for [decision 0006](../../docs/decisions/0006-read-each-sub-once-and-fill-in-the-rest.md), points 3 and 4: how many patterns the calls of a sub
have. Counted on 2026-12-31 with Rhei `57635eb`, on the 220 files of the same Chalk that compile, with 6,594 subs (a sub counts once for each file that has it):

| The pattern | Most subs (90%) have at most | The most | Calls with one of the first 1 / 4 / 8 / 16 patterns |
|---|---|---|---|
| which holes lead to the same | 3 | 80 | 87% / 97% / 99% / 100% |
| how tests come out | 1 | 17 | 98% / 100% / 100% / 100% |
| what it calls through its arguments | 2 | 24 | 92% / 99% / 100% / 100% |
| **all three** | **4** | **83** | **84% / 95% / 98% / 100%** |
| and the types of what comes in | 8 | 286 | 40% / 86% / 94% / 97% |

| If one sub is read for at most | Readings, for 804,463 calls | Subs with all their patterns |
|---|---|---|
| 1 pattern | 6,594 | 77.3% |
| 4 | 10,002 | 90.9% |
| 8 | 11,663 | 97.0% |
| **16** | **12,445** | **99.6%** |
| no limit | 12,789 | 100% |

So the number is 16: it costs 7% more readings than 8. In `LLVM/Builder/Values`, which has the most, 8 patterns serve 72% of the calls, and 16 serve 98%.

The last table is about subs that call nothing: how many different things they find in what they really read, with types, constants and the shape of the data,
but not which things they are. Here each call of them was followed, on the 19 files and each fourth of the others:

| Subs | Readings | Different | For one sub: median / 90% / most | The first 1 / 4 / 8 / 16 serve |
|---|---|---|---|---|
| 2,117 | 418,681 | 21,710 | 7 / 17 / 859 | 20% / 42% / 64% / 89% |

A summary that keeps the types as they came in would have to be made about 10 times for each of these subs. One that leaves them open, about once (1.06 times).

## What to know before you trust it

- The patterns are of the calls that were looked at (163,433), up to where each file stops. How a test comes out is known only for a test on an argument itself, and
  not on what was made from it.
- A file that stops at a limit is counted up to there, and not to its end.
- Seconds differ from machine to machine. Compare the shares, and run nothing else beside it.
- Of the calls from one place to one sub only some are looked at (the 1st, 2nd, 4th, and so on, up to 8), and what they show counts for all of them.
- It does not look at whether what was written is read again by the other way.
- `patch.pl` finds its places in `Rhei.xs` by their text. If the code has changed there, it stops and names the place. To repeat a count
  that is written down here, check out the commit that it names: `43e7536` for the first, `187f1e4` for the patterns.
