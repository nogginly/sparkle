# Savina benchmarks

[Savina](https://dl.acm.org/doi/10.1145/2687357.2687368) is an actor benchmark suite (Imam and Sarkar, AGERE! 2014). Each benchmark here is written from its published description, not translated from its code. The plan is in [docs/savina-plan.md](../../docs/savina-plan.md), and what the benchmarks showed is in [NOTES.md](NOTES.md).

Each `main.spk` takes its sizes from the command line, positional arguments after the program name, with small defaults.

## Running

The test suite builds and runs every benchmark at its default size and compares the output with `expected.out`:

```bash
make test
```

`run.sh` builds each benchmark with `--release` and times it: the best of five runs on one scheduler thread (`--ponymaxthreads=1`), and the best of five on the default thread count. Sizes are Savina's, scaled up until a run takes about a second of CPU on one thread; at the paper's own sizes, starting and stopping the runtime outweighs the work. It reports CPU time (user plus system) first, and wall time beside it: wall time comes in steps of about a third of a second, set by the runtime and not the machine (see *Wall time comes in steps* below). Name benchmarks to run only those; a benchmark with a hand-written Pony version in `pony/` gets a second line for it.

```bash
bench/savina/run.sh
```

```bash
bench/savina/run.sh ping_pong big
```

## Benchmarks

Best of five, release builds, on a 4-core cloud machine with Pony 0.78.2; sizes as in `run.sh`. The hand-written Pony ping-pong took 0.60 s (1.27 s) on one thread and 59.3 s (22.4 s) on four. The hand-written Pony bank transaction took 1.01 s (1.28 s) on one thread and 1.73 s (0.64 s) on four; Sparkle's with every contract checked (`--contracts=all`) took 1.05 s (1.28 s) and 1.72 s (0.64 s): the three are level. The hand-written Pony trapezoid took 0.84 s (1.27 s) on one thread and 0.83 s (0.63 s) on four.

| Benchmark | Stresses | Status | 1 thread: CPU (wall) | 4 threads: CPU (wall) |
|---|---|---|---|---|
| [ping_pong](ping_pong/README.md) | the cost of one message, with no parallelism | works | 0.59 s (1.27 s) | 40.1 s (17.3 s) |
| [counting](counting/README.md) | mailbox throughput and message order | works | 0.71 s (1.28 s) | 2.40 s (1.91 s) |
| [thread_ring](thread_ring/README.md) | hand-offs between many actors, causal order | works | 0.71 s (1.27 s) | 156 s (79.4 s) |
| [fork_join_throughput](fork_join_throughput/README.md) | many messages in flight, one sender to many receivers | works | 0.97 s (1.27 s) | 1.24 s (1.27 s) |
| [fork_join_creation](fork_join_creation/README.md) | creating and collecting actors, many-to-one | works | 0.92 s (1.28 s) | 4.01 s (1.92 s) |
| [chameneos](chameneos/README.md) | contention on one actor, pairing through a third party | works | 0.69 s (1.27 s) | 10.9 s (3.84 s) |
| [big](big/README.md) | many-to-many messaging, sharing a `val` list of actors | works | 0.51 s (0.64 s) | 0.90 s (0.32 s) |
| [bank_transaction](bank_transaction/README.md) | a request-reply protocol between peers, with contracts | works | 1.06 s (1.28 s) | 1.84 s (0.64 s) |
| [dining_philosophers](dining_philosophers/README.md) | contention for a shared resource held by one actor, retries | works | 0.99 s (1.28 s) | 29.9 s (8.32 s) |
| [sleeping_barber](sleeping_barber/README.md) | a bounded queue in one actor, turning work away | works | 0.83 s (1.27 s) | 2.92 s (1.28 s) |
| [cigarette_smokers](cigarette_smokers/README.md) | one coordinator choosing who runs next | works | 0.84 s (1.28 s) | 13.3 s (4.48 s) |
| [bounded_buffer](bounded_buffer/README.md) | flow control between producers and consumers | works | 0.87 s (1.28 s) | 14.3 s (3.84 s) |
| [concurrent_dictionary](concurrent_dictionary/README.md) | many clients of one `Hash` actor, request-reply | works | 0.74 s (1.27 s) | 10.8 s (3.84 s) |
| [sorted_list](sorted_list/README.md) | many clients of one actor with a linked structure | works | 0.73 s (1.27 s) | 4.70 s (2.56 s) |
| [logistic_map](logistic_map/README.md) | request-reply pairs with real arithmetic | works | 0.93 s (1.27 s) | 2.19 s (1.28 s) |
| [precise_pi](precise_pi/README.md) | big-number arithmetic in a work queue | works | 1.06 s (1.27 s) | 2.14 s (1.92 s) |
| [trapezoid](trapezoid/README.md) | splitting work evenly, numbers | works | 0.87 s (1.28 s) | 0.85 s (0.64 s) |
| [sieve](sieve/README.md) | a pipeline that grows as it runs | works | 0.76 s (1.28 s) | 0.88 s (0.32 s) |
| [quicksort](quicksort/README.md) | recursive splitting, sending `val` arrays | works | 1.07 s (1.31 s) | 1.01 s (0.67 s) |
| [radix_sort](radix_sort/README.md) | a long pipeline of stages, ordered streams | works | 0.88 s (1.28 s) | 3.71 s (1.28 s) |
| [matrix_multiplication](matrix_multiplication/README.md) | recursive splitting, shared read-only matrices | works | 0.61 s (1.27 s) | 0.64 s (0.31 s) |
| [nqueens](nqueens/README.md) | search with many small tasks | works | 0.95 s (1.28 s) | 0.98 s (0.64 s) |
| [apsp](apsp/README.md) | a grid of actors exchanging rows and columns each step | works | 1.07 s (1.28 s) | 1.77 s (1.28 s) |
| [sor](sor/README.md) | neighbour exchanges between strips, phase by phase | works | 1.02 s (1.28 s) | 1.27 s (1.28 s) |
| [astar](astar/README.md) | waves of work from one coordinator | works | 0.92 s (1.28 s) | 2.03 s (1.28 s) |
| [filter_bank](filter_bank/README.md) | streams through parallel branches, merged in order | works | 1.08 s (1.28 s) | 1.10 s (0.63 s) |
| [uct](uct/README.md) | an unbalanced tree of actors with cross links | works | 1.42 s (1.92 s) | 2.13 s (1.28 s) |
| [facility_location](facility_location/README.md) | a quadtree of actors that splits under load | works | 0.96 s (1.28 s) | 1.66 s (0.64 s) |

**Six changed in ways not timed.** cigarette_smokers, sleeping_barber and fork_join_throughput also print what their work adds up to, and concurrent_dictionary, dining_philosophers and precise_pi lost a counter that nothing read.

**Eight of these changed after they were timed.** They now say `rescue unreachable` where an index cannot be out of range, instead of giving a default. CPU time on one thread before and after, best of five on one 4-core cloud machine, not the one the table was made on:

| Benchmark | Before | After |
|---|---|---|
| sor | 0.76 s | 0.22 s |
| apsp | 0.77 s | 0.27 s |
| filter_bank | 0.80 s | 0.60 s |
| precise_pi | 0.97 s | 0.85 s |
| matrix_multiplication | 0.79 s | 0.70 s |
| quicksort, astar, facility_location | 0.90 s, 0.47 s, 0.64 s | no change |

`x[i]? || 0.0` made a number that may be `nil`, which Pony allocates; `x[i]! rescue …` does not. Sparkle now compiles the first as the second.

**Batch 3 is the first where threads pay.** With real work in each message, trapezoid, quicksort, N-Queens and the filter bank halve their wall time on four threads at about the same CPU, and the sieve and matrix multiplication do better still (1.28 s to 0.31 s wall). Trapezoid in Sparkle and in hand-written Pony are level. The benchmarks that exchange many small messages in lockstep (radix sort, all-pairs shortest path, SOR, A*) still gain nothing.

### Threads, on an 18-core Apple M5 Pro

Measured by the user on an Apple M5 Pro (6 Super and 12 Performance cores), Pony 0.78.2, with `THREADS="1 2 4 6 18"`. Wall time, best of five (CPU time in brackets):

| | 1 thread | 2 | 4 | 6 | 18 |
|---|---|---|---|---|---|
| ping_pong | 0.76 s (0.25) | 6.46 s (11.8) | 7.11 s (26.2) | 8.39 s (34.5) | 10.35 s (166.8) |
| ping_pong (pony) | 0.87 s (0.26) | 7.12 s (12.8) | 7.11 s (26.9) | 7.76 s (34.5) | 10.41 s (166.3) |
| fork_join_throughput | 1.36 s (0.41) | 1.99 s (1.98) | 3.93 s (13.6) | 4.57 s (23.0) | 6.49 s (38.7) |
| big | 0.36 s (0.24) | 0.36 s (0.34) | 0.35 s (0.60) | 0.35 s (0.75) | 0.36 s (2.64) |

- **The cost starts at two threads.** Once two actors can sit on different threads, each message is a hand-over between cores: about 0.8 µs, against about 30 ns on one thread.
- **No benchmark here gains from threads**: their messages carry almost no work, so a hand-over costs more than the work it moves.
- **Idle threads spin** rather than sleep: CPU time grows with the thread count while the wall time stays flat or grows.
- **Sparkle and the hand-written Pony are level** at every thread count, so this is Pony's runtime, which Sparkle inherits.
- **The one-thread floor.** On one thread, wall time is about three times CPU time, on every machine: the runtime's steps, below. `--ponynoblock`, which turns off actors' messages to the cycle detector, halves it here (ping-pong: 0.34 s wall, 0.17 s CPU).

### Batch 2, on the M5 Pro

Measured by the user with `run.sh`: one thread, and the default of 18. Wall time, best of five by CPU (CPU time in brackets):

| | 1 thread | 18 threads |
|---|---|---|
| bank_transaction | 0.34 s (0.29) | 0.35 s (2.37) |
| bank_transaction (contracts) | 0.44 s (0.31) | 0.68 s (2.37) |
| bank_transaction (pony) | 0.77 s (0.32) | 0.68 s (2.41) |
| dining_philosophers | 2.06 s (1.20) | 10.36 s (173.3) |
| sleeping_barber | 0.76 s (0.30) | 1.31 s (12.5) |
| cigarette_smokers | 1.31 s (0.38) | 1.96 s (26.2) |
| bounded_buffer | 0.75 s (0.32) | 4.56 s (66.9) |
| concurrent_dictionary | 0.75 s (0.28) | 1.96 s (27.9) |
| sorted_list | 1.40 s (0.37) | 1.30 s (17.9) |
| logistic_map | 1.41 s (0.38) | 1.31 s (6.27) |

- **Contracts and Sparkle cost nothing measurable**: the three bank transactions use the same CPU, 0.29 to 0.32 s; their wall times differ by whole steps of the runtime's clock, not by work.
- **No benchmark gains from threads**, as in batch 1. Dining philosophers is the worst: refused philosophers retry at once, and on 18 threads that spinning costs 173 s of CPU.
- **Logistic map has ten independent series, yet does not gain**: each step is a round trip between two actors, so the work is message-bound, as ping-pong is.
- **Sleeping barber was measured again** after it changed, at the sizes now in `run.sh`. A copy that counts turned-away customers found none on 18 threads, so the work is the same as on one thread, and the extra CPU is idle threads spinning (see [NOTES.md](NOTES.md)).

### Batch 3, on the M5 Pro

Measured by the user with `run.sh`: one thread, and the default of 18. Wall time, best of five by CPU (CPU time in brackets):

| | 1 thread | 18 threads | wall speed-up |
|---|---|---|---|
| precise_pi | 0.76 s (0.33) | 0.34 s (0.68) | 2.2× |
| trapezoid | 0.79 s (0.22) | 0.087 s (0.29) | 9× |
| trapezoid (pony) | 0.66 s (0.21) | 0.17 s (0.30) | 3.8× |
| sieve | 0.33 s (0.18) | 0.080 s (0.57) | 4× |
| quicksort | 0.67 s (0.30) | 0.18 s (0.56) | 3.8× |
| radix_sort | 0.33 s (0.27) | 0.66 s (8.0) | 0.5× |
| matrix_multiplication | 0.32 s (0.15) | 0.085 s (0.26) | 3.8× |
| nqueens | 1.30 s (0.35) | 0.16 s (0.42) | 7.9× |
| apsp | 1.41 s (0.38) | 0.16 s (0.90) | 8.6× |
| sor | 0.67 s (0.33) | 0.33 s (0.65) | 2× |
| astar | 0.80 s (0.27) | 0.66 s (2.9) | 1.2× |
| filter_bank | 0.66 s (0.46) | 0.33 s (1.7) | 2× |
| uct | 0.68 s (0.34) | 0.67 s (4.3) | 1× |
| facility_location | 0.34 s (0.25) | 0.66 s (7.2) | 0.5× |

- **Real work per message pays.** Where actors work on their own between messages, 18 threads run up to nine times faster, at about the same CPU. All-pairs shortest path gains here, with 144 blocks for 18 cores, where it gained nothing on 4 cores.
- **Fine-grained exchange still does not.** Radix sort, A*, the cobwebbed tree and facility location pass many small messages along chains or through one coordinator; their CPU grows 10 to 30 times and their wall time does not improve, as in batch 1.
- **Sparkle and Pony are level** on trapezoid's CPU, 0.216 s against 0.210 s; the wall times differ by the runtime's steps. In a later run the two swapped places, Sparkle 0.17 s and Pony 0.086 s, at the same CPU.
- **The steps are not a floor.** Several 18-thread runs end in about 0.08 s, well under the ~0.34 s step every one-thread run keeps to, so the step seems to come from how an idle runtime notices it has finished.
- **Runs on many threads vary.** In the same session, ping-pong in Pony used 30 s of CPU on 18 threads, against 167 s in the earlier run; the one-thread times matched the earlier ones to the millisecond.

### Threads, on an NVIDIA DGX Spark

Measured by the user on a DGX Spark (GB10, 20 arm64 cores, Linux), Pony 0.78.2, with `THREADS="1 2 4 10 20"`. Wall time, best of five (CPU time in brackets):

| | 1 thread | 2 | 4 | 10 | 20 |
|---|---|---|---|---|---|
| ping_pong | 1.28 s (0.65) | 1.91 s (1.73) | 7.04 s (26.0) | 7.04 s (63.3) | 8.32 s (138.3) |
| ping_pong (pony) | 1.28 s (0.66) | 1.92 s (0.77) | 5.12 s (7.75) | 7.04 s (63.6) | 8.32 s (144.6) |
| fork_join_throughput | 1.27 s (0.56) | 1.92 s (1.55) | 4.48 s (13.0) | 5.76 s (56.1) | 14.72 s (265.7) |
| big | 0.63 s (0.41) | 0.64 s (0.61) | 0.31 s (0.84) | 0.32 s (1.30) | 0.32 s (2.66) |

- **The same pattern as the M5 Pro**, starting a little later: two threads cost 1.5 times as much, four and more many times. On three machines, macOS and Linux, arm64 and x86-64, bare metal and virtual, it follows Pony's scheduler.
- **`big` gains**: twice as fast from four threads up, as on the 4-core cloud machine (0.64 s to 0.32 s). It is the one benchmark where every actor has work at once. On the M5 Pro it did not gain.
- **Sparkle and the Pony twin** are level at 1, 10 and 20 threads; at 2 and 4 they differ, in the opposite direction to the M5 Pro's run, with the same generated code: the scheduler's spread between runs.

### Wall time comes in steps

On Linux, every wall time above, on the DGX Spark and on the cloud machine alike, is close to a whole multiple of about 0.318 s: 0.318, 0.635, 1.274, 1.915. The two machines agree to the millisecond. Something periodic in Pony's runtime decides when a finished program exits, and rounds each run up to the next step. The M5 Pro's steps are near 0.34 s. CPU time is not affected, which is why `run.sh` reports it first, and why a wall time below a few seconds says little.

On four threads, the benchmarks that are a single chain of messages (ping-pong, thread ring, chameneos) use many times the CPU they need on one: Pony's scheduler threads look for work to steal that does not exist. The hand-written Pony does the same, so it is the runtime's behaviour, not Sparkle's. The benchmarks with work to share (big, fork-join throughput) gain from the threads or hold steady.
