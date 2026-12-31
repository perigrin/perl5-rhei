# Contributing

Perl 5.44.0 or later, a C compiler, and core modules only.

    perl Makefile.PL && make && make test
    RHEI_FLOW_CASES=/path/to/appendix-a make test TEST_FILES=xt/cases.t    # needs the private cases
    make test TEST_FILES=xt/random.t    # random programs; RHEI_PROGRAMS=5000 for a longer run
    RHEI_CORPUS=/path/to/programs make test TEST_FILES=xt/corpus.t    # programs that other people wrote; it runs them
    perl Makefile.PL DEFINE=-DHOLD_SUMMARIES && make && make test    # holds the summaries of subs to what following each call gives

- Each source file starts with two `# ABOUTME:` lines.
- All of the analysis is XS. The C code has the style of perl's own source (perlhack, "Perl Source Code Style"): 79 columns, uncuddled `else`,
  the body of an `if` or a loop on its own line, and a long comment above its line. `.clang-format` has the layout, for the C part of `Rhei.xs`.
- Real programs come first. Random programs are the last step, when everything else is thought to be right: until then a run
  of them proves nothing.
- Write the failing test first. A test is a small program and the types it must have.
- When a rule is not sure, it must give the wider answer. An op without a rule gives up on the program.
- **This repository is public and the specification is private.** Do not copy its text, its cases
  or its code here.

## Short Links to Important Resources

- [Decision 0001: infer types from the optree](docs/decisions/0001-infer-types-from-the-optree.md)
- [Decision 0002: a type check like perl -c](docs/decisions/0002-a-type-check-like-perl-c.md)
- [Decision 0003: follow values and calls](docs/decisions/0003-follow-values-and-calls.md)
- [Decision 0004: follow code that the program does not call](docs/decisions/0004-follow-code-that-the-program-does-not-call.md)
- [Decision 0005: give a sub only what it can reach](docs/decisions/0005-give-a-sub-only-what-it-can-reach.md)
- [Decision 0006: read each sub once for each pattern of its calls](docs/decisions/0006-read-each-sub-once-and-fill-in-the-rest.md)
- [Design, not built: two-pass type checking](docs/designs/two-pass-type-checking.md)
- [Count where the time of a check goes](scripts/count/README.md)
- [Report 0001: the trial](docs/reports/0001-trial.md)
- [Report 0002: version 2](docs/reports/0002-version-2.md)
- [Report 0003: version 3](docs/reports/0003-version-3.md)
- [Report 0004: version 4](docs/reports/0004-version-4.md)
- [Report 0005: version 5](docs/reports/0005-version-5.md)
- [Assessment of the trial](docs/assessments/trial.md)
- [Postmortem of the trial](docs/postmortems/trial.md)
- [Postmortem of version 2](docs/postmortems/version-2.md)
- [Postmortem of version 4](docs/postmortems/version-4.md)
- [Postmortem of version 5](docs/postmortems/version-5.md)
