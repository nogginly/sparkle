# Ping-pong

Two actors pass a message back and forth N times: the simplest possible conversation.

```mermaid
sequenceDiagram
    participant M as Main
    participant P as Ping
    participant Q as Pong
    M->>P: start
    loop N times
        P->>Q: ping(self)
        Q->>P: pong
    end
    P->>Q: report
    Q-->>M: prints "pongs: N"
```

- **Actors.** `Ping` holds how many round trips are left; `Pong` counts the pings it has answered.
- **Ends** when `Ping` has had N pongs; it asks `Pong` to report its count, which must be N.
- **Prints** `pongs: N`. Default N is 10,000; `run.sh` passes Savina's size.

## What it exercises

- **The cost of one message**, sent and received, with nothing else going on: posting, the mailbox, and scheduling the receiver.
- **No parallelism at all.** Only one message is ever in flight, so a second scheduler thread can only add hand-offs. Run on one thread it is many times faster (see the plan's note); it is the baseline for every other benchmark.
- **A reply by message.** `Ping` passes `self`, so `Pong` knows whom to answer: the actor-model way to "return" a value.
