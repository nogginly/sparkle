# Contracts

A method states what it `expects` of its caller and what it `guarantees` in return; a type, a loop or a block states what it `maintains`. Each clause is checked when the program runs.

```crystal
class Account
  maintains @balance >= 0

  @balance : Int64 = 0

  def ref deposit(amount : Int64)
    expects amount > 0
    guarantees @balance == old(@balance) + amount

    @balance += amount
  end

  def ref withdraw(amount : Int64) : Int64
    expects amount > 0, amount <= @balance
    guarantees result == amount

    @balance -= amount
    amount
  end

  def balance : Int64
    @balance
  end
end

actor Main
  def self.new(env : Env)
    account = Account.new
    account.deposit(100)
    taken = account.withdraw(30)
    env.out <~ print("took #{taken}, left #{account.balance}")
  end
end
```

```text
took 30, left 70
```

## Clauses

| Clause | Written | Checked | A failure means |
|---|---|---|---|
| `expects cond, …` | first lines of a `def` or `on` | on entry | the caller broke the contract |
| `guarantees cond, …` | after any `expects` | on each normal return | the method broke its promise |
| `modifies place, …` | after any `guarantees` | on each normal return | the method changed something that it does not list |
| `maintains cond, …` | first lines of a `class`, `struct` or `actor` | after each constructor, public `ref` method and message handler | the type broke its own rule |
| `maintains cond, …` | first lines of a `while`, `until` or `loop do` body | each time the loop tests its condition | the loop broke its own rule |
| `maintains cond, …` | first lines of a block's body | at the start and end of each run of the block | the block broke its own rule |
| `maintains cond, …` | after statements of a loop's or block's body | where it stands, each time a pass or run reaches it | the loop or block broke its own rule |

- The body starts at the first line that is not a clause.
- Commas separate conditions; each is checked and reported on its own.
- A clause is not a call and takes no message: `expects x > 0, x < 10`, not `expects(x > 0, "too small")`. A failure quotes the condition's own text.
- In `guarantees`, `result` is the return value and `old(expr)` is `expr` before the body ran. `old` needs a `val` value, such as a number or `Bool`: write `old(@items.size)`, not `old(@items)`. It is worked out on entry even where the clause tests something first, so `i == 0 || @a[i]? == old(@a[i - 1]?)` stops the program when `i` is 0; `old(@a[i &- 1]?)` does not.
- A condition cannot use a call that can fail: write `xs[i]?`, not `xs[i]!`, as in `guarantees result is old(@items[0]?)`.
- A condition may call a method with a block. `expects cells.all? { |c| c < limit }` checks every element, so it costs a pass over the array each time it runs. So do `items.sorted? { |a, b| a < b }`, which says the order, and `items.includes?(x)`.
- A condition may use `&+ &- &*` and conversions of integers: `guarantees result == n.u8`, `guarantees @count == old(@count) &+ 1`. `sparkle prove` knows exactly what they give.
- A condition's own arithmetic is checked when it runs, as any code's is: `guarantees result + 1 > 0` stops the program when `result` is the largest value, and `sparkle prove` reports that as a counterexample. Prefer a form that cannot overflow, such as `result < limit` to `result + 1 <= limit`, or put the guard first: `b == 0 || a / b <= a`.
- `expects` is for what the caller must get right, not for what a user may type. A bound added only to make a proof pass stops the program on input that worked before.
- An unproved check is not a fault: it stays in the program and runs. Do not change what the program computes to be rid of one, as by wrapping with `&+` or by taking other bits of a random number.
- Between a program's own actors, `expects` is the right tool: `on square(n : USize)` with `expects n <= 100` is a promise the sender's code must keep, and `sparkle prove` checks it at each `<~`. Give the next actor the same clause, and the bound travels down the pipeline.
- Between actors that meet through an interface, put the clause on the interface's method. See [On an interface or a trait](#on-an-interface-or-a-trait).
- An `expects` that reads the actor's fields, `expects @in_flight > 0`, is about when a message is processed, not when it is sent, so at each `<~` it is `not covered`. That is no fault in your program: keep the clause, which runs with each message, and test the whole exchange in a spec. Where a rule can be a `maintains` instead, the prover can prove it.
- Do not repeat a type's `maintains` as an `expects` of its handlers or public methods. It already holds when they start, and the prover assumes it there. The copy proves nothing more, and is one more `not covered` line at each `<~`. Write only what the rule does not say: with `maintains @in_flight <= 5`, the handler needs `expects @in_flight > 0`.
- Do not turn an impossible state into a silent skip, as `if @in_flight > 0` around `@in_flight -= 1` does: a stray message then goes unnoticed. Write `expects @in_flight > 0`.
- A clause that the type already gives, such as `xs.size >= 0`, says nothing: a size is unsigned.
- `expects`, `guarantees`, `modifies` and `maintains` are reserved words.

## What a method leaves alone

`guarantees` says what a method did. `modifies` lists all that it may have changed, so that nothing else has:

```crystal
class Ring
  maintains @count <= @slots.size, @tail < @slots.size

  @slots : Array(Int32) = [0, 0, 0]
  @tail : USize = 0
  @count : USize = 0

  def ref push(item : Int32)
    expects @count < @slots.size
    guarantees @slots[old(@tail)]? == item, @count == old(@count) + 1
    modifies @slots[old(@tail)], @tail, @count

    @slots[(@tail + 1) % @slots.size]! = item rescue unreachable
    @slots[@tail]! = item rescue unreachable
    @tail = (@tail + 1) % @slots.size
    @count += 1
  end
end

actor Main
  def self.new(env : Env)
    Ring.new.push(7)
  end
end
```

The first line of the body is a bug. Both `guarantees` hold, and the program stops:

```text
main.spk:11:14: contract failed in Ring.push: modifies @slots[old(@tail)], @tail, @count: @slots[1] changed
```

- List fields, `@count`; whole arrays, `@slots`, or a parameter `xs : ref Array(T)`; and slots, `@slots[i]`, without `?` or `!`.
- List every field that the method changes. A forgotten one is reported: `modifies @credit: @stock changed`.
- An index is read after the body, as in `guarantees`. Where the method moves `@tail`, the slot it wrote is `@slots[old(@tail)]`.
- `push` on an array changes the slot after its last: `modifies @items[old(@items.size)]`. `pop!` changes the one that was last: `modifies @items[@items.size]`. After `shift!`, `unshift` and `delete_at!` every slot may differ: `modifies @items`.
- A slot written and then put back has not changed.
- For an object it says that the field holds the same object, not that the object is unchanged. The same goes for a hash.
- A debug build copies each array that is not listed whole, at each call. For an array of 100,000 elements that is some milliseconds; `--release` leaves it out, and so does `--prove` once it is proved.
- It cannot stand on a constructor, a handler, or a method of a trait or interface.

## Failure

A failed clause prints where it is and exits with status 1. Withdrawing 500 from the account above prints, on standard error:

```text
main.spk:14:25: contract failed in Account.withdraw: expects amount <= @balance
```

It is not an error that `rescue` can catch: a broken contract is a bug, not a case to handle. Output not yet written by `env.out` may be lost.

## Read-only

A condition sees `self` and the arguments as `box`, so it cannot change them. Calling a `ref` method in one is a type error:

```text
main.spk:5:20: receiver type is not a subtype of target type
    expects @lines.push(line) == None
                   ^
```

An `iso` argument or result cannot be read in a clause: seen as `box`, it is a `tag`. The exception is an `expects` that asks an `iso` argument for its `size` or `empty?`:

```crystal
class Grid
  maintains @cells.size == @rows * @width

  @cells : Array(Float64)
  @rows : USize
  @width : USize

  def self.new(rows : USize, width : USize, cells : iso Array(Float64))
    expects rows <= 1_000 && width <= 1_000 && cells.size == rows * width
    @rows = rows
    @width = width
    @cells = consume cells
  end
end

actor Main
  def self.new(env : Env)
    cells = recover iso do
      [1.0, 2.0] of Float64
    end
    Grid.new(1, 2, consume cells)
    env.out <~ print("made")
  end
end
```

```text
made
```

## Where each applies

| Method | `expects` | `guarantees`, `modifies` | `maintains` after it |
|---|---|---|---|
| `def` (`box`) | yes | yes | no: it cannot change `self` |
| `def ref`, public | yes | yes | yes |
| `def ref _helper` | yes | yes | no: a helper may leave the rule broken for its caller to restore |
| `def self.new` | its arguments only | `guarantees` only, without `result` or `old` | yes |
| none written | | | yes, after the default constructor |
| `on` | yes, when the message is processed | no: no caller sees its end | yes |
| `def name!` | yes | on normal return only | yes, if `ref`, and also when it raises |

```crystal
actor Counter
  maintains @count <= 10

  @count : Int32 = 0

  on add(n : Int32)
    expects n > 0
    @count += n
  end
end
```

Clauses on a method that yields or a `tag` method are not supported yet. See [limits](limits.md).

## Around a library

A library's method states no contract, so `sparkle prove` knows nothing of its answer. Wrap it in a method of your own, and mark that `trusted`:

```crystal
require "random"

class Cup
  @rand : Rand = Rand.new(7, 0)

  trusted def ref roll : USize
    guarantees result >= 1, result <= 6

    @rand.int(6).usize + 1
  end
end

class Player
  def ref score(cup : Cup) : USize
    guarantees result <= 5

    cup.roll - 1
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Player.new.score(Cup.new) <= 5}")
  end
end
```

```text
true
```

```prove
main.spk:7:29: guarantees result <= 6: trusted, checked when it runs
main.spk:17:5: overflow: proved, trusting Cup.roll
```

- The prover takes the `guarantees` as given. The program checks them each time, with `--release` too, so a wrong one stops it at the wrapper, not somewhere in a caller.
- A clause with `all?` goes through the whole array at each call. The report says so.
- Write only what the library promises. To cover what it may do wrong, test its answer instead: `return 1 if n > 6`. Then the clause is proved, and needs no trust.
- Keep the wrapper small, in a type of its own with no `maintains`: just the call and the conversion.
- It is not for your own code that is hard to prove. `--strict` fails for a `trusted` method that calls no library, or that is proved anyway.
- `trusted` goes before `def` only. A handler cannot have it: let it call a `trusted def`.

## On an interface or a trait

Write the clauses on the lines after the abstract method, which has no `end`:

```crystal
interface tag Sink
  abstract on put(count : USize)
    expects count <= 10
end

actor Small
  include Sink
  @out : OutStream

  def self.new(out : OutStream)
    @out = out
  end

  on put(n : USize)
    @out <~ print("got #{n}")
  end
end

primitive Feed
  def send(sink : Sink, n : USize)
    expects n <= 5
    sink <~ put(n)
    sink <~ put(n * 2)
  end
end

actor Main
  def self.new(env : Env)
    Feed.send(Small.new(env.out), 4)
  end
end
```

```text
got 4
got 8
```

```prove
main.spk:22:5: expects count <= 10 of Sink.put: proved
main.spk:23:5: expects count <= 10 of Sink.put: proved
```

- Write `include Sink`. A type that includes the interface takes its clauses, and checks them when it runs. One that only has the right methods still fits, but checks nothing.
- `guarantees` are taken as well as the method's own. An `expects` of the method's own **replaces** the interface's, so repeat any bound it still needs: `expects n <= 10, @open`.
- Its own `expects` may ask less than the interface does, not more. The prover reports it at the method: `expects n <= 3 allows all that Sink.put does: counterexample`. One that reads the actor's fields is `not covered` there.
- A trait's default methods pass their clauses on in the same way to a type that defines them again.
- A caller may rely on the interface's `guarantees`. The proof then says `proved, assuming every other Sink.size`, and `--prove` keeps the check.
- If the interface states no `expects`, the prover checks each type's own at every call, and one it cannot prove is `not covered`.

## On a loop

A type's `maintains` may be broken in the middle of a method, as long as it holds again at the end. A `_` helper called in the middle can put it right; the prover then does not let the helper take the rule for granted, so say in its `guarantees` what it leaves true. Do not call a public method, or hand `self` to another object, while the rule is broken: `sparkle prove` reports it, as `maintains @a == @b before T.touch`.

The rule must also hold where a public `ref` method raises, as the caller may rescue the error and use the object again. So let what can fail come before the first change:

```crystal
class Span
  maintains @low <= @high

  @low : UInt64 = 0
  @high : UInt64 = 0

  def ref set!(low : UInt64, high : UInt64)
    raise if low > high
    @low = low
    @high = high
  end
end
```

A `maintains` at the top of a body holds before and after each step of that body: for a type, each method; for a loop, each pass.

```crystal
class Counter
  @n : USize = 0
  @items : Array(Int32) = [] of Int32

  def ref fill
    while @items.size < 5
      maintains @n <= 3 * @items.size
      @items << 1
      @n += 3
    end
  end
end
```

- It is checked on entry, before the first test of the condition, and again before each later test, including after a pass that `next` ends early.
- `break`, `return` and `raise` leave mid-pass without a check.
- A condition sees the locals, parameters and fields in scope. `old` and `result` are errors in it, and so is an assignment.
- A failure reads `main.spk:7:17: contract failed in Counter.fill: maintains @n <= 3 * @items.size`.

## In a block

A block's `maintains` holds before and after each run of the block, in any block: one given to `each` or `times`, to `map`, or to your own method that yields.

```crystal
class Tally
  @positives : Int32 = 0

  def ref count(xs : Array(Int32))
    xs.each do |x|
      maintains @positives >= 0
      @positives += 1 if x > 0
    end
  end
end
```

- It is checked at the start of each run, and at its end, including after `next`. `break`, `return` and `raise` leave without the end check. A block that never runs is never checked.
- The block's value is kept: `map`'s block still gives each element.
- A clause at the top cannot name the block's parameters (`x` above): they are the same at both checks of a run, so an error says so. To name one, write the clause after the run's statements ([After statements](#after-statements)).

## After statements

A `maintains` after statements of a loop's or block's body is a checkpoint: it holds wherever a pass or run reaches it, as SPARK's `Loop_Invariant` does. Unlike one at the top, it may name the block's parameters.

```crystal
class Table
  maintains @taken.size == @count

  @taken : Array(Bool) = [] of Bool
  @count : USize

  def self.new(count : USize)
    @count = count
    count.times do |i|
      @taken << false
      maintains @taken.size == i + 1
    end
  end

  def size : USize
    @taken.size
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print(Table.new(3).size.string)
  end
end
```

```text
3
```

```prove
main.spk:2:13: maintains @taken.size == @count after Table.new: proved
main.spk:11:17: maintains @taken.size == i + 1 on first reaching it in the block at 9:5: proved
main.spk:11:17: maintains @taken.size == i + 1 on reaching it again in the block at 9:5: proved
dropped 0 of 0 arithmetic checks and 2 of 2 contract checks
```

- It stands at the top level of the body, after one or more statements: not inside an `if`. Consecutive `maintains` lines are one checkpoint, and a body has either a top group or a checkpoint, not both.
- A `next` before it is an error, since that pass would skip the check. `next` after it, and `break` anywhere, are fine.
- A block that ends with a checkpoint has the value `None`. For `map`, end with the value: `xs.map { |x| y = x * 2; maintains y >= x; y }`.
- `sparkle prove` starts the loop at the checkpoint. It proves the clause where the first pass reaches it. Then, assuming the clause there, it walks the rest of the body and the next pass up to the checkpoint, and proves it again. After the loop, the last pass reached the checkpoint. For `times`, the last run's `i` is `count - 1`, so the clause above gives `@taken.size == count`. A clause at the top cannot name `i`, so it cannot say this.

## Builds

| Command | Checks |
|---|---|
| `sparkle check`, `sparkle build`, `sparkle run` | every clause |
| `--release` | `expects`, and every clause of a `trusted` method; a loop's or block's `maintains` is dropped |
| `--release --contracts=all` | every clause |
| `--prove` (with any of the above) | as above, less the `guarantees` and `maintains` checks `sparkle prove` proves outright; `expects` stays, and so does a loop's or block's `maintains` that is not proved, even with `--release`. Needs z3 |

What `sparkle prove` relies on to prove a clause, and what it cannot model, is in [the prover](prover.md).
