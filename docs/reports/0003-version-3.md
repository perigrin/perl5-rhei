---
date: 2026-12-29
covers:
  - Rhei.xs
  - xt/cases.t
  - xt/core.t
  - xt/random.t
---

# Report 0003: version 3

**The five stages are done, and the design holds.** The module now follows code that perl calls by itself, files that a program loads when it
runs, globs, and names that are made at run time. It also says which call gives a sub an argument that does not fit.

**It reads more modules, and still almost no script.** It reads 180 of the 756 core modules that compile; version 2 read 150. Of the 29
scripts it reads one, as before. Most of the others load large modules that use string `eval`, `tie`, C subs without a rule and names nobody can know before the run.
One new rule will not make one of them readable.

## The numbers

| Check | Result |
|---|---|
| Shared cases | 472: 385 pass, 69 are not checked, 18 get a type that is right and wider than the case wants, or miss a "possible" |
| Random programs, one run before the last changes. **It proves nothing yet**: see "How it is tested" | 15,000 made, 9,794 read: no type is too narrow, and perl agrees with each of the 5,730 "certain" lines that were tried |
| Core modules | version 2: 113 "types OK", 37 with findings. Version 3: 167 "types OK", 13 with findings |
| Scripts that come with perl | 1 of 29, as before |
| Independent reviews: one for each of stages 1 to 4, two for stage 5, two of the changes after them | 72 kinds of error found. All are fixed with a test, or listed below as a limit |
| Run without `-c`, with and without the module | 150 random programs: 143 to 146 do the same, as runs differ. The others do not do the same in two runs of perl alone, or change in the same way with another module loaded. None differs because of this module |
| Tests of version 2 | pass, except those listed at the end, which had to change |
| `make test`, `make distcheck`, `make disttest` on perl 5.44.0 with threads | pass |

## Stage by stage

"New" are shared cases that version 2 did not pass and that pass now. "Still not" are cases that need the features of the stage and do not pass.
"Modules" and "Scripts" are those that the module reads when the stage is done: "types OK" and with findings.
"Errors" are the kinds of error that the review of the stage found. "Code" is the size of `Rhei.xs`.

| Stage | New | Still not | Errors | Modules | Scripts | Code (lines) |
|---|---|---|---|---|---|---|
| Version 2 | | | | 113 + 37 = 150 | 1 + 0 | 10,095 |
| 1. Corrections, measurement | 0 | 0 | 3 | 144 + 9 = 153 | 0 + 1 | 10,515 |
| 2. Code that perl calls | 8 | 0 | 5 | 148 + 8 = 156 | 0 + 1 | 11,006 |
| 3. Files read at run time | 0 | 1 wider | 7 | 156 + 11 = 167 | 0 + 1 | 11,672 |
| 4. Globs and names | 8 | 1 wider, 1 not checked | 14 | 170 + 12 = 182 | 0 + 1 | 12,691 |
| 5. Arguments | 1 | 0 | 18, then 10 | 168 + 14 = 182; 167 + 13 = 180 at the end | 0 + 1 | 13,688 |

The new one of stage 5 is from the revised cases: a call that may run the same match again. It is a rule for `$1`, not for arguments.
The shared cases have none that is about where a finding is said, so stage 5 rests on its own tests, the random programs and the two reviews.

- **Stage 1.** 37 modules had findings, and 9 have some after it. I looked at each of the 37. The findings that went were false, or about values that come from outside.
- **Stage 3, wider:** the case wants "possible" for what `do` gives when there is no such file. The module knows that the file is there.
- **Stage 4, wider:** a default for a name that is made at run time. The type has all that perl shows.
- **Stage 4, not checked:** one name is made of a text that is not known.
- **Stage 5 was built twice.** The first way looked only at the ops of a sub to say what it needs of an argument. The first review showed that this gives many
  false "certain" lines. Now the reading of the sub notes what each operator really read in each call, and the finding at the call comes from that.
  No answer about types changed with it.
- **Two rules of the revised paper came last.** `0 + $x`, `1 * $x` and `"" . $x` ask for a conversion, so they are no finding any more, although perl warns.
  And a pattern that only a number matches, such as `/^\d+$/a`, proves that a text is a number.

The tests are 3,986 lines in `t/`, and the random programs are 706 in `xt/random.t`.

### Why a case is not checked

| Cause | Cases | |
|---|---|---|
| Overloaded operators | 34 | not in this version |
| `tie`, `tied` | 16 | not in this version |
| Code in a pattern | 3 | not in this version |
| String `eval`, `s///ee` | 2 | not in this version |
| `goto LABEL` | 2 | not in this version |
| A format | 1 | not in this version |
| `\$x = \$y` (aliasing by reference) | 2 | limit |
| `next::method` | 2 | a C sub without a rule |
| One each: assignment to `vec`, assignment to `? :`, a write to `$1`, a reference to a sub that is not there, a reference to `weaken`, a C sub of `Hash::Util`, a name of unknown text | 7 | limit |

## What the findings in core modules are

I read each finding against the source. "True alone" means true for the file by itself, as it is checked here; the module that normally loads it sets the variable.

| Module | Finding | |
|---|---|---|
| `Pod/Simple/LinkSection.pm` 39 | certain | a bug in the module |
| `CPAN/Author.pm` 52, 57 | possible | a bug: a method that may give the false value of `exists` is used as a hash |
| `CPAN/Author.pm` 130 | possible | does not happen: each call gives an array |
| `CPAN/Author.pm`, `CPAN/Debug.pm`, `CPAN/FTP/netrc.pm`, `CPAN/Kwalify.pm`, `Carp/Heavy.pm`, 3 of `ExtUtils/CBuilder/Platform/Windows` | certain | true alone |
| `I18N/LangTags.pm` 197 | possible | true |
| `I18N/LangTags.pm` 696, 742, 800, 808 | possible | does not happen: long lists are joined, and two tests that belong together are not seen |
| `ExtUtils/MM_NW5.pm` 169 | possible | does not happen: the pattern always matches, which the module does not know |
| `File/Basename.pm` | possible | does not happen: `$type` has always a value |
| `Unicode/Collate/CJK/Korean.pm` 35 | possible | depends on the data of the file |

**No "certain" line of a core module is known to be false.** `pl2pm`, the script that is read, has "possible" lines for `$1`, `$2` and `$oldpack` after a match
in a chain with `|| next`; version 2 said "types OK". They do not happen.

## All the causes, for each script

From `xt/core.t`, which runs `perl -c -MDevel::Rhei=-causes` on each script. Causes are joined by kind.

**"It is too large" is a limit of the module, not a fault of the script.** The causes before it are all those found, also behind the limit: when the module
comes to one, it reads each sub once more, by itself, and says each cause in it. `t/findings.t` holds it to this with a program that is too large and has an op
without a rule in 26 lines, some in code that perl never comes to: each line is found. What such a reading cannot know:

- It misses a cause that only the call of a sub shows, such as the list that an lvalue sub gives in an assignment, and what stands after a `die` or `exit` in one expression.
- It does not follow calls and takes what comes from outside a sub for any value. So a few causes may not be there in a full reading, such as "names made at run time".
- Code that the script gets only when it runs is not there: string `eval`, and files whose name is not known. These are causes themselves.

| Script | Causes |
|---|---|
| `corelist` | `..` as a flip-flop, files read at run time, `goto`, names made at run time, string `eval`, `undef &x` or `undef *x`, `$|` with a text; and it is too large |
| `cpan` | `$>`, `$<`, `$1`, `$2`, `BEGIN` blocks of files that use what the program may have changed, `&CORE::...`, C subs without a rule, `$^E`, `$^F`, `$^H`, `%^H`, `@INC` may change, `Inappropriate ioctl for device` with a text, `$^RE_DEBUG_FLAGS`, `$^T`, `$^WARNING_BITS`, `$^X`, `accept`, a file whose place depends on the directory, a method that too many classes have, an assignment to `? :`, an assignment to `rv2gv`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, a slice of `%^H`, a sub that is made at run time, `caller` in a new form, code in a pattern, `connect`, `exec`, `exists`, `fcntl`, files read at run time, `getgrgid`, `getgrnam`, `getpeername`, `getpwnam`, `getpwuid`, `getsockname`, `goto`, `ioctl`, names made at run time, network functions, `open` on a reference, overloading, `pipe_op`, `recv`, `send`, `sort` with a sub that it cannot know, `sselect`, string `eval`, `&sub` with the arguments of the sub around it, `syscall`, the names of a package, `tie`, undef as a name, `$|` with a text, `*x{...}` of an unknown part; and it is too large |
| `enc2xs` | C subs without a rule, `%^H`, `$^H`, `@INC` may change, `$^WARNING_BITS`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, files read at run time, names made at run time, `open` on a reference, string `eval`, the names of a package, undef as a name, `undef &x` or `undef *x`; and it is too large |
| `encguess` | C subs without a rule, a call back by `Getopt::Std`, `exec`, files read at run time, string `eval`; and it is too large |
| `h2ph` | code in a pattern, string `eval`, `$$x` of an unknown name |
| `h2xs` | C subs without a rule, `$^H`, `%^H`, `@INC` may change, `$^RE_DEBUG_FLAGS`, `$^WARNING_BITS`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, files read at run time, `getgrnam`, `getpwnam`, `getpwuid`, globs of variables that move, `goto`, names made at run time, `open` on a reference, string `eval`, the names of a package, undef as a name, `undef &x` or `undef *x`; and it is too large |
| `instmodsh` | `BEGIN` blocks of files that use what the program may have changed, `&CORE::...`, C subs without a rule, `$^E`, `%^H`, `$^H`, `@INC` may change, `$^RE_DEBUG_FLAGS`, `$^WARNING_BITS`, a file whose place depends on the directory, an assignment to `? :`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, a slice of `%^H`, code in a pattern, `exists`, files read at run time, `getgrgid`, `getgrnam`, `getpwnam`, `getpwuid`, `goto`, names made at run time, `open` on a reference, overloading, `sort` with a sub that it cannot know, string `eval`, subs made again, the names of a package, `tie`, undef as a name, `$|` with a text, `*x{...}` of an unknown part; and it is too large |
| `json_pp` | `&CORE::...`, C subs without a rule, `%^H`, `$^H`, `@INC` may change, `$^WARNING_BITS`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, files read at run time, names made at run time, overloading, `sort` with a sub that it cannot know, string `eval`, the names of a package, `tie`, undef as a name; and it is too large |
| `libnetcfg` | code in a pattern, files read at run time, `getpwuid`, names made at run time, names that are not there, network functions, overloading, string `eval`, `tie` |
| `perlbug` | C subs without a rule, `$^E`, `$^F`, `$^H`, `%^H`, `@INC` may change, `$^RE_DEBUG_FLAGS`, `$^WARNING_BITS`, a call back by `Getopt::Std`, an assignment to `rv2gv`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, files read at run time, `formline`, `getpwuid`, `goto`, names made at run time, network functions, `open` on a reference, `print` to a handle that is not open, string `eval`, `&sub` with the arguments of the sub around it, `syscall`, the names of a package, `tie`, undef as a name, `undef &x` or `undef *x`, `write`, a format; and it is too large |
| `perldoc` | `$>`, `$<`, `$1`, `$2`, `BEGIN` blocks of files that use what the program may have changed, C subs without a rule, `$^E`, `$^F`, `%^H`, `$^H`, `@INC` may change, `Inappropriate ioctl for device` with a text, `$^WARNING_BITS`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, `caller` in a new form, `connect`, `exists`, files read at run time, `getpwnam`, `ioctl`, names made at run time, network functions, `open` on a reference, `sselect`, string `eval`, subs made again, `&sub` with the arguments of the sub around it, the names of a package, undef as a name, `$|` with a text; and it is too large |
| `perlivp` | `&CORE::...`, C subs without a rule, `$^H`, `%^H`, `@INC` may change, `$^RE_DEBUG_FLAGS`, `$^WARNING_BITS`, a file whose place depends on the directory, an assignment to `? :`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, a slice of `%^H`, code in a pattern, `exists`, files read at run time, `getpwnam`, `getpwuid`, `goto`, names made at run time, `open` on a reference, overloading, `sort` with a sub that it cannot know, string `eval`, the names of a package, `tie`, undef as a name, `*x{...}` of an unknown part; and it is too large |
| `perlthanks` | C subs without a rule, `$^E`, `$^F`, `$^H`, `%^H`, `@INC` may change, `$^RE_DEBUG_FLAGS`, `$^WARNING_BITS`, a call back by `Getopt::Std`, an assignment to `rv2gv`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, files read at run time, `formline`, `getpwuid`, `goto`, names made at run time, network functions, `open` on a reference, `print` to a handle that is not open, string `eval`, `&sub` with the arguments of the sub around it, `syscall`, the names of a package, `tie`, undef as a name, `undef &x` or `undef *x`, `write`, a format; and it is too large |
| `piconv` | C subs without a rule, files read at run time, string `eval` |
| `pod2html` | C subs without a rule, `@INC` may change, `..` as a flip-flop, files read at run time, `goto`, names made at run time, `open` on a reference, overloading, string `eval`, `tie`, `undef &x` or `undef *x`; and it is too large |
| `pod2man` | C subs without a rule, `..` as a flip-flop, files read at run time, `goto`, names made at run time, string `eval`, `undef &x` or `undef *x`, `$|` with a text; and it is too large |
| `pod2text` | C subs without a rule, `..` as a flip-flop, files read at run time, `goto`, names made at run time, string `eval`, `undef &x` or `undef *x`, `$|` with a text; and it is too large |
| `pod2usage` | `BEGIN` blocks of files that use what the program may have changed, C subs without a rule, a reference to a sub that it cannot see, names made at run time, the names of a package |
| `podchecker` | C subs without a rule, `..` as a flip-flop, files read at run time, `goto`, names made at run time, string `eval`, `undef &x` or `undef *x`, `$|` with a text; and it is too large |
| `prove` | `BEGIN` blocks of files that use what the program may have changed, C subs without a rule, `$^H`, `%^H`, `@INC` may change, `$^WARNING_BITS`, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, `..` as a flip-flop, files read at run time, `getgrnam`, `getpwnam`, globs of variables that move, names made at run time, `open` on a reference, string `eval`, the names of a package, undef as a name, `undef &x` or `undef *x`; and it is too large |
| `ptar` | `BEGIN` blocks of files that use what the program may have changed, `&CORE::...`, C subs without a rule, `$^E`, `%^H`, `$^H`, `@INC` may change, `$^WARNING_BITS`, a glob that gets a reference to a glob in a variable, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, files read at run time, `getgrgid`, `getgrnam`, `getpwnam`, `getpwuid`, globs of variables that move, `goto`, names made at run time, `open` on a reference, string `eval`, the names of a package, `tie`, undef as a name, `$|` with a text; and it is too large |
| `ptardiff` | C subs without a rule |
| `ptargrep` | `&CORE::...`, C subs without a rule, `$^E`, `$^H`, `%^H`, `@INC` may change, `$^WARNING_BITS`, a glob that gets a reference to a glob in a variable, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, files read at run time, `getgrgid`, `getgrnam`, `getpwnam`, `getpwuid`, globs of variables that move, `goto`, names made at run time, `open` on a reference, string `eval`, the names of a package, `tie`, undef as a name, `$|` with a text; and it is too large |
| `shasum` | C subs without a rule |
| `splain` | C subs without a rule, `@INC` may change, files read at run time, names made at run time, `print` to a handle that is not open, string `eval`; and it is too large |
| `streamzip` | `BEGIN` blocks of files that use what the program may have changed, C subs without a rule, `$^E`, `$^H`, `%^H`, `@INC` may change, `$^WARNING_BITS`, a glob that gets a reference to a glob in a variable, an assignment to `vec`, an element of `%^H`, a reference to a sub that it cannot see, files read at run time, `getpwnam`, names made at run time, `open` on a reference, string `eval`, the names of a package, `tie`, undef as a name, `undef &x` or `undef *x`; and it is too large |
| `xsubpp` | `BEGIN` blocks of files that use what the program may have changed, C subs without a rule, `@INC` may change, a file that cannot be read, an assignment to `substr`, files read at run time, `goto`, names made at run time, `open` on a reference, string `eval`, `tie`, `undef &x` or `undef *x`, `x` of a list in an assignment; and it is too large |
| `zipdetails` | `$:`, `BEGIN` blocks of files that use what the program may have changed, `&CORE::...`, C subs without a rule, `@INC` may change, files read at run time, names made at run time, `open` on a reference, string `eval`, subs made again, `tie`, undef as a name, `undef &x` or `undef *x`, `write`, a format; and it is too large |

The script that is read is `pl2pm`.

A cause is often in a module that the script loads, not in the script itself.

## How it is tested

- `xt/random.t` writes programs with the features of all stages, also of the new ones. It runs each one twice with perl, and compares each value at a probe with
  the type, and each "certain" line with perl's own warning.
- The last run is seeds 130000000 to 130014999. The programs that were read use the features of stage 1 in 5,136, stage 2 in 7,270, stage 3 in 6,205,
  stage 4 in 6,412 and stage 5 in 6,822; 1,084 "certain" lines about arguments were tried. Two programs failed at first, and both were errors of the test:
  a `__DIE__` handler that died put its own message in place of perl's, and a nested call printed its trace first. The correction only takes away false
  alarms of the test. Those two groups of 40 programs were run again with it, and the last 1,000 programs ran with it. The module did not change.
- `xt/core.t` checks each core module and each script, and counts the results and the causes. `RHEI_ALL=1` prints each finding and all causes of each script.
- `t/examples.t` runs each example of the README and the POD.
- A reviewer that had not written the code tried to break each stage. The two reviews of stage 5 ran about 930 programs. After the last corrections I ran
  the 601 programs of the second one again: no answer is wrong, and what is left are warnings that version 2 does not find either.

### The review of the last changes

A last review of what changed after stage 5 tried about 355 programs. It found eight kinds of error, six of them with a wrong type or a missed cause. None
had been found by the random run or by the programs of Chalk and pvm:

- a `my sub` of a module that holds a variable: the variable was undef, with a false "certain". It now stops the analysis;
- closures from `builtin::export_lexically`: their variables were undef or not the shared ones;
- a file read in a package with a Latin-1 name was taken for one that is not there;
- a file that replaces a sub, or adds to `@ISA`, in each package that reads it;
- `{1a}` in a pattern was taken for a count;
- behind a limit, `-causes` missed the right side of `&&=`, `||=`, `//=` and of a `state` variable, and gave two causes that are not there
  for a value that is not known. Causes that only a call shows are still missed, as said above.

A second reviewer then checked those corrections with about 170 programs. It found seven more kinds of error. Two came from the corrections:

- each `my sub` of the program itself that holds a variable stopped the analysis. A test for "no finding" had passed because the program was not
  read; such a test now fails for a program that is not read;
- a count with blanks, `{1, 3}`, was not taken for a count;

and five were there before:

- a file whose import changes a value, or `@ISA` to as many other classes, in the package that reads it;
- a `state sub` that holds a variable of a closure: it now stops the analysis;
- a file that removes the package that reads it could end perl;
- a BEGIN block of a file that calls a method, after the program changed `@ISA`;
- a file that changes a package inside the one that reads it, or what an element refers to. This is still a known limit.

Nobody but the author has looked at the corrections of this second review.

### The random run proves nothing yet

It says only that no error was seen in the programs that were read. It says nothing about how much real code the module can read, and that is
where version 3 is weak: 99 of the 245 files of Chalk's source that compile alone are not read, and 28 of the 29 scripts. Real programs also found
kinds of error that these did not.

- So random programs are a last step, a "stage 6": polish, for when real code is read and everything else is thought to be right. Until then real programs come first.
- perigrin accepted for version 3 the run above, which was made before the last changes in the code. Those are the causes behind a limit, only with `-causes`,
  the correction below, and the corrections of the two last reviews. The goal had asked for a run on the final code.
- A new run was stopped before it was half done, as it was not worth its time. One program in it had a type that was too narrow: `$1 =~ tr/a/b/` does not die
  if `$1` is undef or empty, and the module took it that it always does. That is fixed, with a test.

### Programs that other people wrote

`xt/corpus.t` reads each program in a directory, puts probes after its statements, runs it, and compares the types and the "certain" lines with what perl does.
`xt/lib/Test/More.pm` stands in for the real Test::More, which has string eval and cannot be read.

| Programs | Files | "types OK" | with findings | not checked | do not compile there | wrong |
|---|---|---|---|---|---|---|
| Chalk's audit programs | 25,900 | 23,011 | 1,959 | 808 | 122 | 0 |
| Chalk's other small programs | 276 | 217 | 25 | 5 | 29 | 0 |
| pvm's test programs (PerlOnJava's unit tests too) | 3,601 | 1,593 | 293 | 1,102 | 613 | 0 |

The test runs a copy in an empty directory, so a program that needs files next to it does not compile there. In one of Chalk's programs a "certain" line is on
a line that perl does not get to in a run; I looked at it, and the line is right.

`perl -MDevel::Rhei -c` on larger code, where nothing is run and only a crash or a wrong stop can be seen:

- Chalk's own source, 256 files: 131 are "types OK", 15 have "possible" findings, 11 do not compile alone. 59 of the other 99 take too much time or memory:
  such a file loads most of the compiler.
- Chalk's own tests, each eighth of them (146): 7 are "types OK" and 2 have findings. 96 take too much memory, as each loads the whole compiler. For this I
  changed one line in a copy of Chalk's test library, a variable whose name is made at run time, which stops the analysis.
- The 620 files of perl's own `t/`: no crash. 57 are "types OK", 7 have findings. Most use string eval, `tie` or `t/test.pl`. Three "certain" lines are warnings
  that perl gives with `-W`, and that these tests do not ask for.

These programs found kinds of error that more than 14,000 random programs did not find. The first eight are fixed with a test; the last two were errors of `xt/corpus.t`:

- `index(...) == -1` was an `Int`; perl gives a boolean (version 2 too);
- a false "certain" for `s///` on an undef that cannot be changed (version 2 too);
- `require v5.10` crashed perl (new in version 3);
- in `foo { LIST } ARGS` the object is the first item, not the last (version 2 too);
- a call by name of a sub that is not there was the end of the program, also where `AUTOLOAD` gets it;
- the methods of a `:via` layer, `$REGMARK`, and `can("SUPER::f")` had no rule and did not stop the analysis (version 2 too);
- the answer was lost when STDERR had an `:encoding` layer;
- `ADJUST` blocks of another file, and subs from `builtin::export_lexically`, stopped the analysis for no reason;
- a value that the test printed was mixed with the output of a child process, or cut at the limit;
- the text of `Can't call method` is not the same when the name of the method is not known.

### Errors that version 2 has too

The reviews and random programs also found errors in version 2. All are fixed:

- a sub that calls itself, read for many calls at once, wrote over the `my` variables of the outer call;
- a false `isn't numeric` for `"a" | "b"` in code without the feature `bitwise`;
- a false "certain" for `open` on a reference to a text, and for an `AUTOLOAD` that nothing calls;
- overloading that comes through an `@ISA` set at run time was not seen, nor that `can` gives undef before a file brings the method;
- a reference to a variable that has a glob in it was a `ScalarRef`; to perl it is a `GlobRef`. The random runs at the end found this one and the next two;
- an element that is not there, taken out of a list in a call (`f(($h{a})[0])`), gave a sub with a signature no value at all in place of undef;
- the code in `s/.../f()/e` saw the variable as it was before; perl makes it a string first;
- a crash from two parts of one C statement that perl's compiler may run in either order, and a hash key with bytes that were never set.

## Known limits

### It stops, and says the cause

What the goal left out: `tie`, overloading, string `eval`, formats, threads, code in a pattern, `goto LABEL`. And:

- names made of a counter or a range (`"n$i"`), or by `ucfirst` or `s/.*:://r` on `$AUTOLOAD`;
- `local (*a, *b) = ...`, `(*x) = ...`, `local ${"x"}`, `Exporter->import` when the program runs, and a `sort` whose sub is replaced;
- a `my sub` of a module that holds a variable (no core module or program of Chalk and pvm stops for it);
- a `state sub` that holds a variable of a closure;
- a file that two packages read, if its import changes a package inside the one that reads it, or what an element of its variables refers to: **the
  type can then be too narrow**;
- a list in an assignment that an lvalue sub gives, `undef &x`, and a method that is only declared;
- a file without a `package` line of its own that code in two packages reads;
- a class that gets, when the program runs, a parent that overloads;
- a file that uses, in a `BEGIN` block, what the program may have changed before; a file that the program itself writes;
- more than 20,000 pieces of data at the start, more than 512 MB, or too much work.

### It says less than it could

- **Files that a program loads when it runs are read only with `-c`.** Without `-c` a program that has a `require` or `do` of a known file gets no answer about types.
- `-causes` can take many minutes (`cpan`: about half an hour on a busy machine), and stops when a file calls `exit` while it compiles.
- With `-c`, the `BEGIN` blocks of files that the program loads when it runs are run, also if the program would not come there.
- Method calls and calls by reference are not held to their arguments at the call; the finding is in the sub, as before.
- For a sub that calls itself, or that is reached through a branch, a finding at the call is only "possible". With more than 40 calls of a sub, a finding may be in the sub.
- **For arguments the revised paper asks for more.** It wants a "possible" for each text from outside that goes to a sub which wants a number, as in `area($ARGV[0], 2)`.
  The module says this only of what a match gave (`$1`), and of the rest nothing, as its documentation says since version 2.
- The paper wants one line for each value that does not fit. Here an undef and a word in one value give two lines, and two operators give two.
- Some warnings are not looked for: undef in a range, in `die`, in `reverse`, as the key of a new hash, and what `length(undef)` gives. Neither did version 2.

### It says a "possible" that does not happen

- An object in `our $app` that a signal handler changes may be called no object. The same goes for a method that is made only on some ways.
- `(\d+)` without `/a` as an argument "may be no number".
- `$PI + 1` after an `eval` that fails to write a constant.
- A sub that is called often is read for all calls at once, and types of one call are then seen in another.

### Not looked at

Threads, and the debugger (`-d`).

## Tests of version 2 that changed

Each one is of a kind that the goal allows. No test changed because a finding is now at the call.

| Test | Why |
|---|---|
| `t/arguments.t` an argument that names a sub | now read |
| `t/calls.t` a block that runs after the answer | `INIT` is now read |
| `t/calls.t` positions after the eighth | narrower: `Int, ArrayRef, Str` |
| `t/check.t` a warn handler, a signal handler, `INIT` of a module | now read |
| `t/data.t` a handler | now read |
| `t/functions.t` files | narrower: `Str` |
| `t/functions.t` two with `local` of a glob; `DESTROY` in a module | now read |
| `t/modules.t` a sub that cannot be read, and one that is not there | the example is now read, so another one is used |
| `t/objects.t` `DESTROY` that does something; `AUTOLOAD` without `DESTROY` | now read |
| `t/references.t` a name in a string | now read |
| `t/reviewed.t` `\&$name`; `$AUTOLOAD` when the class is unknown | now read |
| `t/straight.t` an `INIT` block | now read |

`t/lib/Run.pm` and `t/lib/Real.pm`, which run the programs of the tests, changed too: a program gets no input and no `.` in `@INC`, may come with the text of the files that it
reads, and `PROBE` also works inside the classes of `xt/random.t`.

## What is possible next

1. Calls of code that it cannot read, such as a method of an unknown object. Most of the time and memory seems to go there: in one file of Chalk's
   source the module gave up after 14 readings of a sub and 985 such calls. Each call lists all that the code may get to, and writes that list into each of those things. One thing
   that stands for all of them would do. Without this the next two do not make most scripts readable. **So this comes first**, and Chalk's own source is the measure.
2. Overloading and `tie`: 50 of the 69 cases that are not checked, and a cause in several scripts. It is a large step.
3. Rules for C subs that make constants (`Compress::Raw::Zlib::constant` and the like): a cause in most scripts, and small.
