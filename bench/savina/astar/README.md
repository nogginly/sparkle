# A* search, in waves

Finds the length of the shortest path across a G × G grid in which a quarter of the cells are blocked, from one corner to the opposite one. The master keeps the frontier, the cells first reached in the last wave. Each wave, it orders the frontier by distance to the goal, nearest first, splits it among W workers, and collects the open neighbours they find. The new cells form the next wave, until the goal is reached.

```mermaid
flowchart LR
    M["Master"] -- "expand(cells)" --> W1["Worker 1"]
    M -- "expand(cells)" --> W2["Worker …"]
    W1 -- "expanded(neighbours)" --> M
    W2 -- "expanded(neighbours)" --> M
```

- **Actors.** A `Master` and W `Worker`s, which all read the same immutable grid.
- **Ends** when a wave reaches the goal, or no new cells are found.
- **Prints** `path length: L cells reached: C`. Defaults: a 200 × 200 grid from a fixed seed, 8 workers.
- **Different from Savina's.** Savina's A* lets workers explore ahead on their own, guided by the distance to the goal, so the path a run finds can depend on timing. Here the waves keep the result the same on every run, as the test suite needs. The heuristic only decides which cells are handed out first.

## What it exercises

- **Rounds of work from one coordinator**: the master splits each wave and waits for all workers before the next.
- **Collecting results** from many workers into one set, with duplicates removed.
- **Sending arrays of cells** both ways, built in `iso` arrays and sent as `val`.
