# Spike: proving the absence of runtime errors

A plan for roadmap step 7, brought forward. The question it answers: can Sparkle prove, before a program runs, that its checks never fail, as SPARK does at its Silver level?

## What "Silver" means here

Every check that can stop a Sparkle program at run time becomes a proof obligation:

| Check | Comes from | Obligation |
|---|---|---|
| Overflow, division by zero | `+ - * / %`, unary `-`, `to_u8` and friends | the result fits the type; the divisor is not zero |
| `expects` | a method's clause | every caller establishes it |
| `guarantees` | a method's clause | the body establishes it |
| `maintains` | a type's clause | the constructor establishes it; each public `ref` method and handler keeps it |

Each obligation ends in one of four verdicts: **proved**, **counterexample** (with the values that break it), **unknown** (the solver gave up), or **not covered** (a construct the spike cannot model yet).

## How it works

```mermaid
flowchart TD
    S["Sparkle source"] --> R["Type-check rounds<br/>(as for checked arithmetic)"]
    R --> W["Walk each method:<br/>assume expects and maintains,<br/>follow each path"]
    W --> O["One SMT-LIB query per obligation"]
    O --> Z["z3"]
    Z --> V{{"unsat?"}}
    V -- yes --> P["proved"]
    V -- "sat" --> C["counterexample,<br/>from z3's model"]
    V -- "unknown" --> U["unknown"]
    style S stroke:#1565c0,stroke-width:3px
    style P stroke:#2e7d32,stroke-width:3px
    style C stroke:#c62828,stroke-width:3px
```

1. **Types** come from the rounds that checked arithmetic already runs: every integer operation knows its type.
2. **One method at a time.** A method assumes its `expects` and the type's `maintains`. A call to another method assumes that method's `guarantees`; its body is not looked at. This is how SPARK and Dafny scale.
3. **Paths.** The walk follows each branch of an `if`, `case` and `&&`, carrying the conditions that lead there. At each check, it asks z3 whether the check can fail under those conditions.
4. **Integers** are mathematical integers with range facts (`0 <= x <= 255` for a `UInt8`). SPARK and Why3 do this, and it keeps the solver fast; bit-vectors are exact, but slow on multiplication.
5. **Arrays** are their `size`: a natural number that `<<` raises by one and a successful `shift?` lowers by one. Their contents are not modelled.
6. **z3** runs as a process, reading SMT-LIB text on standard input. It installs from the system's packages or from the `z3-solver` wheel. Why3 was weighed and set aside: it needs OCaml and adds a layer the spike does not need.

### An example

```crystal
on deposit(amount : Int64, from : Account, teller : Teller)
  expects amount > 0
  @balance += amount
```

The query for the overflow check, in outline:

```lisp
(declare-const balance Int)
(declare-const amount Int)
(assert (and (<= -9223372036854775808 balance) (<= balance 9223372036854775807)))
(assert (and (<= -9223372036854775808 amount) (<= amount 9223372036854775807)))
(assert (>= balance 0))          ; maintains
(assert (> amount 0))            ; expects
(assert (> (+ balance amount) 9223372036854775807))   ; the check fails
(check-sat)                      ; sat: a counterexample
```

z3 answers `sat`, with a balance near the maximum, and the report reads:

```text
main.spk:23:5: overflow may happen: @balance += amount
  when @balance = 9223372036854775807, amount = 1
```

That is a correct finding. The fix is the programmer's: a ceiling in `expects` or `maintains`, or a wider type.

## What the spike will run on

| Program | Expected |
|---|---|
| `examples/contracts` (a counter and a stack) | mostly proved |
| `bench/savina/bank_transaction`, `Account` | `transfer` proved; `deposit` a counterexample, as above |
| `bench/savina/bounded_buffer`, `Manager` | `@promised -= 1` in `data` a counterexample: it is safe only because of the protocol between actors, which one actor's proof cannot see |

The last two are the interesting results: they show where per-method proof stops and where a program needs more contract to be proved.

## Not in the spike

- **A yielding method that assigns a field.** It is an error before `prove` is reached ("not supported yet"). One that calls a method to change a field is proved.
- **Messages between actors.** A message handler is proved alone; what one actor promises another is not modelled.
- Floats, strings, generics, array contents, `yield` methods before inlining.
- **Removing checks** that are proved. That is the payoff (nqueens pays about 35% for its checks), but it changes generated code and comes after the spike reports.
- Gold level: proving `guarantees` that describe what a method computes, beyond the absence of errors. The machinery is the same, so `guarantees` are proved where the spike can, but the targets are not chosen for it.

## Steps

1. A command, `sparkle prove PATH`, that runs the rounds and prints one line per obligation.
2. Straight-line methods: assignments, arithmetic, `expects`, `maintains`, `guarantees` with `old`.
3. Branches and early `return`.
4. Calls: assume the callee's `guarantees`.
5. Arrays' `size`, `<<` and `shift?`.
6. Run on the three targets, and write the findings into this document.

Each step ends with specs, and the spike's code stays on its branch until the findings are read.

## Findings so far

### Step 1: straight-line methods

`sparkle prove` exists, and walks each method until a branch, loop, jump or block.

| Program | Proved | Counterexample | Not covered |
|---|---|---|---|
| `examples/contracts` | 7 | 1 | 6 |
| `bench/savina/bank_transaction` | 5 | 6 | 4 |
| `bench/savina/bounded_buffer` | 0 | 8 | 11 |

1. **The predictions held.** `Account.deposit`'s `@balance += amount` fails at `@balance = 9223372036854775807, amount = 1`; `withdraw`, with `amount <= @balance`, is proved, as are its `guarantees`. The bounded buffer's `@promised -= 1` fails at `@promised = 0`, in `data` and in `exhausted`: the protocol keeps it positive, and one handler's proof cannot see the protocol.
2. **A gap the tests never hit.** The bank's `Account.new` breaks `maintains @balance >= 0` when given a negative balance: it has no `expects balance >= 0`. The runtime check would catch it, but only on the run that passes one.
3. **Counters are noise.** `@completed += 1` on a `USize` fails at `USize::MAX`. True for one method alone, unreachable in practice: it would take 2⁶⁴ messages. Most of the buffer's counterexamples are these. A bound in `maintains` would prove them, at the cost of writing it; or the report could group them.
4. **Wrapped inputs.** The bank's `transactions.i64 * 1_000` overflows for a large `transactions`, which comes from the command line through a wrapping `.i64`. A real finding: `to_i64` would have stopped at the conversion instead.
5. **Calls in a class cost precision.** A call on another object may change a class's fields through an alias, so the prover forgets them; a check after it can fail with no named values to show. An actor's fields change only through its own methods, so an actor keeps them. The declared types now narrow this for classes: a call that cannot reach this object's type leaves its fields known, and one that can reach an array of the same type makes a shared array of an actor unknown too (docs/step1-spec.md, *Calls on other objects*).
6. **Branches and loops cover most of the rest.** Every "not covered" in the three programs is an `if`, a `while`, an inlined loop or a block. Step 3 is where the coverage comes from.

### Step 3: branches and early `return`

The walk follows `if`, `unless`, the ternary, `case` and `return`; a `raise` ends its path.

```mermaid
flowchart TD
    C["if a < 255"] --> Y["then arm<br/>assumes a < 255"]
    C --> N["else arm<br/>assumes not (a < 255)"]
    Y --> J{{"both arms live?"}}
    N --> J
    J -- yes --> M["join: each arm's facts under its guard;<br/>a field takes (ite guard then else)"]
    J -- "one ended" --> K["keep the live arm,<br/>assume its guard"]
    style C stroke:#1565c0,stroke-width:3px
    style M stroke:#2e7d32,stroke-width:3px
```

1. **An arm is walked under its guard**, so `a + 1` in `if a < 255` is proved for a `UInt8`.
2. **After the branch**, what each arm learned holds under that arm's guard, and a field each arm set takes the value its guard selects.
3. **An arm that returns or raises** ends its path. A `return` proves the `guarantees` and `maintains` there, reported with "(return at L:C)". After the branch, the walk assumes that path was not taken, so `raise if a < 1` lets `a - 1` be proved.
4. **A `case`** guards each `when` with its patterns where they compare the subject with a literal, and with an unknown flag otherwise, such as a type pattern. Earlier `when`s are negated, and so is every `when` for the `else`.

| Program | Proved | Counterexample | Not covered | Step 1 |
|---|---|---|---|---|
| `examples/contracts` | 7 | 1 | 6 | 7 · 1 · 6 |
| `bench/savina/bank_transaction` | 5 | 6 | 3 | 5 · 6 · 4 |
| `bench/savina/bounded_buffer` | 1 | 13 | 10 | 0 · 8 · 11 |

1. **Coverage moved less than step 1 predicted.** Branches were rarely the last obstacle. Behind each one sat a loop, a block (`each`) or an inlined `shift?`, and those stop the walk just as before. The buffer's `produce` is now walked to the end: its `% 1_000` is proved, and its hash's `*` and `+` overflow, as they can.
2. **`if x = @a.shift?` is a loop.** `shift?` is inlined from a yielding method, so the walk meets a loop it cannot see in the source. The report names the line and says "in an inlined method", since the inlined copy's column means nothing to a reader. Step 5, which models `shift?` as a size that goes down by one, lifts this.
3. **The counters remain the bulk.** Of the buffer's 13 counterexamples, 6 are a counter or a sum at the type's maximum.

### Step 4: calls

A call proves what the callee `expects`, then assumes what it `guarantees`.

```mermaid
flowchart TD
    A["b = half(a)"] --> F{{"callee found?"}}
    F -- "no" --> H["result unknown;<br/>fields forgotten if it may change them"]
    F -- yes --> E["prove its expects,<br/>with its parameters bound to the arguments"]
    E --> S{{"a message, <~ ?"}}
    S -- yes --> R["result unknown:<br/>the handler runs later"]
    S -- "no" --> G["assume its guarantees:<br/>result, and old() as before the call"]
    style A stroke:#1565c0,stroke-width:3px
    style G stroke:#2e7d32,stroke-width:3px
```

1. **The callee is found** for a call on `self`, on a type (`Box.new`), or on a receiver whose type one more type-check round reports. `prove` asks for that round; `check` never runs it.
2. **A call on `self`** must also establish the type's `maintains`, which the callee assumes, and afterwards may assume that a public callee kept it. A helper called where the rule may be broken is proved without it.
3. **A message** proves the handler's `expects` at the send. Its `guarantees` describe a later moment, so the sender assumes nothing.
4. **A bare name** such as `release` is a call when the type has such a method. Steps 1 and 3 read it as an unknown value, so they did not forget the fields it may change. That was unsound, and is fixed.

| Program | Proved | Counterexample | Not covered | Step 3 |
|---|---|---|---|---|
| `examples/contracts` | 10 | 1 | 9 | 7 · 1 · 6 |
| `bench/savina/bank_transaction` | 6 | 6 | 3 | 5 · 6 · 3 |
| `bench/savina/bounded_buffer` | 1 | 13 | 11 | 1 · 13 · 10 |

1. **Every `expects` with only parameters in it is proved** at its calls, in the three programs: `deposit(100)`, `Stack.new(2)`, and the bank's `deposit` message from `transfer`.
2. **Another object's fields are the new wall.** `account.withdraw(30)` expects `amount <= @balance`, a field of `account`, which the caller cannot see. Proving it needs each object's fields modelled at the caller, and a call's `guarantees` about them (`deposit` raises `@balance`), and aliasing: two names for one object. That is the step from SPARK's Silver towards what Dafny does with frames, and beyond the spike.
3. **Sizes are the other wall.** `size < @limit` and the buffer's `@buffer.size` wait for step 5.

### Step 5: arrays, and code that may raise

An array is its size. `size` and `empty?` read it; `push`, `<<` and `unshift` add one; `pop!`, `shift!` and `delete_at!` take one away, and raise on an empty array or a bad index; `clear` empties it. Any other call on it forgets its size.

```mermaid
flowchart TD
    B["begin<br/>  @items.pop!<br/>  1<br/>rescue<br/>  @items.size<br/>end"] --> P["pop! may raise:<br/>keep the state where size = 0"]
    P --> N["normal end:<br/>size > 0, size - 1, value 1"]
    P --> R["rescue, from each kept state:<br/>value = size = 0"]
    N --> J["join under each path's conditions"]
    R --> J
    style B stroke:#1565c0,stroke-width:3px
    style J stroke:#2e7d32,stroke-width:3px
```

1. **Sizes belong to the array, not the name.** `shift?` is a prelude method, inlined as `y3_self = @idle` and then `begin y3_self.shift! rescue nil end`. The size goes down for every name that holds that array.
2. **`begin … rescue`** keeps the state at each point in the body that may raise: a partial call (`!`), `x[i]!`, or `raise`. The rescue runs from those states. A partial call outside a `begin` ends the path when it fails, as the method raises.
3. **An optional knows when it is present.** `nil` is absent and an array's element is present, so `if item = @buffer.shift?` takes its `then` branch exactly when the buffer was not empty. The narrowing marks its own type patterns so that the prover can trust them; a pattern a programmer writes keeps an unknown part.
4. **A one-expression method that cannot change its object**, such as `def size : USize`, is read in place, in code and in clauses. `guarantees size == old(size) + 1` is now proved.
5. **A call on `self` to a method that is not `ref`** keeps the fields: a `box` method cannot change them.

| Program | Proved | Counterexample | Not covered | Step 4 |
|---|---|---|---|---|
| `examples/contracts` | 15 | 1 | 3 | 10 · 1 · 9 |
| `bench/savina/bank_transaction` | 6 | 6 | 2 | 6 · 6 · 3 |
| `bench/savina/bounded_buffer` | 9 | 13 | 4 | 1 · 13 · 11 |

1. **The stack is proved**: its `maintains` after each method, and `push`'s and `pop!`'s `guarantees`.
2. **The buffer's `maintains @buffer.size + @promised <= @capacity` is proved** after every handler, and before each call to `release`. One hole remains: `release` is a loop, so its own proof is not covered, and the handlers rest on it.
3. **What is left is loops, blocks and other objects.** The buffer's four "not covered" are a `while` (`release`) and three blocks (`each`, `times`). The stack's caller could not yet see another object's fields; step 11 adds that.
4. **Its 13 counterexamples** are 7 counters and sums, 2 `@promised -= 1` that the protocol keeps safe, and 4 in the producer's hash, which can overflow.
5. **Aliasing is assumed away at entry.** Two fields are taken to hold different arrays. Within a method, an alias made there is followed.

### Step 6: what a proof rests on

A proof that takes a method's promise on trust says so. A promise is a method's `guarantees`, or the type's `maintains` after it. A method keeps its promises when its walk reached the end and each of them is proved soundly.

| Heading | Meaning |
|---|---|
| **proved** | nothing unproved is assumed |
| **proved, assuming T.m** | proved, if the methods named keep their promises |
| **unproved** | a counterexample, unknown, or not covered |

```mermaid
flowchart TD
    A["Counter.add<br/>maintains after: proved"] -- "assumes" --> F["Counter.fill<br/>a loop: not covered"]
    A -- "assumes maintains on entry,<br/>kept by every ref method" --> A
    F --> V{{"fill keeps its promises?"}}
    V -- "no: not covered" --> R["add: proved, assuming Counter.fill"]
    V -- "yes, once its loop is proved" --> P["add: proved"]
    style F stroke:#c62828,stroke-width:3px
    style P stroke:#2e7d32,stroke-width:3px
```

1. **Each obligation records the promises it took on trust.** These are a callee's `guarantees` and `maintains`, and the type's `maintains` on entry, which rests on every method that must keep it.
2. **Methods may rely on each other.** Every handler assumes `maintains` on entry and proves it on exit. That is induction, not a circle, so a group of methods that rely on each other keeps its promises unless one of them fails.
3. **The report names the root.** If `take` relies on `fill`, which relies on `grow`, and only `grow` is not proved, `take` reads "assuming Chain.grow".
4. **A failed check does not break a promise.** An overflow stops the program, so what comes after it is never reached. It is an unproved obligation of its own.
5. **Strict by default.** A promise counts as assumed whether or not the proof needed it. z3 can tell which facts a proof used, through its unsat core; that would loosen this later.
6. **A counterexample's values are the smallest.** Two versions of z3 may pick different values that break the same claim, as CI's 4.8 and a newer 5.5 did. A second pass asks z3's optimiser for each input as close to zero as it can, in the order the inputs are declared; this gives one answer on any version. It runs apart from the first pass, because once z3 optimises it does so for every later query, and then gave up on queries it otherwise proves. Where the optimiser gives up, as on the buffer's hash, which mixes `*` and `%`, the first pass's values stand.
7. **Counters are grouped.** `@f += 1`, whose only counterexample is the counter at its largest value, is listed under "unbounded counters", one line each. A sum, `@sum += x`, stays apart: a large `x` overflows it at once.

| Program | Proved | Proved assuming | Unproved | of which counterexample · not covered | Counters |
|---|---|---|---|---|---|
| `examples/contracts` | 15 | 0 | 4 | 1 · 3 | 0 |
| `bench/savina/bank_transaction` | 0 | 6 | 8 | 6 · 2 | 2 |
| `bench/savina/bounded_buffer` | 2 | 7 | 17 | 13 · 4 | 4 |

1. **The bank's proofs all rest on `Account.new`.** Its counterexample, a negative opening balance, means `maintains @balance >= 0` can fail from the start, so nothing that assumes it is proved outright. An `expects balance >= 0` on `new` would move all six to "proved".
2. **The buffer's rest on `Manager.release` and `Manager.start`**, a `while` loop and an `each`. Step 7 removes `release`.

### Step 7: loops

A `while`, `until` or `loop do` is now walked, not skipped. Its `maintains` is the loop invariant.

```mermaid
flowchart TD
    E["prove the clauses on entry"] --> F["forget what the body changes"]
    F --> A["assume the clauses and the condition"]
    A --> W["walk one pass"]
    W --> P["prove the clauses at its end and at each next"]
    P --> X["after the loop: assume the clauses and not the condition,<br/>joined with the state at each break"]
    style F stroke:#1565c0,stroke-width:3px
```

1. **One pass stands for all.** The body is walked once, from any state the clauses allow. That is induction: true on entry, and kept by a pass, so true at every test.
2. **Forgetting is the price.** The locals the body assigns, the fields when it calls a method that may change the object or assigns a field, and the sizes of arrays it changes get fresh values. Anything the loop does not touch keeps what was known.
3. **A forgotten integer keeps its type's bounds,** taken from the body's arithmetic when the variable was untyped before the loop (`i = 0`). Without them, `i += 1` failed with an `i` below the type's minimum.
4. **A counterexample names the pass's values.** `maintains i <= n` with `i += 2` fails with "when i = -1, n = 0": nothing says `i` is not negative, which is the clause to add. A value also known before the loop reads `@n in the loop`.
5. **A loop without `maintains` is walked too,** with nothing assumed. Its checks become counterexamples rather than "not covered", which points at the clause to write.

One line in the buffer shows the payoff. `Manager.release` loops while the buffer has room:

```crystal
while @buffer.size + @promised < @capacity
  maintains @buffer.size + @promised <= @capacity
  producer = @waiting.shift? || return
  producer <~ produce
  @promised += 1
end
```

Without the `maintains`, the pass forgets `@promised`, and its sum may overflow. With it, `release` keeps its promises, and no proof rests on it any more.

| `bench/savina/bounded_buffer` | Proved | Proved assuming | Unproved | of which counterexample · not covered |
|---|---|---|---|---|
| step 6 | 2 | 7 | 17 | 13 · 4 |
| loops walked, no `maintains` | 2 | 9 | 18 | 15 · 3 |
| with `release`'s `maintains` | 2 | 13 | 16 | 13 · 3 |

Every "assuming" now names `Manager.start`, whose `each` is a block. The bank and `examples/contracts` have no loops; their numbers do not change.

### Step 8: blocks

A block given to `each`, `each_with_index` or `times` runs in place, as a loop's body does, so it is walked as one. Its `maintains` holds before and after each run.

| | Loop | Block |
|---|---|---|
| Checked at run time | each test of the condition | the start and end of each run |
| Proved first | on entry | at the start of a run, when one happens |
| One pass or run assumes | the clauses and the condition | the clauses, and the parameters within their bounds |
| After it | the clauses, condition false | nothing ran, or the clauses |

1. **Walking is most of the gain.** The buffer's `Manager.start` needed no clause: its blocks only append to arrays, so the prover forgets three sizes and keeps the rest. Every "assuming" in the buffer is gone.
2. **"When a run happens" keeps it exact.** `xs.each` runs only when `xs` is not empty, so `maintains xs.size > 0` is proved at the start of a run, though `xs` may be empty before the call.
3. **Parameters have bounds.** `n.times do |i|` gives `i < n`, so `100 / (n - i)` is proved: no underflow, no division by zero. An element of an `Array(Int32)` lies within `Int32`, read from the receiver's type.
4. **Clauses cannot name parameters.** A parameter is the same at both checks of a run, so a clause such as `count == i` could not hold at both.
5. **Blocks given to yielding methods** (`map`, `select`, one's own) are left to step 9.

| Program | Proved | Proved assuming | Unproved | of which counterexample · not covered | Wrapping |
|---|---|---|---|---|---|
| `bench/savina/bounded_buffer`, step 7 | 2 | 13 | 16 | 13 · 3 | 0 |
| `bench/savina/bounded_buffer`, step 8 | 17 | 0 | 13 | 13 · 0 | 2 |
| `bench/savina/bank_transaction`, step 8 | 0 | 6 | 11 | 10 · 1 | 6 |

The buffer's thirteen include the four counters, the hash's arithmetic, which may overflow, and the protocol's `@promised -= 1`. The bank's new ones come from `Teller.start`'s blocks, now walked: `count.u64 - 1` underflows when there are no accounts, and `rand.int(n)`'s result is not known to be below `n`.

### Step 9: blocks given to yielding methods

A yielding method is copied into its caller, and each `yield` in the copy becomes a copy of the block. Each block copy now carries the block's clauses, so the prover sees every run.

```crystal
def twice
  yield 1
  yield 2
end

def ref m
  @total = 0
  twice do |x|
    maintains @total <= 2
    @total += x
  end
end
```

```text
p.spk:12:17: maintains @total <= 2 after a run of the block at 11:5, yield 1 of 2 in twice: proved
p.spk:12:17: maintains @total <= 2 after a run of the block at 11:5, yield 2 of 2 in twice: counterexample
```

1. **A run is a copy.** Each copy is proved at its start, from what is known there, and at its end and each `next`. `yield 1 of 2` names the copy when there are several.
2. **A loop in the method keeps the clauses between runs.** `map` yields inside a `while`. One pass of that loop may or may not run the block, so the loop holds the clauses under a hidden flag, "a run has happened": `(ran => clauses)` is its own `maintains`, reported as `between runs of the block at L:C`. Until the first run, what the block changes keeps its value from before the call, so the first run starts from there.
3. **The method can break the block's promise.** A yielding method that calls `reset` between two `yield`s changes what the clause reads. The second copy's start is a counterexample, which is where the fault is.
4. **A run that ends early** by `next` is proved there; one ended by `break` is not, as at run time.

The analogy is a relay race. Each runner (a run of the block) promises to hand the baton over intact; the track between handovers (the yielding method's own code) must not drop it either. Step 8 watched one runner at a time; step 9 also watches the track.

Neither benchmark gives a block with `maintains` to a yielding method, so their numbers do not change: the buffer stays at 17 proved, and the bank at 0 proved, 6 assuming.

### Step 10: unrolling small fixed loops

An invariant speaks for every pass at once, so it cannot say how many passes are left. This program is correct, but `@total <= 5` is not kept by a pass that starts at 5:

```crystal
def many
  5.times do |i|
    yield 1
  end
end

def ref m
  @total = 0
  many do |x|
    maintains @total <= 5
    @total += x
  end
end
```

The fix is to stop treating the loop as a loop. A block that runs a few fixed times, `n.times` with a literal `n` or `each` on a range with literal bounds, at most 8 runs and with no `break`, is walked once per run with its parameter fixed. Nothing is forgotten, so each run starts from exact values, as the two copies of `twice` did in step 9.

```mermaid
flowchart LR
  A["block_loop"] --> B{{"literal count ≤ 8, no break?"}}
  B -->|yes| C["walk each run, parameter fixed"]
  B -->|no| D["one run under the invariant"]
```

1. **The example is proved**, and `maintains @total <= 2` fails with `counterexample in run 3 of 5`: the run names where the clause first breaks.
2. **A check walked once per run is reported once**, with its worst verdict. The merge goes by the node checked, not by its position: `Work.busy(@work) % 1_000 + (@id * @items) + @made` holds three overflow checks that the report places at one column, and they stay three lines.
3. **`break` keeps the invariant.** After a `break` the later runs do not happen, so each run would need its own exit; the gain is small, and the rule stays simple.
4. **8 is arbitrary.** Each run adds its checks to the queries that follow, so the cost grows with the runs; 8 covers the small counts that clauses cannot describe, and a larger loop needs an invariant anyway.

The benchmarks have no such loops, so their numbers do not change.

5. **A constant counts as fixed.** `N.to_usize.times`, with `N = 5` in the type, unrolls as `5.times` does, and so does `C::N` from elsewhere. `times` counts in `USize` and a constant is an `Int32`, so the conversion is part of the pattern; it is seen through when the value fits. The prover now reads such a constant as its value everywhere, which also proves the conversion's own check.

### Step 11: a local object's state

A caller could not prove `stack.pop` after `stack.push(1)`: the callee's fields were unknown outside it. The prover now follows an object while every reference to it is one the walk can see. The rules are in the spec, *Local objects*. Findings:

1. **Walking beats summarising.** Most methods, like `push`, have no `guarantees`. Walking the callee's body at the call gives the exact state after it, at no cost in clauses, and the bounds (4 deep, 200 calls) keep it cheap: no example's `prove` takes noticeably longer.
2. **One owner of the state.** The fields live under the object, not the name, so two names for one object need no aliasing rule. Two objects are never mistaken for one, as each construction has its own.
3. **Losing track is the whole of soundness.** Any use the walk does not recognise ends the tracking. 420 random programs, about 30,000 calls with an `expects`, were compared with a model that ran them on every small input: no call proved could fail. With the losing step removed, the same test finds false proofs.
4. **Results.** `examples/contracts` goes from 16 proved to 19, `examples/packages` from none to 4, and `examples/unreachable` is proved outright. No example lost a proof.

### Step 12: wrapping arithmetic

The result of `&+ &- &*` was an unknown value, so `(@n &+ 1) % 6` was reported to overflow. It is now the exact sum, difference or product, wrapped into its type, and clauses may use these operators and conversions of integers. Findings:

1. **A clause's types come from the declarations** (`src/sparkle/clause_types.cr`). The type-check rounds never see a clause, and the prover's own table of types belongs to the caller when it reads a callee's clause.
2. **No verdict changed** in the repository's 52 programs. It helps code that divides or bounds a wrapped sum, as a die or a ring buffer does.

### Step 13: a clause's own arithmetic

The program checks the sums and conversions in a clause, but the prover read them as mathematics: `guarantees result + 1 > 0` was `proved`, and stopped the program at the largest value. A clause is now proved only when computing it cannot stop the program. The rules are in the spec, *A clause's own arithmetic*. Findings:

1. **A loop's types come from its locals' assignments** too, not only from the declarations.
2. **No proof lost in the repository.** 8 of its 52 programs have 28 sums in clauses, and none of the 577 proofs is lost.
3. **A size needs a bound.** 17 exercise programs lost three proofs, each `old(size) + 1` at the largest `USize`. All three are back with a size at most 2^63 - 1.
4. **Checked against every input.** 240 random clauses over two `UInt8`s, compared with all 65,536 inputs, agreed in both directions: 44 proved, 196 not.

## Conclusions

**Can Sparkle prove that its checks cannot fail?** For the code Sparkle compiles today, yes, with loops and blocks that state what they `maintain`. `examples/contracts`' stack is proved outright: its `maintains` after every method, `push`'s and `pop!`'s `guarantees`, and every `expects` at its calls. The machinery is SPARK's and Dafny's: one method at a time, contracts at the boundaries, and z3. It is about 1,200 lines of Crystal, and adds a few tenths of a second to `check`'s time on the benchmarks.

What stands between the benchmarks and a full proof, in order of what it would unlock:

1. **Missing contracts.** `Account.new` lacks `expects balance >= 0`, and the `deposit` handlers lack a ceiling. The prover finds these and the programmer adds them; that is the point of it.
2. **Counters.** Grouped, they are no longer noise. Proving them needs a bound in `maintains`, or a rule that a counter of 64 bits does not overflow, which is an assumption to make in the open, if at all.
3. **Objects a method did not make.** `account.withdraw(30)` is proved when the method made `account` (step 11). When it was passed in or read from a field, others may refer to it, and its state is unknown. Pony's capabilities could narrow this, as an `iso` object has one name.
4. **Protocols between actors.** `@promised -= 1` is safe because producers only send `data` when promised. One handler's proof cannot see that.
5. **Yielding methods that assign fields.** They are an error today, so neither run nor proved.

## Decisions

1. **Integers** are mathematical integers with range facts.
2. **Loops** are proved with an invariant (step 7). It is written `maintains`, as a type's is: a `maintains` at the top of a body holds before and after each step of that body, a method call for a type and a pass for a loop. Contract words stay verbs that read as a sentence with the body as subject.
3. **`sparkle prove`** is a command of its own, and the only one that needs z3. `sparkle check` keeps no dependency beyond the compiler linked into `sparkle`.
4. **No switch turns checks off.** Wrapping is chosen per operation, with `&+ &- &*` and Pony's conversions, so the unchecked code in a program can be listed for an audit. `prove` reports each wrapping operation beside its obligations, and `check --wrapping` lists them without a solver. Both read the source as written, so an operation in code the prover does not walk is listed too.
5. **The report has three headings**: proved, proved assuming, and unproved. It is strict at first: a promise taken on trust counts whether or not the proof needed it, and can be loosened later.
6. **Counters are grouped** under "unbounded counters", each still listed.
