# Savina in Sparkle: a plan

The Savina actor benchmarks, written in Sparkle, to find what the language lacks and to show whether it is credible for actor programs. Savina is a published suite (Imam and Sarkar, AGERE! 2014) of small actor programs, each defined by its message protocol. It is implemented in Akka, Erlang, Scala and others, so results can be compared. The decisions at the end are proposed; none is settled.

One fact was checked first. Ping-pong, written in plain Sparkle with `on` handlers and `<~`, compiled and ran first time: 100,000 round trips. In a release build it took 1.28 s on the default number of scheduler threads, and 0.07 s with `--ponymaxthreads=1`. Ping-pong is a chain with nothing to run in parallel, so extra threads only add stealing and wake-ups. Measurements must fix the thread count and report it.

## What each benchmark is for

```mermaid
flowchart TD
    B["One benchmark"] --> W["Write it in Sparkle,<br/>from Savina's description"]
    W --> C{{"Compiles and gives<br/>the expected result?"}}
    C -- no --> N["Log the friction in NOTES.md:<br/>missing feature, poor error, capabilities"]
    N --> F{{"Worth fixing in the<br/>language now?"}}
    F -- yes --> L["Fix it: spec first,<br/>as for any language change"]
    L --> W
    F -- no --> K["Write it another way;<br/>the note stays"]
    K --> C
    C -- yes --> T["A test at small size,<br/>a timing at full size"]
```

Each benchmark yields three things:

- a test, which guards the language from then on;
- a timing;
- lines in the friction log.

The friction log is the evidence for roadmap step 5, capability defaults tuned on real code.

## Order

| Batch | Benchmarks | What it stresses |
|---|---|---|
| 1. Micro | ping-pong, counting, thread ring, fork-join throughput, fork-join creation, chameneos, big | posting messages, creating actors, message throughput |
| 2. Concurrency | bank transaction, dining philosophers, sleeping barber, cigarette smokers, bounded buffer, concurrent dictionary, sorted linked list, logistic map | protocols, shared resources behind one actor, `maintains` |
| 3. Parallelism | trapezoid, precise π, sieve, quicksort, radix sort, matrix multiplication, N-Queens, all-pairs shortest path, successive over-relaxation, A*, filter bank, unbalanced cobwebbed tree, online facility location | splitting work, handing `iso` values between actors, Enumerable, numbers |

Each batch adds one kind of stress, so a failure points at one cause. Batch 1 has seven small programs; the plan is to finish it, review the log with the user, and only then start batch 2.

## Layout

```text
bench/savina/
  README.md            the table of benchmarks: status, Sparkle and Pony timings
  NOTES.md             the friction log
  run.sh               builds every benchmark with --release and times it at full size
  ping_pong/
    main.spk           takes its size from the command line, with a small default
    expected.out       the result at the default size
    pony/main.pony     only for the benchmarks compared by hand (decision 3)
  counting/
  …
```

- **Deterministic output only.** Each benchmark prints a result, a count or a checksum, never a trace whose order depends on timing. This is the rule in AGENTS.md, and the Savina specifications allow it: each defines what to compute.
- **Two sizes.** The default size runs in well under a second and is checked by the test suite, as the examples are. The full size, Savina's own parameters, is passed on the command line by `run.sh`, which is not part of `make test`.
- **Timing.** Best of five runs, release build, with the scheduler thread count fixed and printed: on one thread and on all threads. The machine and the Pony version go in the README's table.

## The friction log

One line per problem, in `NOTES.md`, tagged so that the tags can be counted later:

| Tag | Meaning | Example |
|---|---|---|
| `feature` | Sparkle cannot say it | a generic method; destructuring a tuple |
| `error` | Sparkle can, but the message did not lead to the fix | a Pony type in an error, a missing location |
| `caps` | a capability had to be written, or fought | `iso` needed to send an array; `consume` forgotten |
| `crystal` | it works, but not as a Crystal programmer expects | `break` in `map`; unordered `Hash` |
| `perf` | it works, but is slow for a reason Sparkle controls | an extra copy, a lowered loop |

Each line names the benchmark and the line of code, and ends with what was done: fixed (with the PR), worked around (how), or left.

## Comparing with Pony

Hand-written Pony versions show what Sparkle's translation costs, as opposed to what Pony costs. Proposed: three, one per batch, chosen to stress different things:

- ping-pong, for message posting;
- bank transaction, for a protocol with contracts, timed with contracts on and with `--release`;
- trapezoid, for numbers and splitting work.

## Credit and licence

Each benchmark is written from Savina's published description, not translated from its code, and `bench/savina/README.md` credits the paper and the suite. The source code of the original suite is not copied into the repository.

## Decisions

1. **Location**: `bench/savina/`, inside the language's repository, so the benchmarks are its tests too. **Decision for you.**
2. **Batch 1 first, then a review** with the user before batch 2. **Decision for you.**
3. **Hand-written Pony versions**: the three above. **Decision for you.**
4. **Who writes them.** The benchmarks are the user's evidence about the language, so the main session writes each benchmark and keeps the log. The `implementer` writes the scaffolding (`run.sh`, the README table, the test wiring) and the Pony versions. **Decision for you.**
5. **What a failure costs.** A benchmark that needs a missing feature is logged and written another way, unless the same gap blocks two benchmarks or more; then the feature is designed and built first. **Decision for you.**
