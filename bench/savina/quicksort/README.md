# Quicksort

Sorts N random numbers. An actor given an array picks a pivot, splits the array into the values below, equal to and above it, and gives the two outer parts to two new actors. An array of at most T values is sorted on the spot. Each actor sends its sorted part back to its parent, which joins the three parts and sends the whole up.

```mermaid
flowchart TD
    M["Main"] -- "sort(data)" --> S["Sorter"]
    S -- "sort(lower)" --> L["Sorter"]
    S -- "sort(upper)" --> U["Sorter"]
    L -- "sorted(part)" --> S
    U -- "sorted(part)" --> S
    S -- "sorted(all)" --> M
```

- **Actors.** A tree of `Sorter`s, made as the work is split; `Main` receives the result.
- **Ends** when the root sorter sends the whole sorted array back to `Main`.
- **Prints** `sorted: N in order: true checksum: C`, after checking the order. Defaults: 20,000 values, parts of at most 100 sorted alone.

## What it exercises

- **Recursive splitting**: the work divides itself, as many parallel programs do.
- **Handing data between actors**: each part is sent as an immutable `val` array, so no copy is needed to share it, but each new part is a new array.
- **Joining results** from two children, which may arrive in either order.
