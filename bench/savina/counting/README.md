# Counting

One actor floods another with N increment messages, then asks for the total.

```mermaid
sequenceDiagram
    participant P as Producer
    participant C as Counter
    loop N times
        P-)C: increment
    end
    P->>C: retrieve(self)
    C->>P: result(count)
    Note over P: prints "count: N ok"
```

- **Actors.** `Producer` sends; `Counter` adds one per message and answers `retrieve`.
- **Ends** when `Producer` gets the result back; it checks that the count is N.
- **Prints** `count: N ok`. Default N is 100,000.

## What it exercises

- **Mailbox throughput**: N messages queue up at one actor faster than it can take them, so this measures enqueueing and draining a long mailbox, not round trips.
- **Message order between two actors.** `retrieve` is sent last, and the total must already include every increment. Pony, like Savina's model, delivers messages from one sender to one receiver in the order they were sent; this benchmark depends on it.
- **Back-pressure.** Pony may mute a sender whose receiver falls behind; a flood from one actor shows whether it does.
