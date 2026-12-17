# Questions still to write

Questions asked while Sparkle was built, kept because they test understanding. Each needs a fresh program proved against today's Sparkle before it becomes a page; some describe code as it was then. Remove a question when its page is written.

## The prover: loops and invariants

- 2026-12-09 — `3.times do |i| ... break if @total > 5 ... end` falls back to the invariant. Suppose we did unroll it. After run 1, what would the prover need to carry into run 2 that it doesn't need without `break`?
- 2026-12-05 — step 7 would prove at compile time what step 3 checks at runtime. Which of your contracts so far could a solver prove? Look at `maintains @buffer.size + @promised <= @capacity` from the bounded buffer. What would a solver need to know about `push` and `shift?` to prove it?
- 2026-12-06 — in the nqueens loop, `c + (row - r)` is checked twice: once for the subtraction, once for the addition. Can `row - r` ever underflow there, and what would a prover need to know to drop that check?

## Actors and messages

- 2026-11-27 — Check yourself: `counter~add(3)` in Pony and `counter <~ add(3)` in Sparkle both leave `add` unrun. What does each one leave in your hands afterwards?
- 2026-12-04 — why did it pass locally and fail in CI? Think about how many cores the CI runner has, and what that does to delivery order.
- 2026-12-05 — the client closes its connection, and only then does the server print "connection closed". Both prints go to the same output actor, yet the order is fixed on every run. Why, when the bug in nqueens came from two actors' messages arriving in either order? Think about what happens in real time before each actor sends its print.

## Blocks, control flow and narrowing

- 2026-11-28 — Here's a check you can run on the design: why does `next v` need the block's type declared, while plain `next` in a loop never did? The answer is in what Pony needs to know about a value that a loop might never produce.
- 2026-11-28 — what is the type of `ys`? It isn't `Array(Int32)`. When the `break` fires, `ys` is `0`, so its type is `Array(Int32) | Int32`.
- 2026-11-28 — A question to check the design: in `if a && b && a > b`, why must `v = expr` terms come first in the chain to be narrowed, when a plain local like `a` can sit anywhere? The answer is in when the `match` evaluates its subjects compared with when Crystal would.
- 2026-11-29 — A question to test the tuple rule: `pairs.each { |a, b| … }` now takes each `{a, b}` apart. What should happen if a yielding method passes a plain `Int32` to a block written `|a, b|`? Think about which error the user will see, and whether it points them at the fix.

## Capabilities and classes

- 2026-12-05 — in `class Node`, `getter children : Array(Node)` returns `this->Array(Node)`. If a caller holds a `Node box`, what can it do with the array it gets back, and why is that the safe answer?

## Integers and conversions

- 2026-12-06 — `T.min_value() / -1` overflows, though nothing is being added. Why?
- 2026-12-06 — `x.to_u64` on an `Int32` of `-1` fails, but converting back gives `-1`, so the round-trip test alone wouldn't catch it. Which part of the check does?
- 2026-12-08 — `uct` line 30 is `children.usize.times do |i|`, and the audit lists `.usize`. If `children` were negative, what would the loop do? Would `to_usize` be the better choice there?
- 2026-12-14 — `x.u8` wraps, so the prover models it as `x` modulo 256. Why did I limit the rule to operands the prover can show are integers? What could go wrong if a float slipped through, for example a fact the prover recorded that `f > 2`, followed by `f.usize`?

## Contracts

- 2026-12-04 — in the bounded buffer, `maintains @buffer.size + @promised <= @capacity` caught a race. Could a field-level invariant have expressed that rule? Look at how many fields it mentions.
- 2026-12-05 — `getter` only reads a field. When should a class expose a field with `property` (read and write) instead, given that `maintains` checks the class's invariant after every public method? Think about which methods a `property` setter would count as.
- 2026-12-05 — a range on a type, such as Ada's `range 1024 .. 49151`, is the constrained type we deferred earlier. With a prover, does a constrained type become more useful, or less? Think about who has to show that a `Port` stays in range, the programmer at runtime or the prover in advance.
