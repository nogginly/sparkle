# Fork-join throughput

`Main` forks work out to K workers, N messages each, and a sink joins the results.

```mermaid
flowchart LR
    M["Main"] -- "N × work(θ)" --> W1["Worker 1"]
    M -- "N × work(θ)" --> W2["Worker 2"]
    M -- "…" --> Wk["Worker K"]
    W1 -- "finished(N)" --> S["Sink"]
    W2 -- "finished(N)" --> S
    Wk -- "finished(N)" --> S
```

- **Actors.** K `Worker`s each compute `sin(θ)²` per message and keep a running total; one `Sink` waits for all of them.
- **Ends** when every worker has had its N messages and told the sink.
- **Prints** `workers: K messages: K×N total: T`, the whole part of what the workers' arithmetic adds up to. Defaults: 8 workers, 10,000 messages each.

## What it exercises

- **Throughput with parallelism**: unlike ping-pong, many messages are in flight to many actors at once, so more scheduler threads should help. Compare one thread with all of them.
- **One sender, many receivers.** `Main` sends to the workers in turn, so their mailboxes fill together; how evenly the scheduler serves them shows in the time.
- **A join by counting**: the sink knows the work is done only by counting reports, as there is no shared state to inspect.
