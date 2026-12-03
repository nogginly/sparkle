# Successive over-relaxation

Smooths a grid of numbers towards a steady state, as when solving for heat across a plate: each cell repeatedly moves towards the mean of its four neighbours, by a factor ω (1.25 here, going a little past the mean, which converges faster). The cells are coloured like a checkerboard and updated red then black, so each update uses fresh values. The grid is split into S strips of rows, one actor each.

```mermaid
flowchart LR
    S1["Strip 1"] -- "from_above(phase, edge row)" --> S2["Strip 2"]
    S2 -- "from_below(phase, edge row)" --> S1
    S2 -- "from_above(…)" --> S3["Strip 3"]
    S3 -- "from_below(…)" --> S2
    S1 -- "result(i, sum)" --> M["Master"]
```

- **Actors.** S `Strip`s and a `Master`.
- **Each half-step**, every strip sends its top and bottom rows to its neighbours, waits for theirs, and updates one colour. Rows for a later half-step that arrive early are kept until needed.
- **Ends** after I iterations of red and black, when each strip reports its sum. The master adds the sums in strip order, so the result is the same on every run.
- **Prints** `grid sum: S`. Defaults: a 100 × 100 grid of random values, 4 strips, 100 iterations.

## What it exercises

- **Neighbour exchange**: the pattern of most grid simulations, where only the edges are shared.
- **Phases without a barrier**: strips advance as their neighbours' data arrives, not in lockstep.
- **Floating-point work** in a regular loop.
