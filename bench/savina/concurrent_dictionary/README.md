# Concurrent dictionary

W workers share one dictionary, a `Hash` held by a single actor. Each worker sends M requests, chosen at random: mostly reads, some writes. It waits for each answer before it sends the next request.

```mermaid
flowchart LR
    W["Worker"] -- "write(key, value)" --> D["Dictionary"]
    W -- "read(key)" --> D
    D -- "answer(value?)" --> W
    W -- "done" --> M["Master"]
    M -- "report" --> D
```

- **Actors.** W `Worker`s, one `Dictionary` and a `Master` that counts the workers that have finished.
- **Ends** when every worker has had all M answers. The master then asks the dictionary to report.
- **Prints** `operations: W×M size: S`. Each worker's random generator has its own fixed seed, and a key's value depends only on the key, so the set of keys written, and so the size, is the same on every run. Which reads find a value depends on timing, so that is not printed. Defaults: 20 workers, 1,000 requests each, keys below 1,000, 10% writes.

## What it exercises

- **One actor serving many clients**: a dictionary needs no lock, because one actor owns it, but every request queues for it.
- **Request and reply**: each worker has one request in flight, so the time is set by the round trip.
- **Sparkle's `Hash`** under load, with `h[k]?` answering `nil` for a missing key.
