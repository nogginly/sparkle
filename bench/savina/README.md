# Savina benchmarks

[Savina](https://dl.acm.org/doi/10.1145/2687357.2687368) is an actor benchmark suite (Imam and Sarkar, AGERE! 2014). Each benchmark here is written from its published description, not translated from its code. The plan is in [docs/savina-plan.md](../../docs/savina-plan.md), and what the benchmarks showed is in [NOTES.md](NOTES.md).

Each `main.spk` takes its sizes from the command line, positional arguments after the program name, with small defaults.

## Running

The test suite builds and runs every benchmark at its default size and compares the output with `expected.out`:

```bash
make test
```

`run.sh` builds each benchmark with `--release` and times it: the best of five runs on one scheduler thread (`--ponymaxthreads=1`), and the best of five on the default thread count. Sizes are Savina's, scaled up until a run takes about a second of CPU on one thread; at the paper's own sizes, starting and stopping the runtime outweighs the work. It reports CPU time (user plus system) first, and wall time beside it: wall time on one thread is about three times CPU time, a floor that comes from the runtime and not the machine (a Pony "hello world" takes 73 ms of wall time on the cloud machine). Name benchmarks to run only those; a benchmark with a hand-written Pony version in `pony/` gets a second line for it.

```bash
bench/savina/run.sh
```

```bash
bench/savina/run.sh ping_pong big
```

## Benchmarks

Best of five, release builds, on a 4-core cloud machine with Pony 0.78.2; sizes as in `run.sh`. The hand-written Pony ping-pong took 0.60 s (1.27 s) on one thread and 59.3 s (22.4 s) on four.

| Benchmark | Stresses | Status | 1 thread: CPU (wall) | 4 threads: CPU (wall) |
|---|---|---|---|---|
| [ping_pong](ping_pong/README.md) | the cost of one message, with no parallelism | works | 0.59 s (1.27 s) | 40.1 s (17.3 s) |
| [counting](counting/README.md) | mailbox throughput and message order | works | 0.71 s (1.28 s) | 2.40 s (1.91 s) |
| [thread_ring](thread_ring/README.md) | hand-offs between many actors, causal order | works | 0.71 s (1.27 s) | 156 s (79.4 s) |
| [fork_join_throughput](fork_join_throughput/README.md) | many messages in flight, one sender to many receivers | works | 0.97 s (1.27 s) | 1.24 s (1.27 s) |
| [fork_join_creation](fork_join_creation/README.md) | creating and collecting actors, many-to-one | works | 0.92 s (1.28 s) | 4.01 s (1.92 s) |
| [chameneos](chameneos/README.md) | contention on one actor, pairing through a third party | works | 0.69 s (1.27 s) | 10.9 s (3.84 s) |
| [big](big/README.md) | many-to-many messaging, sharing a `val` list of actors | works | 0.51 s (0.64 s) | 0.90 s (0.32 s) |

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
- **The one-thread floor.** On one thread, wall time is about three times CPU time on both machines, so the floor is the runtime's, not the cloud machine's. `--ponynoblock`, which turns off actors' messages to the cycle detector, halves it (ping-pong: 0.34 s wall, 0.17 s CPU).

On four threads, the benchmarks that are a single chain of messages (ping-pong, thread ring, chameneos) use many times the CPU they need on one: Pony's scheduler threads look for work to steal that does not exist. The hand-written Pony does the same, so it is the runtime's behaviour, not Sparkle's. The benchmarks with work to share (big, fork-join throughput) gain from the threads or hold steady.
