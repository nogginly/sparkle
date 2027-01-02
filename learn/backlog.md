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
- **Tested, and still refused** (2026-12-30, set 2 ex 8). `if count <= item.count` is followed by `_sell(item, count, item.count)`, whose clause is `expects count <= available`. The prover refuses the call. Why, and which one-line change makes it proved?
- **A search in a jumble** (2026-12-31, set 2 ex 9). `place(x)` guarantees that the item before `result` is less than `x`, and that the item at `result` is not. Both are proved, and the type says nowhere that its array is sorted. How can the search be proved without that? On `[5, 1, 9]`, what may `place(1)` return, and is the promise kept?
- **The model and the machine** (2026-12-31). `prove` said that `n - i` in `(3...n).each { |i| … }` could not overflow, and with `n = 1` the program stopped there. The proof had no mistake in it: the prover took a range to run only while `i < n`, and Pony's counted down. What is a proof about, the program or a description of it? What would catch the next such gap?
- **The laziest sort** (2026-12-31). `sort` guarantees only that its result is in order. What is the laziest wrong body that keeps the promise? What second clause rules it out, and why is `includes?(x)` for one `x` not enough?
- **Rock, paper, scissors** (2026-12-31). `sorted?` checks neighbours, and a binary search relies on every pair. When does one follow from the other? For which comparison does it not, and what would a search do then?

- **The checksum that read nothing** (2026-12-31). A checksum's loop is changed to `while @bytes < 0`, so it never runs, and all 29 claims are still `proved`. Its clause was `@bytes != 0 || @hash == 0x811c9dc5`. Why does it hold? Which clause does not?
- **A size that will not stay** (2026-12-31). `n = s.size`, a call, then `s.size` again. For a `String` the prover knows that both are the same, and for a `ref String` it does not. What does the capability tell it?

- **Proved, but not yet** (2026-12-31). `n`'s method runs `s = Stops.new(n)`, whose constructor stops the program if `n > 5`, then returns `n`. For a class, the caller may then rely on `n <= 5`. For an actor it may not. Why? Where may the same fact be used?
- **The total that always came out right** (2026-12-31). A bank asks for the balances with one transfer still unanswered, and in 450 runs it printed 4000 each time. When would it print less? What could the program say, so that a run need not be unlucky to show it?

- **The set that forgets** (2026-12-31). A sorted set's `add` empties the array, then adds `x`. The set is still sorted, `includes?(x)` holds, and all 30 claims are proved. Which one clause makes the proof fail? What wrong `add` would still pass it?

- **All proved, wrong tree** (2026-12-31). A calculator proves all its claims and passes 26 specs, yet reads `-7 / 2 * 2` with unary `-` binding looser than `/`. For which inputs does the value show it, and for which only the printed tree? What clause on a node could ever say it?

## Certificates

- **A statement written afresh** (2026-12-15). Suppose `verify-cert` re-encoded the parsed statement in one fixed form before it checked the signature. Which attack would that let through?

## Files and tools

- **A broken file nobody asked for** (2026-12-25). `scratch.spk` sits in `src/` and does not compile. `main.spk` has only `require "./stack"`. Does `sparkle run src` fail? What if the line is `require "./*"`?
- **The same words, another program** (2026-12-26). The formatter compares its output with the original before it saves: the words in order, and the syntax trees. Why are the words not enough? Compare `f (x)` with `f(x)`.
- **Two methods that keep each other alive** (2026-12-27). `lint` reports a private `_helper` that only calls itself as never called. Two private methods that only call each other go unreported. Why is the second harder to find?
- **Two runs, one folder** (2026-12-31). `sparkle run a/src` and `sparkle run b/src`, at once and from one directory, both built `.sparkle/bin/src`. What could the first print? Why did running each alone never show it?
- **An assumption left behind** (2026-12-31). To read `expects n == 0 || s.contains("x")`, the prover takes `n` as not 0 while it reads the right side, which it cannot model. It once gave up there and kept the assumption. What could it then "prove" of `100 / n`? Why is a wrong `proved` worse than a wrong `counterexample`?
- **The array you were lent** (2026-12-31). `all(words : box Array(String))` loops while `i < words.size` and calls a method that says `modifies @lines`. `words` is `box`, so nobody can change it through that name. Can it shrink during the loop?
- **The flag and the break** (2026-12-31). A loop runs `while j < words.size`, and sets `found = true` just before a `break`. After it, `found ? j + 1 : j` has a counterexample, `found = true, j = words.size`. How does `maintains !found`, a line that says nothing of `j`, rule it out?
- **The answer nobody read** (2027-01-01). Two schedulers print the same right lines. One works out every job's result first, then sends the jobs to workers; the other waits for each answer. What would you change in the worker to tell them apart? What did `proved` say of the first?
- **No item lost** (2026-12-31). `add(x)` promises that the table is in order, that its size grows by one, and that every score in it is `x` or was there before. Write an `add` that overwrites a neighbour with `x` and keeps all three promises. What must a fourth say?
- **A block that shrinks its array** (2027-01-01). `xs.map { |x| ... }` gives as many items as `xs` has. When does it not? Name two blocks.
- **What the number counts** (2027-01-01). A plan works out batches of jobs and keeps `@high_water`, the size of the largest. `guarantees @high_water <= 2` is proved. Why does it not say that at most two workers run at once? Where would a count that does say it go up, and where down?
- **The job nobody counted** (2027-01-01). A scheduler keeps `maintains @running <= 2`, but sends one worker its job without `@running += 1`. Does the clause notice? Its handler for the answer says `expects @running > 0`, then takes one away. When does that notice?
- **Shown before it was done** (2027-01-01). `getter name`, and only the constructor sets `@name`. Why may the prover take two reads of `job.name` for the same? The constructor calls `shelf.look(self)`, then sets `@name` again. What did the shelf see?
- **The program with no arguments** (2027-01-01). `i` starts at 1, and the loop `while i < env.args.size` says `maintains i <= env.args.size`. The prover finds a counterexample on entry, `env.args.size = 0`. When does a program get no arguments at all, not even its name? Which clause says what the loop needs?
- **A value or an error** (2027-01-01). Eight methods each promise `result.node.nil? || result.error.nil?`. Where could the promise be written once? What must the constructor then say, and who pays for it?
- **The loop that said nothing** (2027-01-01). A method promises `@error == old(@error) || @error != ""`. Every call in it keeps that promise, and the prover still finds a counterexample, because a loop in the middle does not mention `@error`. Why can the prover not look inside the loop and see? Where does the missing clause go, and how does it speak of the value from before, when `old` is not for loops?
- **One bug for each net** (2027-01-01). Nine bugs are planted in a calculator. Its specs catch eight, its proofs three, and together they catch nine. The one that the specs miss gives `Evaluation.new(1, operand.error)`. Which clause stops it, and why does no example show it?
- **The promise that was deleted** (2027-01-02). A parser promises `@at <= @text.size, @at >= old(@at)`. The second clause has a counterexample, so its author deletes it, and the report says 160 proved, 0 unproved. Which planted bug can now pass the prover that could not before? What did the loops need to say?
- **160 proved, and wrong** (2027-01-02). In a calculator where everything is proved, `@error = error` becomes `@error = nil`, and everything is still proved. Which clause of `Evaluation.new` is missing, and what does "0 unproved" really claim?
- **Who speaks for the method?** (2027-01-02). `def ref advance : Level` moves `@at` and returns a `Level`, whose type says `maintains @n <= 100`. Under `--strict` that rule counts as a contract for `def read : Level`, but not for `advance`. What does the caller of each know after the call, and what is still unsaid?
- **The referee's blind spot** (2027-01-02). The hunt proves random programs, then runs each 200 times to see whether a proved check ever stops one. Which kind of prover mistake does it never find, however many programs it writes? Name one that the prover and the running program would share.
- **Ten proofs about nothing** (2027-01-02). A method says `expects n > 5` and `expects n < 3`. Everything in it is proved. Can a run show the mistake? What should a tool ask z3 instead?
