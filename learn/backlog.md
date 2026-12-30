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
- **A state that was already ruled out** (2026-12-22, ex 3). `coin` always moves a machine to `HasCoins`. `select` rejects a machine with no coins, then one whose state is not `HasCoins`. Can the second test ever reject anything? What would an exhaustive `case … in` have shown?
- **An `ensure` that hides a failure** (2026-12-23). `save(s)` runs `@n = s.i32!` in a `begin` whose `ensure` adds 1 to `@tries`. It once compiled with no `!` in its name. Why was that a warning sign?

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
- **Rules at the door, or for life** (2026-12-21, ex 1). A constructor `expects` each of three scores to be within 0 and 100. What does `prove` say of the sum `@a + @b + @c` in another method, and why does the type need a `maintains` as well?
- **Asking more, asking less** (2026-12-26). A handler of the interface `Sink` expects `n <= 10`. Why may an actor that includes `Sink` expect `n <= 20`, but not `n <= 3`?
- **A clause that changes hands** (2026-12-26). An interface has `abstract def height : USize`, then a `guarantees` line. Someone inserts `abstract def depth : USize` between the two. What changes, and does `prove` tell you?
- **True, and worth saying** (2026-12-27). `half(n : USize)` returns `n / 2`. Does `guarantees result <= n` say anything? Does `guarantees result >= 0`? What test tells them apart?
- **One clause, two methods** (2026-12-27). A type has `maintains @n <= 5`. Why does `guarantees @n <= 5` say nothing on `add`, yet something on `_add`?
- **Two promises that cannot both hold** (2026-12-27). A `trusted def` guarantees `result == 1` and `result == 2`. What could `prove` conclude about its callers, and what happens when the program runs?
- **Which half comes first** (2026-12-28). `guarantees b == 0 || a / b <= a` is proved. What does `prove` say with its halves swapped, and why?
- **Caught at home** (2026-12-28, set2 ex 2). A vending machine's `coin` drops the tea it holds. All of its own promises are proved, and `prove` complains only in `main.spk`. Which clause would catch the fault in `coin` itself?
- **Three clauses, or one line** (2026-12-29, set2 ex 2). `cancel` spends three `guarantees` to say that three fields did not change. `coin` says nothing of `@stock`. If `coin` also refilled the machine, would `prove --strict` notice? Would `modifies` have done the work of the three, and why is it safer to forget a field there?
- **`old` in an index** (2026-12-30). A stack's `push` says `modifies @items[old(@items.size)]`, and its `pop!` says `modifies @items[@items.size]`. Why does only one need `old`? In a ring whose `push` moves `@tail`, what does `modifies @slots[@tail]` promise by mistake?

## Capabilities and classes

- **`box` made `ref`** (2026-12-20). In [Children read through a `box`](capabilities/children-through-box.md), `count` takes a `box Node`. If it took a `ref Node`, which of the two calls would stop compiling, and why?
- **A `String` with and without a type** (2026-12-22, ex 2). Why does `key : val String = s.lower` compile without `consume`, while `low = s.lower`, then `counts[low]`, fails?
- **Two names, one stack** (2026-12-23, ex 4). After `a = Stack.new`, `b = a` and `b.push(1)`, is `a.pop` proved? What if the second line is `b = flag ? a : Stack.new`, or if `a` is passed to another method between the `push` and the `pop`?
- **Halfway through, in place** (2026-12-30). Suppose `select_in_place` moved elements as it went. On `[1, 2, 3, 4]` its block rejects 1, accepts 2 and 3, then fails on 4. What does the array hold, and how does the real one avoid it?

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

## Files and tools

- **A broken file nobody asked for** (2026-12-25). `scratch.spk` sits in `src/` and does not compile. `main.spk` has only `require "./stack"`. Does `sparkle run src` fail? What if the line is `require "./*"`?
- **The same words, another program** (2026-12-26). The formatter compares its output with the original before it saves: the words in order, and the syntax trees. Why are the words not enough? Compare `f (x)` with `f(x)`.
- **Two methods that keep each other alive** (2026-12-27). `lint` reports a private `_helper` that only calls itself as never called. Two private methods that only call each other go unreported. Why is the second harder to find?
