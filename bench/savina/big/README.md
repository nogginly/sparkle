# Big

N actors, each knowing all the others, send M pings each to peers chosen at random; every ping is answered with a pong. "Big" because every actor may talk to every other: a crowd rather than a chain.

```mermaid
flowchart LR
    M["Main"] -- "start(peers)" --> B1["Big 1"]
    M -- "start(peers)" --> B2["Big 2"]
    B1 -- "ping(self)" --> B2
    B2 -- "pong" --> B1
    B2 -- "ping(self)" --> B3["Big 3"]
    B3 -- "pong" --> B2
    B1 -- "done(M)" --> S["Sink"]
    B2 -- "done(M)" --> S
    B3 -- "done(M)" --> S
```

- **Actors.** N `Big`s and one `Sink`. `Main` creates them all, then gives each the same list of peers.
- **Ends** when every actor has had M pongs back and told the sink.
- **Prints** `actors: N pongs: N×M`. Each actor seeds its own random generator from its number, so which peers it pings is the same on every run, though the order in which messages arrive is not. Defaults: 120 actors, 1,000 pings each.

## What it exercises

- **Many-to-many messaging**: every actor sends and receives at once, so all scheduler threads are busy and mailboxes fill from many senders.
- **Sharing a list of actors.** The peer list is built once inside `recover val` and sent to everyone as a `val Array(Big)`: immutable, so every actor can read it without copying, which is how a group of actors learns about each other safely.
- **Replies under load**: each ping needs a pong, so an actor's own pings and other actors' pings interleave in its mailbox.
