# Fork-join actor creation

`Main` creates N actors, sends each one message, and a sink counts their answers.

```mermaid
flowchart LR
    M["Main"] -- "create, then work(θ)" --> W1["Worker 1"]
    M -- "create, then work(θ)" --> W2["Worker 2"]
    M -- "…" --> Wn["Worker N"]
    W1 -- "finished(r)" --> S["Sink"]
    W2 -- "finished(r)" --> S
    Wn -- "finished(r)" --> S
```

- **Actors.** N short-lived `Worker`s, each computing `sin(θ)²` once; one `Sink`.
- **Ends** when the sink has N answers. Each worker then has nothing left to do, and Pony's runtime collects it.
- **Prints** `actors: N`. Default N is 10,000.

## What it exercises

- **The cost of creating an actor**, and of collecting it once idle: where fork-join throughput reuses K actors for many messages, this uses each actor for one.
- **Many-to-one**: N actors report to a single sink, so the sink's mailbox is the meeting point, and its draining rate bounds the run.
- **Garbage collection of actors.** Pony collects an actor that can receive no more messages; with N in the tens of thousands this shows whether creation and collection keep up.
