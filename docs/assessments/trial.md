# Assessment of decision 0001

**Recommendation: modify**, on commit 7c08b92. The three blocking findings are answered in the decision, so it is accepted.
The form is cursory: one round and one participant, who did not write the decision.

| Axis | Finding |
|---|---|
| Codebase | The hook, `-MO=` and the shape of the ops hold when tested |
| Architecture | No conflict. `B::SoN` hooks `PL_rpeepp` and makes a graph for a compiler |
| Direction | A checker, trial first, separate repository: holds |

## Blocking, and answered

1. Making every variable wide at an unknown op is not safe. The op may also jump, make an alias or run hidden code. *The trial gives up on the whole program and says why.*
2. "Before the optimiser" was false, as folding has happened by then. *Reworded.*
3. One sentence was too close to the private specification. *Reworded.*

## For the issues

- The callback can lose compile errors and change `$@` and `$!`, and can call the program's `$SIG{__DIE__}`: tests in `t/hook.t`.
- State must belong to the interpreter and not to the process: the hook is taken out once the main program has compiled.
- Code compiled after the analysis is not seen: a program that can do that has an op without a rule.
- Loading `B` loads `strict` and others, which can hide a missing `use` in the program. *Accepted as a limit.*
