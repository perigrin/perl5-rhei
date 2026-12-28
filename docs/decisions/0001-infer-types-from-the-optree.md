---
state: accepted
date: 2026-12-28
covers:
  - lib/
  - Rhei.xs
---

# 0001: Infer types from the optree, starting with a trial

## Context

perigrin has a specification of flow type inference for Perl, with test programs. Both are in a
private repository. Other implementations read source with a parser. perl has already parsed the
program by the time it runs, and the optree holds the result. A checker that reads the optree needs
no parser, sees what `use` lines did, and has the value of each compile-time constant.

The risk is that perl has thrown away something the analysis needs.

## Decision

1. **Build a small trial first**, not the module. It answers one question: does the optree keep
   enough detail for the algorithm? It ends with a report, and perigrin decides whether to go on.
2. **It is a checker.** It reports to a person. It does not make programs faster, and it is
   separate from `B::SoN`, which makes a graph for a compiler.
3. **Capture before the peephole optimiser.** The module wraps `PL_peepp`, which perl calls once for each
   sub when it has compiled. The hook copies the ops into its own memory, and then calls the original. The ops
   that run are the ones perl would have run. Some work is done by then: constants are folded, dead arms are
   gone, and a chain of string joins may be one op.
   So the types hold for this compile, with its constants and its environment.
4. **Analyse once, when the main program has compiled** and before it runs. Until then, a sub that is
   called may not exist.
5. **Give up out loud.** An op without a rule may write, jump, make an alias or run hidden code. So if
   the program has one, there are no types, and the output names the op and its line. A later version can
   give up on less.
6. **CPAN-ready from the first commit**: the usual layout, POD, a MANIFEST, core dependencies only.
7. **All of the analysis is C** in one file, `Rhei.xs`, and uses the perl API. The first draft copied the ops with `B`
   and did the analysis in Perl. C needs no `B` and no Perl code inside the hook, so less is loaded beside the
   program. What stays is `XSLoader`, which loads `strict`. A program that forgot to load `strict` itself does not notice. *Accepted as a limit.* The `.pm` file loads the C code and has the documentation.
8. **Nothing from the private repository is copied here.** The code is written from the rules
   and stands by itself. The tests here are our own programs. The shared cases run only
   if `RHEI_FLOW_CASES` names the directory that holds them.

## Checked before deciding

A throwaway spike on perl 5.44.0 with threads showed:

- the hook can read the ops, pads and constants;
- `-MDevel::Rhei` loads the module before the program compiles, so the hook sees the program;
- `$x = []` is already a single `emptyavhv` op that names `$x` as its target;
- `if`, loops, `last`, `redo`, `eval`, `defer`, `local` and `return` still have a tree shape.

## Acceptance criteria

- Of the 15 shared cases on paths, each passes, or the report says why it does not.
- A program with an op without a rule gets no types, and is told why.
- A program that is analysed and then run behaves as it does without the module: output, exit code, `$@`, `$!` and compile errors.
- `make distcheck` and `make disttest` pass.
- The report gives what passes, what the optree has lost with a small program for each,
  which further areas look reachable, and how much code it took.

## Not decided

- Whether it goes on after the trial.
