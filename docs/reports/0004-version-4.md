---
date: 2026-12-30
covers:
  - Rhei.xs
  - t/reviewed.t
  - t/findings.t
  - xt/corpus.t
  - xt/core.t
---

# Report 0004: version 4

**It reads more real code, and most large programs are still too much for it.** It reads 174 of the 220 files of Chalk's source that compile alone;
version 3 read 142. No limit was raised for that. It was 184 before the review: the corrections cost ten files.

**It found two real errors in what comes with perl.** `ptardiff` calls `usages()`, and its sub is called `usage`: `ptardiff -h x` dies of it. And
`Pod::Simple::LinkSection` puts `$new` in an error message on a line where nothing has set it yet. Version 3 found the second one too.

[Decision 0005](../decisions/0005-give-a-sub-only-what-it-can-reach.md) says what was changed and why. This report has the results.

## The numbers

| Check | Version 3 | Version 4 |
|---|---|---|
| Chalk's source, 220 files: read | 142 | 174: 150 "types OK", 24 with findings |
| Chalk's source: stop at a limit of time or memory | 57 | 41 |
| Core modules that compile: read | 180 of 756: 167 "types OK", 13 with findings | 194 of 756: 173 "types OK", 21 with findings |
| Scripts that come with perl: read | 1 of 29 | 2 of 29, `pl2pm` and `ptardiff`, both with findings |
| Shared cases, 467 | 385 pass, 64 are not checked, 18 get another answer | the same |
| Tests | | 1,927 pass; 1,924 before the last correction, also in `make disttest`; `make distcheck` passes |
| `Rhei.xs` | 13,688 lines | 21,125 lines; a part of the difference is the new layout, that of perl's own source |

The numbers of version 3 for the shared cases are from a new run of its last build with the cases as they are now.

### Programs that other people wrote

Each program is run by perl, and each type and each "certain" line is compared with what perl did.

| Programs | Files | "types OK" | with findings | not checked | do not compile there | wrong |
|---|---|---|---|---|---|---|
| Chalk's audit programs | 25,900 | 23,008 | 1,968 | 802 | 122 | 0 |
| pvm's test programs | 3,601 | 1,607 | 428 | 953 | 613 | 0 |
| Chalk's other small programs | 276 | 217 | 25 | 5 | 29 | 0 |

The same programs were checked with a build in which every call shares its reading with the others (`-DMOST_TIMES=0`). None is wrong there either.

"Wrong" means that perl had a value that the type leaves out, or did not do what a "certain" line says. It does not count a "possible" line that never
happens, and a type that is wider than it need be. There are two exceptions, which the test knows:

- one "certain" line, in `ttrj113.pl`, is on a line that perl does not get to in a run. I looked at it, and it is right;
- where perl died of a missing sub that the module calls "possible", a "certain" line after it on the same line cannot be seen.

The random programs were not run. They prove nothing yet, as report 0003 says.

### What the findings in core modules are

I looked at the "certain" lines of 17 of the 21 modules with findings; my list of the lines did not have the other four, which I did not look for. But for the line in
`Pod::Simple::LinkSection`, and one in `Carp/Heavy.pm`, they are of one kind: a module uses another one that it does not load, such as `IO::File`, `FileHandle` or the
rest of `CPAN`. Each is checked alone here, so the line is right for that, and it does not happen where the whole of `CPAN` is loaded. I tried three of them with perl.

The causes of each script are not listed again here. `RHEI_ALL=1` with `xt/core.t` prints them.

## The review

Three reviewers that had not written the code tried to break it: one the calls that share a reading, one the code that cannot be read and the subs that are
missing, and one the C code. The first two ran about 820 programs.

| Reviewer | Kinds of error | Fixed, with a test | Limits |
|---|---|---|---|
| Calls that share a reading | 6 | 5 | 1 |
| Code that cannot be read, missing subs, parameters | 10 | 8 | 2 |
| The C code | 6 | 3 | 3 |

**Three of them were new in version 4 and gave types that were too narrow, or a "certain" line that was not true.** All three were in the calls that share a
reading. None of the 29,777 real programs had shown them.

**The worst was older.** Large subs in a long chain of calls used up the stack of C and ended perl. That happened also without `-c`, so the program did not run at
all. Version 3 has this error too. The module now measures how far it is on the stack, and says that the code is nested too deeply.

The third reviewer found no use of memory that was freed, and no read of memory that was not set, with the address and undefined behaviour sanitizers. A build that frees at every
chance (`-DMOST_DEAD=0`) passes all tests; three of them need more than their 30 seconds there.

**But there was such an error, and the review missed it.** With `-causes`, version 4 used memory that it had freed, and crashed on four of the 29 scripts
(`corelist`, `cpan`, `instmodsh` and `perlivp`). `xt/core.t` found it after the review. What the calls of code that cannot be read have in common was kept from one
part of the program to the next, and its memory was not. It is corrected, with a test. Only `-causes` reads a program in parts, so no other answer was wrong.

Nobody but the author has looked at the corrections. The checks above ran after them.

### What the corrections cost

Ten files of Chalk are lost, as the module now follows what it left out before. I switched three corrections off, and then on again one at a time, for three of
the ten files, always with the same order of hashes:

| Correction | `Semiring/Precedence.pm` | `IR/Loader/WireInvariant.pm` | `IR/Node/Region.pm` |
|---|---|---|---|
| None of the three | read | read | read |
| Code that cannot be read may catch what a callback dies of | **stops** | read | read |
| A sub that no other sub calls is read with any arguments | read | **stops** | **stops** |
| Code that cannot be read may bless what it is given | read | read | read |

The third one cost files too, until it was made narrower: it is now about what the code is given, not about what is inside of that. The other seven files were not measured
like this. All three corrections are needed, as without them the module says "types OK", or gives a type, where perl does something else.

## Known limits

Those of version 3 still hold, but for the calls of a sub that is nowhere and the methods of more than 64 classes. New, or found by the review:

- Code that cannot be read is not expected to write to `$_` or to a variable of the program by its name, to give an object of the program another class, or to bless
  what is only inside of what it gets.
- A callback that returns undef by itself may give a "possible" line about what the code that called it returns.
- `\$#{[1, 2]}`: the reference may be taken to lead to a number after the array is gone.
- One name stands for all objects that one place in the program makes. So a value read from an older object may get the type of a new one.
- **A false "possible" that is new.** In `BNF/Target/Perl.pm` of Chalk, line 97 is said to use a variable that may be undefined, and both branches before it give it
  a string. `IR/Node/LexicalAccess.pm` has a new "possible" too, about a parameter with a default; I do not know if that one can happen. Both files had "types OK"
  before the review. The cause is not known.
- The answer can differ from run to run for a few files, in which cause is said first or which class a finding names, as perl's order of hashes changes. With
  `PERL_HASH_SEED=0 PERL_PERTURB_KEYS=0` it stays the same. Set both to compare two runs.
- Without `-c`, a program that looks into perl itself can see that the module was there: a package may have a glob where it had a reference to a sub, and `$a` and
  `$b` are there.

Not looked at: a perl without threads, a perl built with `-DDEBUGGING`, and leaks of memory. One small string is not given back when the check stops early, with `-c` only.

## Tests of version 3 that changed

| Test | Why |
|---|---|
| `t/calls.t` a sub that is not there | now a finding, where the check stopped before |
| `t/findings.t` a limit, and what follows | the program stops for time and no longer for memory |

## What is possible next

1. The 41 files of Chalk that stop at a limit. The two corrections in the table above are the place to begin: both read the same subs again.
2. What a test told about a field is forgotten after a method call that does not write it. This gives false "possible" lines, in version 3 too.
3. String `eval` is the first cause in 163 of the 562 core modules that are not read, and a name that is made at run time in 99.
