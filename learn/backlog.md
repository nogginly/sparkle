# Questions still to write

Questions asked while Sparkle was built, kept because they test understanding. Each needs a fresh program proved against today's Sparkle before it becomes a page; some describe code as it was then. Remove a question when its page is written.

Add a question here, with its date, when one comes up that tests understanding. Leave the answer out, so that the list does not give it away. "Ex 7" is the seventh exercise of the model experiment.

## Actors and messages

- **Order between a parent and its children** (2026-12-17). A parent posts `expanded` to a master before it starts its children, which post `done`. Which chain of messages guarantees that the master counts the `expanded` first?
- **A reply that never comes** (2026-12-25). An example posts to an actor that should reply; the actor has a bug and never does, and the example has no `|done|`. What does `sparkle spec` report, and why?

## Blocks, control flow and narrowing

- **An assignment moved out of a condition** (2026-12-17). `if (v = a) && v > 0` may be written `v = a`, then `if v && v > 0`. Why can't `if ready && (v = a) && v > 0` be rewritten the same way?
- **`unless` and its body** (2026-12-17). `unless c` with no `else` narrows `x` inside `c`, but not in its body. Why can't the body use `x` as an `Int64`?
- **Two sorts, one order** (2026-12-22, ex 2). Words are sorted by name, then by descending count. Why must the sort by name come first, and what would swapping them print?

## Integers and conversions

- **A conversion that passes both tests** (2026-12-17). A checked conversion tests the round trip and the sign. Is there one that passes both and is still wrong?

## Contracts

- **A rule broken for one line** (2026-12-19). In a method that does `@items << x`, then `@promised -= 1`, swap the lines. Would a rule checked at every change of a field still fail partway through?
- **`expects`, or a `nil`** (2026-12-24, ex 6). `average(xs)` divides by `xs.size`. Is "not empty" an `expects`, or a test that returns `nil`? What must you know of its callers to decide?
- **A deposit that forgets** (2026-12-25). With `maintains @balance >= 0` and `expects amount >= 0`, the body of `deposit` says `@balance = amount`. Does `prove --strict` complain? Which clause would catch it?
- **No unproved checks, and a wrong sum** (2026-12-24, ex 7). A program reports "0 unproved". Why does that say nothing about whether its sums are right?
- **What a `swap` promises** (2026-12-26, ex 7). `swap` guarantees `result == (old(@items.size) >= 2)`, and was proved while it left the two values in their old order. What could a `guarantees` say that this version breaks?
- **A clause with room in it** (2026-12-26, ex 7). `_binary` guarantees `stack.size <= old(stack.size)`. A version that leaves an operand behind is still proved. Why, and how would you tighten the clause?
- **A rule that says nothing of the end** (2026-12-26, ex 8). A producer maintains `@next == @acknowledged + @in_flight + 1`, which is proved. One that stops at 99 of 100 passes every proof too. Why, and what catches it?
- **Two totals** (2026-12-26, ex 8). `Printer.finish(total)` prints the total it is given, though the printer keeps `@total`. Which one-line `expects` ties them together, and is it proved at the send?
- **What `modifies` alone tells a caller** (2026-12-30, set2 ex 7). A method has `modifies @tail`, and no `guarantees` about it. What does a caller know of `@tail` after the call, and what of the fields the line leaves out?
- **What a `drop` promises** (2026-12-30, set2 ex 6). `_drop` removes the top of `@stack`. Which one clause makes the prover catch a version that removes nothing? Which wrong version still satisfies it, and what second line catches that one?
- **The third item down** (2026-12-30, set2 ex 6). `_swap` guarantees that the top two items have traded places and that the size is the same. A version that also zeroes the bottom item of a stack of three is still proved. Why, and what is missing?

## Capabilities and classes

- **`box` made `ref`** (2026-12-20). In [Children read through a `box`](capabilities/children-through-box.md), `count` takes a `box Node`. If it took a `ref Node`, which of the two calls would stop compiling, and why?
- **A `String` with and without a type** (2026-12-22, ex 2). Why does `key : val String = s.lower` compile without `consume`, while `low = s.lower`, then `counts[low]`, fails?

## Loops and invariants

- **What ends the loop** (2026-12-21). SPARK's pragma in a loop names only `I`. How does GNATprove know that `Length (Taken) = N` after it?
- **A checkpoint, and no passes** (2026-12-21). A checkpoint in `count.times do |i|` says `@taken.size == i + 1`. If `count` is 0, what is known of `@taken.size` after the loop, and does `maintains @taken.size == @count` still hold?
- **What a checkpoint does not catch** (2026-12-21). A loop starts where its clause is already false, and its condition is false, so it runs no pass. Which notices: a clause at the top of the body, or one at its end?

## The prover

- **`shift!` in place of `shift?`** (2026-12-20). In [What `push` and `shift?` must say](prover/push-and-shift.md), suppose `take` used `@items.shift!`. What must the prover know before the call, and where would that come from?
- **A caller that must check first** (2026-12-24, ex 7). `apply` expects both operands to be within a bound, and its caller pops them off a stack. What must the caller do for those `expects` to be proved, and what should it do with a number that is too big?
- **Equal integers, equal arrays** (2026-12-25). After `expects xs == ys`, the prover may remember that two integers are equal, but not two arrays. Why?
- **A helper that cannot reach you** (2026-12-26, ex 7). After `@stack.push(n)`, the prover still knows `@lines.size`, an array of `String`. What would you add to `Stack` to make it forget?
- **The method you name, and the one that runs** (2026-12-26, ex 8). A trait's `grow` guarantees `result <= 10`, and a type that includes the trait defines `grow` again. What may a caller that holds the trait rely on?
- **A clause about the receiver's desk** (2026-12-26, ex 8). `expects @in_flight > 0` on a handler is never proved at the `<~`. Why not, and why keep it?

- **`is`, and a ring of floats** (2026-12-29). `guarantees @s.last? is item` in a `Ring(T : val)` is proved. A caller then writes `Ring(Float64)`, and the same clause is `not covered`. What value makes the difference, and why does it matter to a proof of code that never mentions it?
- **An index with an effect** (2026-12-29). `@c[next_index]! += 1` reads one slot and writes one slot. How many times must `next_index` run, and what goes wrong with one more?

- **A value the loop never reaches** (2026-12-30). A loop `while n <= last` keeps `maintains total <= n - first`, and `prove` answers `counterexample, when first = 1, last = 1, n = 3, total = 2`. The loop stops at `n = 2`. Is the prover wrong, and what one clause settles it?

## Certificates

- **A statement written afresh** (2026-12-15). Suppose `verify-cert` re-encoded the parsed statement in one fixed form before it checked the signature. Which attack would that let through?
