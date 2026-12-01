# Radix sort

Sorts N random numbers of B bits with a pipeline of B stages, one per bit, lowest first. Each stage passes on at once the numbers whose bit is 0, and holds the others until the last number has passed, then sends them on in the order they came. After the last stage, the numbers are sorted.

```mermaid
flowchart LR
    M["Main"] -- "value(n)" --> S1["Stage: bit 0"]
    S1 -- "value(n)" --> S2["Stage: bit 1"]
    S2 -- "…" --> SB["Stage: bit B−1"]
    SB -- "value(n)" --> V["Validator"]
```

- **Actors.** B `Stage`s and a `Validator`.
- **Ends** when the validator has seen all N numbers.
- **Prints** `sorted: N in order: true sum: S`. Defaults: 20,000 numbers of 20 bits.

## What it exercises

- **A long pipeline** of identical stages, with every number crossing all of them.
- **Ordered streams**: the algorithm is correct only because messages between two actors arrive in the order they were sent.
- **Buffering**: each stage holds about half the numbers until the stream ends.
