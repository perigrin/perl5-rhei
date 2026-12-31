---
date: 2026-12-31
covers:
  - Rhei.xs
  - t/coerce.t
  - t/objects.t
  - t/findings.t
  - xt/corpus.t
  - xt/core.t
---

# Report 0005: version 5

**It reads 195 of the 220 files of Chalk's source that compile alone; version 4 read 174.** No file is lost, and no limit was raised. The aim was all of the
files that stop at a limit. **It was not reached: 19 files still stop there.**

**The review found one wrong answer that version 5 had brought in, and three that are older.** It also found a crash with `-causes`. All are corrected, with
tests, but for one of the older ones, which is a known limit now.

## The numbers

| Check | Version 4 | Version 5 |
|---|---|---|
| Chalk's source, 220 files: read | 174: 150 "types OK", 24 with findings | 195: 157 "types OK", 38 with findings |
| Chalk's source: stop at a limit of time or memory | 41 | 19 |
| Core modules that compile: read | 194 of 756: 173 "types OK", 21 with findings | 203 of 756: 176 "types OK", 27 with findings |
| Scripts that come with perl: read | 2 of 29, both with findings | the same |
| Shared cases, 472 | 385 pass, 69 are not checked, 18 get another answer | the same, file by file |
| Tests | 1,927 pass | 1,971 pass, also in `make disttest`; `make distcheck` passes |
| `Rhei.xs` | 21,125 lines | 21,469 lines |

The numbers of version 4 for the shared cases are from a new run of its last code with the cases as they are now.

### Programs that other people wrote

Each program is run by perl, and each type and each "certain" line is compared with what perl did.

| Programs | "types OK" | with findings | wrong |
|---|---|---|---|
| Chalk's audit programs, 25,900 files | 23,009 | 1,968 | 0 |
| pvm's test programs, 3,601 files | 1,607 | 428 | 0 |
| Chalk's other small programs, 276 files | 217 | 25 | 0 |

These counts are the same as those of version 4, but for one more "types OK". What "wrong" means, and the two exceptions, are in [report 0004](0004-version-4.md). The same programs were checked with a build in which
every call shares its reading with the others. None is wrong there either.

The test now also tells apart a value whose number and text differ, such as `$!`. Before, a type that left that out passed.

The random programs were not run. They prove nothing yet, as report 0003 says.

### The files of Chalk that are not read

| Cause | Files |
|---|---|
| It takes too long to read (the limit of work) | 9 |
| It takes too much memory | 6 |
| It takes longer than the minute that each file gets | 4 |
| A name that is made at run time | 3 |
| No rule for `coreargs` | 2 |
| No rule for `delete` in one form | 1 |

### What the core modules showed

Six modules have findings that version 4 could not read. I looked at their "certain" lines:

- **One is a real error in perl.** `ExtUtils::Constant::Base` says `$->[1]` at lines 586 and 587, where `$a->[1]` and `$b->[1]` must be meant. Perl reads it as
  `$- > [1]`, which compares a number with a reference. It matters only if the first element is false.
- `CPAN::Module` uses other parts of `CPAN` that it does not load, as report 0004 says of others.

The "possible" lines of the six were not checked one by one.

**Two "certain" lines were not true, and both are corrected.** Version 4 has both errors too:

- A here-document with a variable in it was said to be undefined after `sprintf`, `lc`, `scalar` and the like. That gave a type that was too narrow too.
- `$^V < v5.13.5` was said to compare what is no number. A version has operators of its own.

29,777 real programs and three reviewers had not shown them. They came out as I looked at each new "certain" line in the core modules, after the review. All checks in
this report were made again after that, but for the causes of the scripts.

## What was changed

- **A sub that many calls share is read again only if what it takes, or what its calls give, has changed.** Before, 27% to 49% of the work was reading such a
  sub from a state that it had been read from before.
- **Its callers are read again only for what they take:** what the sub writes, and what it returns.
- **The methods of a class that nothing calls share one object.** Each had one of its own, with all the fields.
- **A call that may be of more than 8 subs has one `@_` for all of them.**
- **Large sets are made at once, and looked into with a binary search.** They were made member by member.
- **Two kinds of false "possible" are gone:** what a test told about a value from outside is kept after a call that does not write it, and a variable is not
  undefined because an inner call of its sub ended early.

## The review

Three reviewers that had not written the code tried to break it: one the calls that share a reading, one the classes, `@_` and sets, and one the C code.

| Error | Since | Now |
|---|---|---|
| A sub that is called often was not read again when a handler or a `DESTROY` wrote more. A type was too narrow | version 5 | corrected |
| A closure in the start of a field wrote to another variable | older | corrected |
| What an `ADJUST` block wrote was not expected to be written again by an earlier method | older | corrected |
| With `-causes`, a class with many methods ended the check with a segmentation fault | the cause is older, but the test for it does not crash version 4 | corrected |
| A sub that code in another file calls too is read only for the calls in this one | older | a known limit, in the documentation |

"Older" means that the new tests fail with version 4 too. The third reviewer also found two places in the C code that no program was known to break: one looked into a table that a call may move,
and one kept a mark for a call after that call. Both are corrected, without a test. What changes the tree of a state in place was found to be sound.

**29,777 real programs had not shown the first one.** A reviewer found it by reading the code.

Nobody but the author has looked at the corrections. The checks above ran after them.

One more error was made and corrected during the work, before the review. A named sub in a sub that is called often got the last value of its variable, and not the first.
Only the build in which every call shares its reading showed it. There is a test for the normal build too now.

## Where the time goes

A build that charges each moment to one activity ran on the 19 files that stop at a limit. Passing the state into and out of calls takes 59%, and reading a sub
again 28%. Half of the subs that it got to were read five times or more. [The design for two passes](../designs/two-pass-type-checking.md) has the whole count.

So more work of the kind above will not read all of the 19: most of the cost is the way that calls are followed.

## Known limits

Those of version 4 still hold, but for its new false "possible" lines, which are gone. New, or found by the review:

- **A call that may be of more than 8 subs** joins their arguments. Where such subs also call themselves, that can give a false "possible" line.
- **A second false "possible" line** comes from the correction for inner calls that end early. It was not looked at whether that could be more exact.
- **A module that is checked alone:** see the last row of the table above. A type can be too narrow, and "certain" holds for the calls in that file.

The review did not look at `state` variables, `defer`, or files that are loaded with `require` and `do`, each together with calls that share a reading. A perl without
threads, one built with `-DDEBUGGING`, and leaks of memory were not looked at either.

## What is possible next

1. The two passes of the design. It needs a decision record before any code.
2. String `eval`, which is the first cause in 172 of the 553 core modules that are not read, and a name that is made at run time in 100.
