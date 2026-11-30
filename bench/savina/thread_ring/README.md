# Thread ring

N actors stand in a ring. A token carrying a hop count goes round it; each actor passes it on with one hop fewer, until the count reaches zero.

```mermaid
flowchart LR
    N0["Node 0"] -- "token(h)" --> N1["Node 1"]
    N1 -- "token(h-1)" --> N2["Node 2"]
    N2 -- "…" --> Nk["Node N-1"]
    Nk -- "token(…)" --> N0
```

- **Actors.** `Node`s, each knowing the next; `Main` builds the ring with `link` messages, then gives node 0 the token.
- **Ends** at the node that receives the token with zero hops left: node `R mod N`.
- **Prints** `stopped at k`. Defaults: 100 nodes, 10,003 hops, so `k` is 3. `run.sh` passes Savina's sizes.

## What it exercises

- **Hand-offs between many actors**, one message in flight at a time: the cost of waking a different actor for each message, where ping-pong wakes the same two.
- **Causal order.** `Main` links every node before sending the token, and a node may receive the token from its neighbour before or after `Main`'s `link` reaches it, as far as timing goes. Pony delivers messages in causal order, so the `link` always arrives first; Savina assumes the same.
- **An optional reference to another actor** (`@next : Node?`), set after creation, which is how rings and graphs of actors are built.
