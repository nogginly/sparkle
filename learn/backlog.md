# Questions still to write

Questions asked while Sparkle was built, kept because they test understanding. Each needs a fresh program proved against today's Sparkle before it becomes a page; some describe code as it was then. Remove a question when its page is written.

## The prover: loops and invariants

- 2026-12-09 — `3.times do |i| ... break if @total > 5 ... end` falls back to the invariant. Suppose we did unroll it. After run 1, what would the prover need to carry into run 2 that it doesn't need without `break`?
- 2026-12-05 — step 7 would prove at compile time what step 3 checks at runtime. Which of your contracts so far could a solver prove? Look at `maintains @buffer.size + @promised <= @capacity` from the bounded buffer. What would a solver need to know about `push` and `shift?` to prove it?
- 2026-12-06 — in the nqueens loop, `c + (row - r)` is checked twice: once for the subtraction, once for the addition. Can `row - r` ever underflow there, and what would a prover need to know to drop that check?

## Capabilities and classes

- 2026-12-05 — in `class Node`, `getter children : Array(Node)` returns `this->Array(Node)`. If a caller holds a `Node box`, what can it do with the array it gets back, and why is that the safe answer?

## Contracts

- 2026-12-04 — in the bounded buffer, `maintains @buffer.size + @promised <= @capacity` caught a race. Could a field-level invariant have expressed that rule? Look at how many fields it mentions.
- 2026-12-05 — `getter` only reads a field. When should a class expose a field with `property` (read and write) instead, given that `maintains` checks the class's invariant after every public method? Think about which methods a `property` setter would count as.
- 2026-12-05 — a range on a type, such as Ada's `range 1024 .. 49151`, is the constrained type we deferred earlier. With a prover, does a constrained type become more useful, or less? Think about who has to show that a `Port` stays in range, the programmer at runtime or the prover in advance.
