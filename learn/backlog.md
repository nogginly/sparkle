# Questions still to write

Questions asked while Sparkle was built, kept because they test understanding. Each needs a fresh program proved against today's Sparkle before it becomes a page; some describe code as it was then. Remove a question when its page is written.

## The prover: loops and invariants

- 2026-12-07 — I owe you the earlier one, reframed. In `Counter.fill`, suppose you write `maintains @n <= 10` on its loop, which adds 3 to `@n` up to five times. Point 3 says how the prover would check it. Which of its three proofs fails, and what does that failure tell you about `fill` itself?
- 2026-12-07 — point 6 says the prover forgets what the loop changes. Take `x = 0`, then a loop that only touches `@items`, then `x + 1`. Is `x + 1` provable after the loop? Would it be if the loop also did `x += 1`, with no `maintains`?
- 2026-12-07 — a check like this fails when `maintains i <= n` with `i += 2`: ... `prove` says "after a pass: counterexample, when i = -1, n = 0", yet `i` starts at 0 and only grows, so it can never be -1. Why does the prover still consider `i = -1`, and which clause would you add to rule it out?
- 2026-12-07 — in the spec I wrote that passes, `maintains 0 <= i && i <= n` with `i += 1`. Why does adding `0 <= i` make the pass provable, when `i += 1` would pass with `i <= n` alone? Is `0 <= i` needed there at all?
- 2026-12-07 — in that last loop, why can't the prover just remember `i = 0` from before the loop to rule out `i = -1`?
- 2026-12-08 — in `xs.each do |x| maintains xs.size > 0 ... end`, the prover proves the clause even though `xs` may be empty before the call. Why is that sound and not a loophole?
- 2026-12-08 — In `twice` with `maintains @total <= 2`, the first run is proved and the second run's end fails, starting from `@total = 0` and adding 1 and then 2. Why can the first run's end be proved, given that the second run's start is proved too?
- 2026-12-08 — Suppose `twice` became `def many; 5.times { yield 1 }; end`, a loop yielding 1 each time, with the same block and clause `@total <= 2`. Which line do you expect to fail: the start of a run, the end of a run, or "between runs"? Why?
- 2026-12-09 — `3.times do |i| ... break if @total > 5 ... end` falls back to the invariant. Suppose we did unroll it. After run 1, what would the prover need to carry into run 2 that it doesn't need without `break`?
- 2026-12-10 — In `sum_to`, suppose the loop condition were `i <= n`. Would `prove` still prove `i += 1`? What value of `n` breaks it?
- 2026-12-05 — step 7 would prove at compile time what step 3 checks at runtime. Which of your contracts so far could a solver prove? Look at `maintains @buffer.size + @promised <= @capacity` from the bounded buffer. What would a solver need to know about `push` and `shift?` to prove it?
- 2026-12-06 — in the nqueens loop, `c + (row - r)` is checked twice: once for the subtraction, once for the addition. Can `row - r` ever underflow there, and what would a prover need to know to drop that check?
- 2026-12-06 — in the table, `add` is "proved, assuming `fill`". If you later add a loop invariant to `fill` and it's proved, which lines in the report change, and which stay the same?

## The prover: aliasing and drops

- 2026-12-06 — in finding 2, suppose the caller had tracked `account`'s `@balance` through `deposit(100)`. What could still make `amount <= @balance` false at the `withdraw` call, even though nothing in `Main.new` touches `account` in between? Think about what else might hold a reference to `account`.
- 2026-12-10 — bounded_buffer has 17 proved checks but drops none. Which line of its code makes array sizes matter there, and what fact about Pony capabilities would let us drop them safely?
- 2026-12-12 — In the phase 4 plan, a `ref` array field whose every use is a call or index on it can have its size trusted. Why would a getter that just returns `@items` break that guarantee, even though the getter itself never changes the array?
- 2026-12-12 — The size check on a `ref` parameter is still kept, even when the method never passes it anywhere. Which reference outside the method could be changing that array, and why can't the prover see it from inside the method?
- 2026-12-12 — Why would adding `expects` to nqueens let the prover drop checks that the phase 4 aliasing work couldn't, even though nqueens's arrays may already count as unshared?
- 2026-12-12 — Why can't the "only constructors assign it" rule treat `@per_side` in apsp as fixed? It's assigned exactly once, in the `start` message handler.
- 2026-12-12 — The float-conversion spec now drops `n + 1` even though the prover can't model `x.to_u8`. What makes that sound? What would break if the conversion's own runtime check were dropped too?
- 2026-12-12 — In nqueens, `row - r` is proved because `r < board.size` and `row = board.size`. Suppose the loop body also logged each step with a call like `Log.note(c)`. Why would the check then have to stay, even though `Log.note` never touches `board`?

## Certificates and attestation

- 2026-12-10 — The certificate binds the binary by its hash. If you rebuilt from the same sources on another machine, would you expect the same hash? What does your answer mean for how `verify-cert` should treat the binary?
- 2026-12-10 — A certificate lists a check as dropped at `main.spk:6:5`. You then add a comment line above line 6 and rebuild without `--certificate`. Which of `verify-cert`'s checks would fail, and is anything actually unsafe?
- 2026-12-11 — a reviewer runs `verify-cert` with `--solver cvc5` and every step passes. Which of the three parts of the proof (the translation, the solver, the build) have they now checked independently of your machine, and which do they still trust?
- 2026-12-11 — with deriving in place, one part of the proof is still taken on trust whatever the verifier does. Which part, and what would close it?
- 2026-12-12 — a certificate is signed by a trusted CI workflow, but that workflow ran an old `sparkle` with a prover bug. Which check would catch it, and who would have to run that check?
- 2026-12-12 — in the forgery spec, why do the manifest and solver steps both pass even though the query is fake, and what does the `derived` step know that they don't?
- 2026-12-13 — a DSSE signature covers the payload's exact bytes, not its meaning. Why does that let us skip the canonical encoding that made ASN.1 attractive? And what would go wrong if a tool re-serialised the JSON payload, say with its keys reordered, before checking the signature?
- 2026-12-13 — the subject lists only the binary, by hash. Suppose someone downloads the binary and the certificate from different places. Which step tells them the two belong together, and what can't the signature tell them even when it passes?
- 2026-12-13 — `gh attestation verify` and `sparkle verify-cert` each check something the other can't. What does each one establish, and why does a consumer need both before trusting that nqueens' dropped checks were safe to drop?
- 2026-12-14 — the Rekor transparency log entry is public and append-only. What does it let a consumer catch that a valid signature alone would not, say if the workflow's signing identity were misused one day?
- 2026-12-14 — the tampered binary failed because its hash matched no attestation, not because the signature was bad. If someone instead edited the statement inside the bundle, say to claim a third dropped check, which check would catch it: `gh attestation verify`, `verify-cert`'s derive step, or both?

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
