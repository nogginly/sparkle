# All-pairs shortest path

Finds the shortest distance between every pair of N nodes in a weighted graph with the Floyd–Warshall algorithm. The N × N distance matrix is split into B × B blocks, one actor each. Step k asks, for every pair, whether going through node k is shorter. For that, every block needs row k and column k: the blocks that hold row k send their piece down their column of blocks, and the blocks that hold column k send theirs along their row.

```mermaid
flowchart LR
    R["Block holding row k"] -- "row_part(k, row)" --> B["Block (i, j)"]
    C["Block holding column k"] -- "col_part(k, col)" --> B
    B -- "result(sum), after step N" --> M["Master"]
```

- **Actors.** B × B `Block`s and a `Master`.
- **Steps** are not synchronised by anyone: each block moves to step k + 1 as soon as it has row k and column k, and keeps pieces that arrive early for later steps.
- **N** must be a multiple of the block size.
- **Ends** when every block has finished all N steps and sent the sum of its distances.
- **Prints** `sum of shortest paths: S`, which a plain sequential Floyd–Warshall confirms. Defaults: 128 nodes, blocks of 32 × 32, edge weights 1 to 100 from a fixed seed.

## What it exercises

- **A grid of actors** that exchange data every step, with no central coordinator.
- **Out-of-step neighbours**: one block may run several steps ahead of another, so messages for future steps wait in a `Hash` keyed by step.
- **Handing data on**: each row or column piece is built in an `iso` array and sent as `val` to several blocks.
