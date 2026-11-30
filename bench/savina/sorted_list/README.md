# Sorted linked list

W workers share one sorted linked list, held by a single actor. Each worker sends M requests, chosen at random: mostly searches, some inserts, and a few asking for the size. It waits for each answer before it sends the next request.

```mermaid
flowchart LR
    W["Worker"] -- "add(value)" --> K["List keeper"]
    W -- "includes(value)" --> K
    W -- "size" --> K
    K -- "answer(found)" --> W
    W -- "done" --> M["Master"]
    M -- "report" --> K
```

- **Actors.** W `Worker`s, one `ListKeeper`, and a `Master` that counts the workers that have finished.
- **The list** is a chain of nodes kept in order, with no repeats. Each insert and search walks it from the start, so a request costs time in proportion to the list's length.
- **Ends** when every worker has had all M answers. The master then asks the keeper to report.
- **Prints** `operations: W×M size: S sum: T`. The workers' generators have fixed seeds, so the values inserted, and so the size and the sum of the list, are the same on every run. Defaults: 20 workers, 500 requests each, values below 1,000, 10% inserts, 1% sizes.

## What it exercises

- **One actor serving many clients**, as the concurrent dictionary does, but with slower requests, so the queue matters more.
- **A mutable linked structure** inside an actor: plain objects that change in place, safe because only the keeper can reach them.
- **Optional references**: walking a chain whose end is `nil`.
