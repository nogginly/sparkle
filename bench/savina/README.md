# Savina benchmarks

[Savina](https://dl.acm.org/doi/10.1145/2687357.2687368) is an actor benchmark suite (Imam and Sarkar, AGERE! 2014). Each benchmark here is written from its published description, not translated from its code. The plan is in [docs/savina-plan.md](../../docs/savina-plan.md), and what the benchmarks showed is in [NOTES.md](NOTES.md).

Each `main.spk` takes its sizes from the command line, positional arguments after the program name, with small defaults.

## Running

The test suite builds and runs every benchmark at its default size and compares the output with `expected.out`:

```bash
make test
```

`run.sh` builds each benchmark with `--release` and times it: the best of five runs on one scheduler thread (`--ponymaxthreads=1`), and the best of five on the default thread count. Sizes are Savina's, scaled up until a run takes about a second of CPU on one thread; at the paper's own sizes, starting and stopping the runtime outweighs the work. It reports CPU time (user plus system) first, and wall time beside it: on the cloud machine these were measured on, wall time is coarse (a Pony "hello world" takes 73 ms of wall time, on any number of threads). Name benchmarks to run only those; a benchmark with a hand-written Pony version in `pony/` gets a second line for it.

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

On four threads, the benchmarks that are a single chain of messages (ping-pong, thread ring, chameneos) use many times the CPU they need on one: Pony's scheduler threads look for work to steal that does not exist. The hand-written Pony does the same, so it is the runtime's behaviour, not Sparkle's. The benchmarks with work to share (big, fork-join throughput) gain from the threads or hold steady.
