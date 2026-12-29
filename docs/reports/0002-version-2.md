---
date: 2026-12-29
covers:
  - Rhei.xs
  - xt/cases.t
  - xt/random.t
---

# Report 0002: version 2

**The six stages are done, and the design holds.** The module now reads arrays, hashes, references, closures, arguments, objects,
patterns and the subs of modules.

**It still reads only 1 of the 29 scripts that come with perl.** For most of the others the cause is something that this version leaves out on
purpose, or a file that the script loads while it runs. It is of use for small and middle-sized programs, and not yet for most large ones.

## The numbers

| Check | Result |
|---|---|
| Shared cases | 469: 366 pass, 86 are not checked, 17 get a type that is right and wider than the case wants, or miss a "possible" |
| Random programs, on the final code | 7,000 programs run, 5,348 read. No type is too narrow, and Perl agrees with each of the 9,481 "certain" lines |
| Independent reviews, one for each stage and one for the last corrections | 100 errors found, all reproduced; all are fixed with a test, or listed below as a limit |
| Scripts that come with perl | 1 of 29 |
| Run without `-c`, with and without the module | 150 random programs: 145 do the same; the other 5 give different output from run to run without the module too |
| `make test`, `make distcheck`, `make disttest` on perl 5.44.0 with threads | pass |

## Stage by stage

I sorted the shared cases into stages by a search for the features in their text, so a few may be counted one stage off.
The shared cases were revised at the end of the work, which added 25; all of those pass.
"Before" are the cases that need only what version 1 had. "Code" is the size of `Rhei.xs` when the stage was done.

| Stage | Pass | Wider | Not checked | Errors a review found | Code (lines) |
|---|---|---|---|---|---|
| Before | 30 | 0 | 2 | | 1,964 |
| 1. Arrays and hashes | 127 | 5 | 6 | 19 | 5,712 |
| 2. References and closures | 46 | 1 | 8 | 14 | 6,189 |
| 3. Arguments | 54 | 0 | 3 | 11 | 6,649 |
| 4. Objects | 59 | 5 | 41 | 15 | 7,975 |
| 5. Patterns | 30 | 3 | 5 | 11 | 8,590 |
| 6. Modules, BEGIN | 20 | 3 | 21 | 28 | 9,998 |
| Last corrections | | | | 2 | 10,095 |
| All | 366 | 17 | 86 | 100 | |

The tests are 2,474 lines in `t/`, and the random programs are 463 in `xt/random.t`.

### Why a case is not checked

| Cause | Cases | |
|---|---|---|
| Overloaded operators | 34 | not in this version. 12 of them are held up by one helper class that the cases share |
| `tie`, `tied` | 16 | not in this version |
| A handler in `%SIG` | 4 | limit |
| Assignment to a glob, `*x = …` | 4 | limit |
| Code in a pattern | 3 | limit |
| String `eval`, `s///ee` | 2 | not in this version |
| A name that is made at run time | 3 | not in this version |
| `DESTROY` with a body, or an `AUTOLOAD` that perl calls in its place | 4 | limit |
| A reference to a sub that the module cannot see | 3 | limit |
| `goto LABEL` | 2 | limit |
| `\$x = \$y` (aliasing by reference) | 2 | limit |
| `next::method` | 2 | a C sub without a rule |
| One each: format, `do FILE`, assignment to `vec`, assignment to `? :`, lvalue sub, write to `$1`, a C sub of `Hash::Util` | 7 | limit; the format is not in this version |

This is a count by the *first* cause. A case may have a second one behind it. So most of what the shared cases still want is `tie` and
overloading.

### Why a type is wider, or a line is missing

- The case wants "possible" for a value from outside, such as `@ARGV`. The module says nothing about such values, or it would say it on
  most lines of most programs.
- It knows less about positions after a list of unknown length, about a glob that is called, and about some methods of a value of which nothing is known.
- It counts more ways through a pattern than there are.

In each of them, the type has all the values that perl shows.

## The 29 scripts

`pl2pm` is read, with "types OK". A fault that I put into a copy of it is found.

| Cause | Scripts |
|---|---|
| String `eval` | enc2xs, perlivp, piconv, streamzip |
| An lvalue sub | ptar, ptardiff, ptargrep, zipdetails |
| A file that is read when the program runs | libnetcfg, perldoc, pod2text, splain, xsubpp |
| More data at the start than it can hold (`Module::CoreList`) | corelist, perlbug, perlthanks |
| A handler in `%SIG` | cpan, h2xs |
| A handle taken from a glob, `*x{IO}` | pod2man, podchecker |
| A sub that is only there when the program runs | encguess (`HELP_MESSAGE`), pod2usage |
| `tie` | instmodsh |
| Overloaded operators | json_pp |
| Code in a pattern | h2ph |
| A name that is made at run time | pod2html |
| An `AUTOLOAD` that perl may call to destroy an object | prove |
| A C sub without a rule | shasum |

This is again the first cause only. I expect most of them to have more behind it, so one new rule will rarely make one more script readable.

## How it is tested

- `xt/random.t` writes programs with the features of all stages. It runs each one, twice, and compares each value at a probe with the
  type, and each "certain" line with perl's own warning.
- 1,652 of the 7,000 random programs (24%) are not read. 1,568 of these stop at the limit for memory or for work.
- Each stage has far more than 5,000 of these programs. In the 5,348 that were read, the statements chosen at random use arrays and hashes in 5,348,
  references in 5,347, arguments in 5,337, objects in 5,319, patterns in 5,343, and modules or their functions in 5,336.
- `t/examples.t` runs each example of the README and the POD, and compares what they print.
- A reviewer that had not written the code tried to break each stage. **The number of errors did not go down from stage to stage.** The last
  review found the most, 28, as stage 6 has the most rules for single functions. So expect more there: a module
  function that writes one of its arguments, or gives undef in a rare case.
- The corrections after that review, and the rules that came with the revised cases, had a review of their own. It found two more errors: a list
  assignment also passes over perl's own true, false and zero, and a `substr` that is an argument reads its string later. Both are fixed.
- Before that, I tried about 350 lines by hand against perl, and the random programs ran on. They showed ten more errors, most of them types that were too narrow, and all in rare corners. Some of them:
  a named capture as an argument, `goto &sub` after a match, `s///r` that finds nothing (perl gives the variable itself and no copy), `tr` on a string that has a number of its own,
  the sum of a lone object. Each has a test.
- **So the errors that are left are rare, and there will be some.** The four runs before the last one found 6 in about 20,700 programs. The last run found none.

## Known limits

### It stops, and says the cause

Those of the two tables above, and:

- `foreach \my $x`, `reset`, some forms of an assignment to `pos`, slices of `%+` and `@{^CAPTURE}`, `each` and `values` of `%+`, and references to `%+`;
- `local *_`, and a handle opened on a reference unless the mode starts with `<`;
- a call with code of List::Util whose code is not one known sub; `pairmap`, `pairgrep`, `pairfirst`, `zip`, `mesh`;
- C3 order in a program that changes `@ISA`, and a class with its own `isa` together with the `isa` operator;
- a `state` variable of a closure that ran before the program did, and a reference to the names of a package;
- more than 20,000 pieces of data at the start, more than 512 MB, or too much work (about ten seconds). A long linked list or
  many objects in nested loops can reach these;
- chains of more than about 990 `elsif`.

### It says less than it could

- A line, or a list for a hash, with two different complaints may give neither. The same holds for several parameters that a constructor does not know.
- It does not print what it finds inside the subs of a module.
- It does not read the `END` blocks of modules.
- `print` to a handle that may not be open is only "possible".
- Elements of `pairs` have `Undef` in their type.
- `reduce` and others warn with "subroutine entry", as perl does, and without a variable's name.

### It may be wrong

- An element that perl frees while a list still has it. perl then reads freed memory, and may show any value.
- In two messages the name of an element is fuller than in perl's: a join of several parts, and `tr`.

## Tests of version 1 that changed

**The three results and their exit statuses are the same.** I ran the 237 programs that the tests of version 1 check, with both versions:

| Version 1 | Version 2 | Programs |
|---|---|---|
| types OK, status 0 | the same | 113 |
| a finding, status 1 | the same | 33 |
| not checked, status 2 | the same | 19 |
| not checked, status 2 | now read: 18 are OK, 1 has a finding | 19 |
| does not compile, or ends before the check | the same status | 3 |
| run without `-c` | the same output and status | 50 |

**Not all tests of version 1 pass as they were written.** 64 of their 446 assertions fail with version 2: they say that a program is not checked
which is now read, or they want a wider type, or in one case a second line. To keep them would mean not to read arguments, aliases and modules. So they are changed, as listed below, and the owner of the project accepted that.

The types got narrower in some places, as decision 0003 says, because a sub is now read for each
call. perl's values agree with each new type.

| Test file | What changed |
|---|---|
| `t/calls.t` | 8 types are narrower. 5 programs that were not checked now have types: a sub that reads its arguments, a call through a variable, two with `BEGIN` or `use`, a `local` that may not happen |
| `t/control.t` | 1 type is narrower; 3 programs with aliases now have types |
| `t/check.t` | 1 line in place of 2; the module cases are now checked, so two went and one has a type; the example of something unreadable is now `eval` |
| `t/straight.t` | 3 programs now have types; 1 choice is narrower |
| `t/straight.t`, `t/hook.t`, `t/data.t`, `t/calls.t` | The example of an op without a rule was `pack` or the like, which have a rule now. It is `setpgrp`, and `$;` or `Sys::Hostname` in others |

## What is possible next

1. Overloading and `tie`: a call at each operator, and 50 of the 86 cases. It is the largest step, and a program that uses either is not checked at all today.
2. lvalue subs, `*x{IO}`, `*x = …` and `%SIG`: small steps, and together the first cause for 8 scripts.
3. A file that is read when the program runs, if its name is known: up to 5 scripts.
