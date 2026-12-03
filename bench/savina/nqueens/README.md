# N-Queens

Counts the ways to place N queens on an N × N chessboard so that no two attack each other. Workers place the first T rows: for each safe square in the next row, a new worker carries on from that board. Past row T, a worker counts the rest of its board alone, by backtracking.

```mermaid
flowchart TD
    M["Main"] -- "place([])" --> W["Worker"]
    W -- "place(board + col)" --> W1["Worker"]
    W -- "place(board + col)" --> W2["Worker …"]
    W -- "expanded(children)" --> R["Master"]
    W1 -- "solved(count)" --> R
```

- **Actors.** A tree of `Worker`s and a `Master`, which counts work outstanding and solutions found.
- **Ends** when the last board has been counted.
- **Prints** `solutions: K`. Defaults: N = 9 (352 solutions), boards split for the first 3 rows.

## What it exercises

- **Search with many small, uneven tasks**: some boards die at once, others have many solutions.
- **Creating actors per task**, and collecting their results in one place.
- **Copying small arrays** into immutable boards to hand to each new worker.
