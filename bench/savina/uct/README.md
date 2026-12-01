# Unbalanced cobwebbed tree

A tree of actors that grows unevenly. Each node has between 0 and C children, decided from its own number, so some branches end at once and others grow to the full depth D. Each new node also sends a message to its grandparent, which answers: a cross link that turns the tree into a cobweb. Each node does some work, then waits for its children and its link before reporting up.

```mermaid
flowchart TD
    R["Root"] -- "grow" --> N1["Node"]
    N1 -- "grow" --> N2["Node"]
    N1 -- "grow" --> N3["Node"]
    N2 -- "link" --> R
    R -- "linked" --> N2
    N2 -- "counted(nodes, depths, links)" --> N1
    N1 -- "counted(…)" --> R
```

- **Actors.** One `TreeNode` per node and a `Root` that prints.
- **The shape** comes from a hash of each node's number, so it is the same on every run, but it is uneven, as real trees are.
- **Ends** when the counts from every leaf have reached the root.
- **Prints** `nodes: K total depth: T links: L`. Defaults: depth 12, up to 4 children, 100 steps of work per node.

## What it exercises

- **Uneven parallelism**: most of the work sits in a few deep branches.
- **Creating many actors**, each of which lives only until its subtree reports.
- **Messages across the tree**, not only along it: the cobweb links.
