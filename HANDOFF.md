# Handoff

Where the work stands, for the next session. Rewritten, not appended, at the end of each piece of work. What belongs in another document lives there instead.

## How we work

- One branch per piece of work, named for it (`step3-contracts`), cut from `main`, with a pull request opened when its work is ready.
- Mechanical, checkable tasks go to the `implementer` subagent on a cheaper model, following [.claude/delegation.md](.claude/delegation.md). Design, diagnosis, spikes and review stay in the main session. A language change is specified, and its Pony forms compiled by hand, before the brief is written.
- CI (`.github/workflows/ci.yml`) runs the checks on Linux and macOS for every PR and fails on pending specs.
- Questions and decisions put to the user are labelled (**Question**, **Decision**).

## Where things stand

- `main` has steps 1 to 3: the translator lowering straight to ponyc's AST, `yield` inlined in Sparkle, and runtime contracts (`expects`, `guarantees`, `maintains`; `src/sparkle/contracts.cr`). Also `make install`, `sparkle check`, the language skill, literal defaults, one compiler session for the field-or-method loop, debug builds unless `--release`, and interpolated strings evaluated left to right.
- `main` also has message handlers (#38). `on` declares one; callers post the message with `recv <~ name(args)`, which is required both ways; `be` is an error. "Behaviour" is Pony's word only. The type-check rounds record which calls reach a handler (`beref` after the expression pass, `Ponyc::Session#check`), and `Driver.posts_match?` reports mismatches once the last round is clean.
- `main` also evaluates calls left to right (#39). Pony evaluates arguments before the receiver, so the lowerer (`ordered`) binds a receiver that may change to `let spk_r<n>` and reads it back with `consume` when an argument may have an effect. Fields stay unbound, because an `iso` field cannot be aliased; that is the one gap, in the spec and `limits.md`.
- `main` also has packages (#40, #41): `require "./x"` and `require "name"`, each package lowered into its own in-memory Pony package keyed `spk_<name>`, public `spk_yf_` accessors, `spk_` reserved, and a library (`$SPARKLE_LIB`, `share/sparkle/stdlib`, or `stdlib/`) whose `prelude` every package requires.
- `main` also has step 4 (#42, #43): a class named after a Pony type reopens it, and a `module` holds methods to `include`; their methods are inline-only, copied at every call, with the receiver's type arguments written into the copy (`Types.substitute`). `forall B` gets a probe round (`spk_probe_<n>`, `Ponyc::Session::Report#probes`). `stdlib/prelude` holds `Enumerable` and `Array`; every root package uses `spk_prelude`.
- `main` also has values from jumps (#44): `next v`, `break v` and `return v` carry values in yielding methods. A used `yield` whose block has `next v` becomes `repeat … break v … until true else _SpkContract.absurd[T]() end`, with `T` the declared block type; a used call with `break v` or `return v` keeps the value in `y<n>out : (R | None)`, `R` the declared return type, and its value is `if done then <kept> else <rest> end`. `_SpkContract` now always has `absurd[T](): T` and is added once per package (`Tree#support?`). The prelude's `find`, `any?`, `all?` and friends return early. Rules in the spec's *yield* section; example `examples/yield_values`. The `implementer` wrote the specs, example, prelude rewrite and doc updates.
- `main` also has narrowing (#46): optionals narrow and `nil` prints `nil` ([docs/nil-design.md](docs/nil-design.md), spec *Nil*); `src/sparkle/narrowing.cr` rewrites conditions into `match`es, reading each subject's type at a probe position (a `SEQ` at column 900000 up, `Report#expressions`). It also types hash literals.
- `main` also has `Hash` (#48), unordered, over Pony's `Map` ([docs/hash-design.md](docs/hash-design.md), spec *Hash*), and fresh block-parameter names per inlined copy (`src/sparkle/renamer.cr`).
- `main` also prints collections (#49): `"#{x}"` and `x.string` show an `Array`, a `Hash` and a tuple as Crystal does (`Narrowing#shown`).
- `savina-plan` (#50): [docs/savina-plan.md](docs/savina-plan.md), with the user's decisions: benchmarks in `bench/savina/`, a README per benchmark for people, batch 1 then a review, Pony twins compared line by line, and a failure is logged and reviewed with the user case by case.
- `savina-batch1` (stacked on #50): the seven micro benchmarks, each with `main.spk`, `README.md` and `expected.out`, run by the e2e spec; `run.sh` times them in CPU time at scaled-up sizes; a Pony twin for ping-pong. `bench/savina/NOTES.md` holds the friction log for the user's review. Also fixes a lexer bug from #48 (a line ending in `h[k]?` joined the next).
- Left in step 2: `break` in a block whose `yield` value is used (`map { break … }`): it would have to abandon the expression around the `yield`.
- Left in step 3: clauses on yielding, abstract and `tag` methods; `maintains` in traits, interfaces and primitives; an `old` type error points its note at the generated primitive.
- Still not lowered: a NUL escape in a string, and statements after a jump in the same block.

## What's next

1. The user reviews #50 and `savina-batch1`, and goes through `bench/savina/NOTES.md`, deciding each entry.
2. Timings: on the best of five runs, Sparkle's ping-pong and the Pony twin are level; chain-shaped benchmarks burn CPU on four threads in both (Pony's scheduler).
3. Batch 2 (concurrency), with a Pony twin for bank transaction.
4. A TCP echo spike, before the user writes the mini Redis or chat server from outside the repository.

Dropped for now, maybe for good: calls without parentheses. Deferred: methods inside an `enum`, flag enums, enum base types, destructuring assignment, a default type for chars, field-level invariants, constrained types.
