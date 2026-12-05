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
- `main` also has the Savina plan and batch 1 (#50, #51): seven micro benchmarks in `bench/savina/`, each with a README for people and `expected.out` run by the e2e spec; `run.sh` (THREADS, FLAGS) reports CPU time; a Pony twin for ping-pong; `NOTES.md`, the friction log. Measured on three machines (cloud x86-64, the user's M5 Pro and DGX Spark): Sparkle and Pony are level; Pony 0.78.2's scheduler makes message-bound programs many times slower on more threads, and wall time on Linux comes in ~0.318 s steps. An upstream ponyc issue is drafted for the user, not posted. `make ponyc-source` now installs into `.tools/ponyc` (#52).
- `main` also has the user's decisions on batch 1's log (#53). Crystal's exhaustive `case` only (`case x` / `in A`); `case x in` with `when` is an error, as are mixing `in` and `when` and `else` after `in`. A type followed by a capability says to write it first. A `times` or range on a non-`USize` gets a note naming `n.usize.times`.
- `main` also has Savina batch 2 (#54): eight concurrency benchmarks, a Pony twin of bank transaction (level with Sparkle, contracts on or off), timings from the user's M5 Pro. The bounded buffer's `maintains` caught a race in its own protocol; the sleeping barber sends one customer per message and `run.sh` times the regime where its room does not fill.
- `main` also has the user's decisions on batch 2's log (#55): `shift?`/`pop?`, `while x && c`, `x || d` for any optional (jumps allowed), and clearer errors.
- `main` also has Savina batch 3 (#56): twelve parallelism benchmarks and a trapezoid Pony twin. Threads pay for the first time: on the user's M5 Pro, trapezoid, APSP and N-queens run 8 to 9 times faster on 18 threads; fine-grained exchange (radix sort, A*, UCT, facility location) still does not.
- `main` also has the user's decisions on batch 3's log (#57). `& | ^ >> is isnt`; `<<` a shift by type; `==`/`!=` on optionals; `abstract on` in interfaces; constants (`NAME = expr` in a type body, `Math::PI`); tuple indexing `t[0]`; `Math`, `empty?`, `sort`, `sort_by`; precise π. Inliner: `Walk` changes lists in place, unique receivers held as `ref`, an `iso` local used directly, a list's last statement a value site, give-up waits for narrowing.
- `destructuring`, stacked on #58: multiple assignment (`a, b = b, a`, `q, r = pair`, `@x, @y = …`), values into temporaries first; its value is an error. A constructor that declares a return type is now an error, not a ponyc crash. The `implementer` wrote the specs, example and docs.
- `tcp-echo-spike`, stacked on #59: an echo server and client using Pony's `net` (`spikes/tcp_echo`). A field whose Pony name is a method's is primed (`_listener'`), which ponyc crashed on; `-D NAME` passes a build flag, which `net` needs for OpenSSL. Friction log in `spikes/tcp_echo/NOTES.md`, three rows for review.
- Left in step 2: `break` in a block whose `yield` value is used (`map { break … }`): it would have to abandon the expression around the `yield`.
- Left in step 3: clauses on yielding, abstract and `tag` methods; `maintains` in traits, interfaces and primitives; an `old` type error points its note at the generated primitive.
- Still not lowered: a NUL escape in a string, and statements after a jump in the same block.

## What's next

1. The user decides the spike's rows *for review*: choosing the OpenSSL flag automatically, a missing trait method's signature in the error, a networking page in the skill.
2. Then the user's applications outside the repository. No constrained type was wanted by the spike; that decision waits for more evidence.

Dropped for now, maybe for good: calls without parentheses. Deferred: methods inside an `enum`, flag enums, enum base types, a default type for chars, field-level invariants, constrained types. The upstream ponyc issue on the scheduler is drafted, not posted; posting is the user's call.
