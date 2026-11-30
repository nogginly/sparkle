# Dining philosophers

N philosophers sit at a round table with one fork between each pair; a philosopher needs both neighbouring forks to eat. An arbitrator holds the forks. A hungry philosopher asks for both at once; if either is taken it is refused and asks again.

```mermaid
flowchart LR
    P["Philosopher i"] -- "hungry(i)" --> A["Arbitrator"]
    A -- "eat" --> P
    A -- "denied" --> P
    P -- "done(i)" --> A
    P -- "finished(meals)" --> A
```

- **Actors.** N `Philosopher`s and one `Arbitrator`, which keeps one flag per fork.
- **Ends** when every philosopher has eaten M times and said so.
- **Prints** `philosophers: N meals: N×M`. How often philosophers are refused depends on timing, so it is not printed. Defaults: 20 philosophers, 1,000 meals each.
- **No deadlock by design**: the arbitrator hands out both forks or neither, so no philosopher ever holds one fork and waits for the other.

## What it exercises

- **Contention on one actor**: every request goes to the arbitrator, whose mailbox is the bottleneck.
- **Retries**: a refused philosopher asks again at once, so the load on the arbitrator rises with contention.
- **Shared state behind an actor**: the forks are a plain array, safe because only the arbitrator touches it.
