# Contributing

Perl 5.44.0 or later, a C compiler, and core modules only.

    perl Makefile.PL && make && make test
    RHEI_FLOW_CASES=/path/to/appendix-a prove -b xt/    # needs the private cases

- Each source file starts with two `# ABOUTME:` lines.
- Write the failing test first. A test is a small program and the types it must have.
- A type may be too wide and never too narrow. An op without a rule must stay safe.
- **This repository is public and the specification is private.** Do not copy its text, its cases
  or its code here.

## Short Links to Important Resources

- [Decision 0001: infer types from the optree](docs/decisions/0001-infer-types-from-the-optree.md)
