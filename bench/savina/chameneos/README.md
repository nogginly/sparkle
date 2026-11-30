# Chameneos

Creatures of three colours visit a mall to meet in pairs. At each meeting both take on the complement of their two colours (the same colour stays the same; two different ones give the third), then go back for another meeting, until the mall has hosted M meetings.

```mermaid
sequenceDiagram
    participant A as Chameneo A
    participant B as Chameneo B
    participant M as Mall
    A->>M: meet(A, colour)
    Note over M: A waits
    B->>M: meet(B, colour)
    M->>A: meet_with(B, B's colour)
    A->>B: changed(new colour)
    A->>M: meet(A, new colour)
    B->>M: meet(B, new colour)
    Note over M: after M meetings, each arrival is told stop
    M->>A: stop
    A->>M: retired(meetings)
```

- **Actors.** Five `Chameneo`s (red, yellow, blue, red, yellow) and one `Mall`, which holds at most one creature waiting.
- **Ends** when the mall has hosted M meetings and every creature has retired, reporting how many meetings it took part in.
- **Prints** `meetings: 2M`: each meeting counts once for each of its two creatures. Default M is 20,000.

## What it exercises

- **Contention on one actor.** Every creature talks to the same mall, so the mall's mailbox is the bottleneck, and the creatures spend most of their time waiting on it.
- **Pairing through a third party**: the mall introduces two actors, who then talk directly, which is how actor systems build peer-to-peer protocols.
- **Shutting down a protocol cleanly.** The run ends only when the mall tells each arriving creature to stop and every one has reported; nobody is left waiting forever.
- **An `enum` in messages** and an exhaustive `case` over it.
