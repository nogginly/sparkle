# Matrix multiplication

Multiplies two N × N integer matrices. A worker given a block of the result splits it into four quarter blocks for four new workers, until a block has at most T cells; it then computes those cells and sends their sum to the master.

```mermaid
flowchart TD
    M["Main"] -- "block(0, 0, N, N)" --> W["Worker"]
    W -- "block(quarter)" --> W1["Worker"]
    W -- "block(quarter)" --> W2["Worker ×4"]
    W -- "split(3)" --> R["Master"]
    W1 -- "result(sum)" --> R
```

- **Actors.** A tree of `Worker`s and one `Master`, which counts the blocks still out.
- **The matrices** are read by every worker but never copied: they are immutable `val` arrays.
- **Ends** when every block has reported.
- **Prints** `sum: S`, the sum of every cell of the product, exact because the matrices hold integers. Defaults: N = 128, blocks of at most 1,024 cells.

## What it exercises

- **Recursive splitting** into a tree of actors.
- **Sharing large read-only data**: the two matrices go to every worker without copying.
- **Counting work in flight**: a worker tells the master how many blocks it created, and the master's count reaches zero only at the end. That relies on Pony delivering messages in causal order.
