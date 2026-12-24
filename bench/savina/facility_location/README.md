# Online facility location

Customers appear one at a time at random points in a square. Each must be served by a facility, and a facility has a cost to open. A customer close enough to an open facility is served from it, at a cost equal to the distance; otherwise a new facility opens at the customer's point. The square is a quadtree of actors: when a quadrant's total distance passes a limit, it splits into four child quadrants, which take over its facilities and its customers from then on, each with half the reach and half the limit.

```mermaid
flowchart TD
    M["Main: customers"] -- "customer(x, y)" --> Q["Quadrant"]
    Q -- "customer(x, y)" --> Q1["Child quadrant"]
    Q -- "customer(x, y)" --> Q2["Child quadrant ×4"]
    Q1 -- "report(facilities, cost)" --> Q
    Q -- "report(…)" --> C["Collector"]
```

- **Actors.** A tree of `Quadrant`s, which grows as it runs, and a `Collector`.
- **Ends** when a `finish` message has reached every leaf and the totals have come back to the root.
- **Prints** `facilities: F cost: C`, the cost to three decimals. Customers travel down the tree in the order they were sent, so the result is the same on every run; the quadrants' costs are added as they arrive, which changes only the digits rounded away. Defaults: 20,000 customers from a fixed seed.

## What it exercises

- **A structure that splits under load**, as a server might shard its data.
- **Routing**: every customer passes from the root down to the quadrant that owns its point.
- **Handing state to new actors**: a splitting quadrant gives its facilities to its children as a `val` array.
