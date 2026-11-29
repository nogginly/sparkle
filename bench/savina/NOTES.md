# Friction log

One line per problem met while writing the benchmarks. Tags: `feature` (Sparkle cannot say it), `error` (a message that did not lead to the fix), `caps` (a capability had to be written or fought), `crystal` (works, but not as a Crystal programmer expects), `perf` (slow for a reason Sparkle controls), `bug` (Sparkle did the wrong thing). Each line ends with what was done.

| Benchmark | Tag | What happened | Done |
|---|---|---|---|
| ping_pong | `bug` | `arg = env.args[1]?` at the end of a line joined the next line: the lexer took the `?` of `[]?` for a ternary still to be finished, so `return …` on the next line was "unexpected". | Fixed in this branch: a `?` right after `]` ends the line. |
| counting | `crystal` | `@n.times` on a `UInt64` fails: `times` and ranges count in `USize` only (a known gap in `limits.md`), and the error quotes Pony's `Range` and `val^ USize`. | Worked around with `@n.usize.times`, as documented. For review: make `times` follow the receiver's type, or at least name the fix in the error. |
| chameneos | `crystal` | Crystal writes an exhaustive `case` with `in` on each branch (`case a` / `in Red`); Sparkle writes `case a in` and then `when`. The error was "expected 'when' but found 'in'". | Wrote Sparkle's form, which the enums page documents. For review: accept Crystal's spelling. |
| big | `caps` | Wrote `Array(Big) val`, Pony's order; Sparkle puts the capability first, `val Array(Big)`. The error, "unexpected 'val' in actor body", did not say so. | Wrote `val Array(Big)`. For review: an error that names the order. |
| thread_ring | — | A `!` lookup inside a loop in a constructor must be inside `begin … rescue`, as Pony requires every possible error to be handled. Not friction: the rule is the language's. | — |
