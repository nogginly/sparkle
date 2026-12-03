# Filter bank

A signal-processing pipeline. A source sends M samples of a signal to B branches. Each branch is two filters in a row: an FIR filter that keeps every D-th output, then a second FIR filter. (An FIR filter's output is a weighted sum of the last few inputs.) A combiner adds the branches' outputs for each sample, and a sink folds them into a checksum.

```mermaid
flowchart LR
    M["Main: samples"] -- "sample(i, x)" --> F1["Branch 1: FIR"]
    M -- "sample(i, x)" --> FB["Branch B: FIR"]
    F1 -- "filtered" --> G1["FIR"]
    FB -- "filtered" --> GB["FIR"]
    G1 -- "filtered(i, b, y)" --> C["Combiner"]
    GB -- "filtered(i, b, y)" --> C
    C -- "combined(i, y)" --> S["Sink"]
```

- **Actors.** 2 × B `Fir`s, a `Combiner` and a `Sink`.
- **The combiner** waits until all B branches have sent sample i, then adds them in branch order. Each branch sends in order, so sample i is complete before sample i + 1.
- **Ends** when the sink has received every combined output.
- **Prints** `outputs: K checksum: X`. Defaults: 20,000 samples, 8 branches, 32 coefficients per filter, every 2nd output kept.

## What it exercises

- **Streams through parallel branches**, merged again at the end.
- **Steady work per message**: each filtering step is a short loop of multiplications.
- **Reassembling by index** from senders that run at different speeds.
