# The prover

`sparkle prove src --strict` tries to prove that no arithmetic check and no [contract clause](contracts.md) can fail, and names each method that states no contract. It needs `z3`. Each check in its report has a verdict:

| Verdict | Means | What to do |
|---|---|---|
| `proved` | it cannot fail | nothing |
| `proved, assuming T.m` | it rests on promises that are not themselves proved | look at those first |
| `trusted`, `proved, trusting T.m` | it rests on a `trusted` method, which is [checked when it runs](contracts.md#around-a-library) | nothing |
| `counterexample, when …` | the values shown break it: a bug, a missing `expects`, or a missing `maintains` or `guarantees` | fix the code, or write the missing clause |
| `not covered` | the prover cannot model it; the check still runs | keep the clause if it is true, and test it in a spec |
| `unknown` | `z3` gave up | the check still runs: keep the clause if it is true, and test it in a spec |

The exit code is 1 when a check has a `counterexample` or is `unknown`. `not covered` alone leaves it 0, so read the totals too.

A method that takes or puts an item states three things: which item, how the indexes move, and what else changes. For a ring that reuses its slots:

- `push`: `guarantees @slots[old(@tail)]? is item, @count == old(@count) + 1`, `modifies @slots[old(@tail)], @tail, @count`
- `pop`: `guarantees result is old(@slots[@head]?), @count == old(@count) - 1`, `modifies @head, @count`

Without the `modifies` lines, a `push` that also overwrites the oldest item is proved.

## Sizes of arrays

A proof that reads an array's size drops its check only when no other reference can change that array: it is `iso`, `trn` or `val`, or a field the type keeps to itself.

```crystal
class Stack
  @items : Array(USize) = [] of USize # used only as @items.push, @items.size: kept to itself

  def ref push(x : USize)
    guarantees @items.size == old(@items.size) + 1 # dropped under --prove
    @items.push(x)
  end
end
```

A getter returning `@items`, `xs = @items`, or `@items = items` from a parameter shares the array, and the check stays.

A shared array's size is also relied on until something runs that could change it: a call, or a change to an array. Comparisons and arithmetic do not count, and nor do `size`, `[]` or `each` on an array, or a call to a primitive's method given only integers, `Log.note(c)`, which can reach no array.

```crystal
primitive Board
  def safe?(board : box Array(USize), col : USize) : Bool
    row = board.size
    board.each_with_index do |c, r|
      return false if c + (row - r) == col # row - r dropped: nothing runs in the loop
    end
    true
  end
end
```

## Wrapping

In code, as in a condition, the prover knows exactly what `&+ &- &*` give, wrapped into their type:

```crystal
class Ring
  @n : USize = 0

  def ref slot : USize
    guarantees result < 6
    (@n &+ 1) % 6
  end
end
```

```prove
main.spk:5:16: guarantees result < 6: proved
main.spk:6:5: overflow: proved
```

## Elements of arrays

An element of an array is any value of its type, unless a clause says otherwise. `a.all? { |x| P }` in an `expects` or a `maintains` says each element satisfies `P`, and the prover keeps that for each element the method reads, through `a[i]!`, `a[i]? || d`, `pop!` or `each`:

```crystal
primitive Board
  def safe?(board : box Array(USize), col : USize) : Bool
    expects col <= 4_294_967_295, board.size <= 4_294_967_295
    expects board.all? { |c| c <= 4_294_967_295 }
    row = board.size
    board.each_with_index do |c, r|
      return false if c + (row - r) == col # now dropped too: c is bounded
    end
    true
  end
end
```

A change keeps it when the prover can follow it: `push`, `<<`, `insert!` or `a[i] = v` of a value that satisfies `P`, a removal, or `clear`. A loop that writes elements needs the clause in its own `maintains`. A write to one shared array may change another that is the same array, so the prover forgets what it knew of every other shared array's elements; give an array that is only read the type `val` to keep them.

A method that returns an array can promise what is in it, and its callers rely on that:

```crystal
primitive Digits
  def make(n : USize) : Array(U32)
    guarantees result.all? { |d| d < 10 }
    out = [] of U32
    n.times do |i|
      maintains out.all? { |d| d < 10 }
      out << (i % 10).u32
    end
    out
  end

  def first!(n : USize) : U32
    xs = make(n)
    xs[0]! + 1 # dropped: every element is below 10
  end
end
```

A clause can also say what one slot holds, with `a[i]?`, `a.first?` or `a.last?`:

```crystal
class Scores
  @scores : Array(Int32) = [] of Int32

  def ref add(score : Int32)
    guarantees @scores.last? == score, @scores.size == old(@scores.size) + 1
    @scores << score
  end

  def ref swap(i : USize, j : USize)
    expects i < @scores.size, j < @scores.size
    guarantees @scores[i]? == old(@scores[j]?), @scores[j]? == old(@scores[i]?)
    x = @scores[i]! rescue unreachable
    y = @scores[j]! rescue unreachable
    @scores[i]! = y rescue unreachable
    @scores[j]! = x rescue unreachable
  end
end
```

- **After a loop or a call**, a slot holds what their clauses say, and is unknown otherwise.
- **Objects, and a type parameter `T`:** ask with `is`, as `guarantees @items.last? is item`. `==` on an object runs its own code. On a `T` it is proved unless the program uses the type with a float, an interface or an optional: a NaN is not itself.

- **New arrays:** the result of `sort`, `sort_by`, `reverse`, `map` and `clone` has the size of the array, one of `select` or `reject` at most that, and `xs.index(x)` is nil or below `xs.size`. So `guarantees result.size == @names.size` is proved for `@names.sort`. That the result is in order, or what is in it, is not known. Nor is its size when the block changes the array or holds a `break`.

## Unshared arrays

A local array stays unshared while only this method can reach it: a new array, or one a primitive's method made from plain values, until it is stored, assigned to another name, or passed to a call that may keep it. Calling a method that takes a block on it, `xs.select { … }`, does not share it, unless the method gives the array itself out. Passing it to a primitive's method that returns nothing, an integer, a `Bool` or a `String`, with plain values or arrays of integers as its other arguments, does not share it, and a field passed to such a method stays kept to itself. If the method takes the array as `box` or `val`, what was known of it stays known. A `recover` block's array is unshared from then on.

## After a loop

After a loop the prover knows two things: its `maintains` lines, and that its condition is false. Everything else that the loop changes is unknown, a counter included:

```crystal
primitive Sevens
  def count(first : USize, last : USize) : USize
    expects first >= 1, last >= first, last <= 1000
    guarantees result <= last - first + 1
    total : USize = 0
    n = first
    while n <= last
      maintains total <= n - first
      total += 1 if n % 7 == 3
      n += 1
    end
    total
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Sevens.count(1, 20)}")
  end
end
```

```text
3
```

```prove
main.spk:4:16: guarantees result <= last - first + 1: counterexample, when first = 1, last = 1, n = 3, total = 2; the loop at 7:5 may change `total`, and all it maintains of it is `total <= n - first`
```

`n = 3` cannot happen, as the loop stops at 2. But nothing written says so: `n > last` is all the prover has, and 3 is more than 1. When a counterexample shows a value that your loop never reaches, a `maintains` is missing, and that value names it. Say how far `n` gets, with `maintains total <= n - first, n <= last + 1`. Now all of it is proved. The same goes for `until` and `loop do`; changing the kind of loop adds nothing.

Where a loop changes something and no `maintains` of it says how, the line of the clause that fails names the loop and what it changes:

```crystal
class Scanner
  @at : USize = 0
  @error : String = ""

  def ref scan(text : String)
    guarantees @error == old(@error) || @error != ""
    modifies @at, @error
    while @at < text.size
      @error = "a tab" if text[@at]? == '\t'
      @at += 1
    end
  end
end
```

```prove
main.spk:6:16: guarantees @error == old(@error) || @error != "": counterexample; the loop at 8:5 may change `@error`, and no `maintains` there names it
```

Go to that loop, not to the clause. Here it must say the same as the `guarantees`. `old` is not for loops, so keep the value from before it: `was = @error` above the loop, and `maintains @error == was || @error != ""` in it. Now the clause is proved.

A loop that names it may still say too little. Then the line shows what it says:

```crystal
class Cursor
  @at : USize = 0

  def ref skip(text : String)
    expects @at <= text.size
    guarantees @at <= text.size, @at >= old(@at)
    modifies @at
    while @at < text.size
      maintains @at <= text.size
      break if text[@at]? != ' '
      @at += 1
    end
  end
end
```

```prove
main.spk:6:34: guarantees @at >= old(@at): counterexample, when @at = 1, @at in the loop = 0; the loop at 8:5 may change `@at`, and all it maintains of it is `@at <= text.size`
```

The promise is true, so do not delete it: add to the loop. With `start = @at` above it and `maintains @at >= start, @at <= text.size` in it, both are proved.

A flag set just before `break` needs a line too. `maintains !found` says that no pass ends with it set, so where it is set, the loop was left by the `break`, with `j < words.size`:

```crystal
class Finder
  def after(words : box Array(String), at : USize) : USize
    expects at <= words.size
    guarantees result <= words.size
    j = at
    found = false
    while j < words.size
      maintains j <= words.size, !found
      if (words[j]? || "") == ";"
        found = true
        break
      end
      j += 1
    end
    found ? j + 1 : j
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Finder.new.after(["a", ";", "b"], 0)}")
  end
end
```

```text
2
```

```prove
main.spk:4:16: guarantees result <= words.size: proved
main.spk:15:13: overflow: proved
```

An `overflow` whose counterexample is the largest value of a type, such as `at = 18446744073709551615` for `at + 1`, is seldom a limit of the prover. Say that it cannot be: `expects at < words.size`, or `expects at < USize.max_value`, on that method and on each that passes `at` along.

## Loops that call your methods

The prover does not look inside a method that a loop calls. It relies on what the method `guarantees`, and takes any field the method may change to be unknown. So a loop's `maintains` about a field needs a `guarantees` about the same field on each method it calls, and on each method those call:

```crystal
class Tally
  @seen : Array(Int64) = [] of Int64

  def ref add(n : Int64)
    @seen.push(n)
  end
end

class Journal
  @lines : Array(String) = [] of String
  @tally : Tally = Tally.new

  def ref run(words : Array(String)) : Array(String)
    @lines = [] of String
    i : USize = 0
    while i < words.size
      maintains @lines.size <= i # step adds at most one line
      step(words[i]? || "")
      i += 1
    end
    @lines
  end

  def ref step(word : String)
    guarantees @lines.size <= old(@lines.size) + 1
    if word == "note"
      @lines << word
    else
      @tally.add(1) # a Tally cannot reach @lines
    end
  end
end

actor Main
  def self.new(env : Env)
    lines = Journal.new.run(["note", "x", "note"])
    env.out <~ print("#{lines.size}")
  end
end
```

```text
2
```

```prove
main.spk:17:17: maintains @lines.size <= i after a pass of the loop at 16:5: proved
main.spk:25:16: guarantees @lines.size <= old(@lines.size) + 1: proved
```

Without the `guarantees` on `step`, the clause at line 17 has a counterexample, though it is true: write what is missing, and do not drop the clause.

A method that moves a position through a text needs the same care, and may call itself. Say that the position never goes back, and list it under `modifies`. `old` is not for loops, so a loop keeps the value from before it in a local:

```crystal
class Reader
  maintains @at <= @text.size

  @text : String
  @at : USize = 0

  def self.new(text : String)
    @text = text
  end

  # Passes over the groups that start here: `(a(b))(c)`.
  def ref groups
    guarantees @at >= old(@at)
    modifies @at
    start = @at
    while @text[@at]? == '('
      maintains @at >= start, @at <= @text.size
      @at += 1
      groups
      @at += 1 if @text[@at]? == ')'
    end
  end

  def at : USize
    @at
  end
end

actor Main
  def self.new(env : Env)
    reader = Reader.new("(()())()x")
    reader.groups
    env.out <~ print("stopped at #{reader.at}")
  end
end
```

```text
stopped at 8
```

All of it is proved. So a parser that reads nested text by calling itself needs no stack of its own.

A call on another object, `@tally.add(1)`, leaves your fields known when nothing that object's fields or the method's parameters can hold leads back to them. The prover reads that from their types. A `Tally` holds an array of `Int64`, so it cannot change `@lines`, an array of `String`; it could change another array of `Int64`. An interface, a function or a type parameter may hold anything, so a call on an object with one makes your fields unknown. An array of objects, `@items : Array(Item)`, keeps its size over `item.add(1)` unless an `Item` can lead to some array of objects.

A field that only constructors assign keeps its value through calls, so a bound stated once holds everywhere:

```crystal
class Grid
  maintains @width >= 1 && @width <= 4_294_967_295 # r × width + c fits a USize

  @width : USize

  def self.new(width : USize)
    expects width >= 1 && width <= 4_294_967_295
    @width = width
  end
end
```

## Objects

`sparkle prove` also follows an object your method makes, so it can prove that you use the object as its contracts ask:

```crystal
class Stack
  @items : Array(Int32) = [] of Int32

  def ref push(x : Int32)
    @items.push(x)
  end

  def ref pop : Int32
    expects @items.size > 0
    @items.pop! rescue unreachable
  end
end

actor Main
  def self.new(env : Env)
    stack = Stack.new
    stack.push(5)
    stack.pop
    stack.pop
  end
end
```

```prove
main.spk:18:5: expects @items.size > 0 of Stack.pop: proved
main.spk:19:5: expects @items.size > 0 of Stack.pop: counterexample
```

- It knows what an actor's constructor left at the first message sent to it, by the method that made it: after `p = Producer.new(sink)`, `p <~ start` may expect `@sent == 0`. Give `p` to another actor first and it does not, as that one may send a message sooner.
- It follows an object of a `class` while only your locals refer to it. Store it in a field or an array, or send it to an actor, and the report says `not covered`, with the line where it lost track.
- In a loop, say what stays true of the object: `maintains stack.size == i`, where `size` is a getter.
- To prove a call on an object you were given, state what you need in your own `expects`, through a getter, or test it first and handle the other case. Read the getter once, into a local, and test and pass that: `left = item.count`, then `if n <= left`. The prover takes two reads of `item.count` for the same number only if nothing but the constructor assigns `@count`. The prover does not know that object's state, so the call itself stays `not covered`.

### A result that is a value or an error

A method that gives one of two things can return an object, and promise that it never holds both. Write the promise once, on the type: `maintains` for those who read it, `expects` for those who make it.

```crystal
class Answer
  maintains @error.nil? || @value == 0

  getter value : Int64
  getter error : String?

  def self.new(value : Int64, error : String?)
    expects error.nil? || value == 0
    @value = value
    @error = error
  end
end

primitive Maths
  def sum(numbers : Array(Int64)) : Answer
    guarantees numbers.size > 0 || result.value == 0

    total = Answer.new(0, nil)
    numbers.each do |n|
      value, over = total.value.addc(n)
      total = over ? Answer.new(0, "too large") : Answer.new(value, nil)
      break if over
    end
    total
  end
end
```

```prove
main.spk:2:13: maintains @error.nil? || @value == 0 after Answer.new: proved
main.spk:16:16: guarantees numbers.size > 0 || result.value == 0: proved
main.spk:21:22: expects error.nil? || value == 0 of Answer.new: proved
```

This works while only the constructor sets the fields. `sum` need not repeat the promise: `guarantees result.error.nil? || result.value == 0` now holds whatever its body does, and the report says so.

Without the `maintains`, each method must promise it, and so must a loop that replaces the object, as in `maintains total.error.nil? || total.value == 0`. Otherwise the report has a counterexample after the loop.

## Refusing what does not fit

`expects` stops the program when the caller breaks it. To refuse instead, use `addc`: the prover knows whether the sum fitted, and the sum when it did.

```crystal
class Till
  maintains @taken >= 0

  @taken : Int32 = 0

  def ref coin(amount : Int32) : Bool
    expects amount >= 1, amount <= 5
    guarantees @taken == old(@taken) + (result ? amount : 0)

    sum, over = @taken.addc(amount)
    return false if over
    @taken = sum
    true
  end
end
```

```prove
main.spk:8:16: guarantees @taken == old(@taken) + (result ? amount : 0): proved
```

## An index and a size

An array that is filled later is empty at first, and then no index is below its size. An invariant that ties an index to it says either that the array is empty, or that the index is below its size. Here `@slots` is empty until the first `push!`, and `@last` is where the newest element is:

```crystal
class Ring
  maintains @slots.empty? || @last < @slots.size

  @slots : Array(Int64) = [] of Int64
  @last : USize = 0 # where the newest element is

  def ref push!(x : Int64)
    guarantees !@slots.empty?

    if @slots.size < 4
      @last = @slots.size
      @slots << x
    else
      @last = (@last + 1) % @slots.size
      @slots[@last]! = x
    end
  end

  def slots : String
    "#{@slots}"
  end
end

actor Main
  def self.new(env : Env)
    ring = Ring.new
    i : Int64 = 1
    while i <= 6
      ring.push!(i) rescue nil
      i += 1
    end
    env.out <~ print(ring.slots)
  end
end
```

```text
[5, 6, 3, 4]
```

```prove
main.spk:2:13: maintains @slots.empty? || @last < @slots.size after Ring.new: proved
main.spk:2:13: maintains @slots.empty? || @last < @slots.size after Ring.push!: proved
main.spk:2:13: maintains @slots.empty? || @last < @slots.size after Ring.push! raises: proved
main.spk:8:16: guarantees !@slots.empty?: proved
main.spk:14:15: division by zero: proved
main.spk:14:15: overflow: proved
main.spk:14:16: overflow: proved
```

With `maintains @last < @slots.size` alone, the report has a counterexample after `Ring.new`.

Bounds keep an index inside the array, not in the right place. A queue that writes to the wrong slot can satisfy all of them. Say how its indices are tied, so that a wrong step breaks a clause:

```crystal
class Queue
  maintains @slots.size > 0, @count <= @slots.size
  maintains @head < @slots.size
  maintains @tail == (@head + @count) % @slots.size

  @slots : Array(Int64) = [0, 0, 0]
  @head : USize = 0
  @tail : USize = 0
  @count : USize = 0

  def ref push(x : Int64)
    expects @count < @slots.size
    guarantees @count == old(@count) + 1, @head == old(@head)
    guarantees @slots[old(@tail)]? == x

    @slots[@tail]! = x rescue unreachable
    @tail = (@tail + 1) % @slots.size
    @count += 1
  end

  def ref shift : Int64
    expects @count > 0
    guarantees result == old(@slots[@head]?), @count == old(@count) - 1

    x = @slots[@head]! rescue unreachable
    @head = (@head + 1) % @slots.size
    @count -= 1
    x
  end
end
```

```prove
main.spk:4:13: maintains @tail == (@head + @count) % @slots.size after Queue.push: proved
main.spk:14:16: guarantees @slots[old(@tail)]? == x: proved
main.spk:23:16: guarantees result == old(@slots[@head]?): proved
```

Write such a clause for each method that stores or takes a value: with `@slots[@head]! = x` in `push`, only `guarantees @slots[old(@tail)]? == x` has a counterexample. It does not say that the other slots are left alone. `modifies` does:

```crystal
class Queue
  maintains @slots.size > 0, @tail < @slots.size

  @slots : Array(Int64) = [0, 0, 0]
  @tail : USize = 0

  def ref push(x : Int64)
    guarantees @slots[old(@tail)]? == x, @tail == (old(@tail) + 1) % @slots.size
    modifies @slots[old(@tail)], @tail

    @slots[(@tail + 1) % @slots.size]! = x rescue unreachable
    @slots[@tail]! = x rescue unreachable
    @tail = (@tail + 1) % @slots.size
  end

  def ref two
    guarantees @slots[old(@tail)]? == 1 || @slots.size == 1
    push(1)
    push(2)
  end
end
```

```prove
main.spk:8:16: guarantees @slots[old(@tail)]? == x: proved
main.spk:9:14: modifies @slots[old(@tail)], @tail: counterexample, @slots may change elsewhere, when @slots.size = 2, @tail = 0, slot = 1
main.spk:17:16: guarantees @slots[old(@tail)]? == 1 || @slots.size == 1: proved, assuming Queue.push
```

`slot` is one that is not listed and may differ. Without the first line of the body `modifies` is proved, and callers may rely on it: `two` calls `push` twice, and knows from the clause that the second leaves the first's slot alone. See [contracts](contracts.md#what-a-method-leaves-alone) for what to list.

- **`@slots may change elsewhere (the index reads `@tail` at the end …)`** is most often a missing `old`.
- **`@stock may change`** names a field that the method changes and does not list. List it if it should change; else it is a bug.
- **In a loop** a slot-wise `modifies` is not proved. List the array whole, or keep the clause, which runs. A method that the loop calls helps by stating its own `modifies`: what it does not list stays known.
- **It is not a `guarantees`**, and `--strict` still asks for one: `modifies` says where a method may write, not what.

## Arrays in order

A search in a sorted array is right only if the array is sorted, so say that it is. `a.sorted? { |a, b| a < b }` gives the order in its block, and `a.includes?(x)` says what is there. With both, the prover shows that a binary search finds what is in the array, and that an insertion keeps the order:

```crystal
class SortedSet
  maintains @items.sorted? { |a, b| a < b } # rising, no repeats

  @items : Array(Int64) = [] of Int64

  def place(x : Int64) : USize
    guarantees result <= @items.size
    guarantees result == @items.size || (@items[result]? || Int64.min_value) >= x
    guarantees result == 0 || (@items[result - 1]? || Int64.max_value) < x
    low : USize = 0
    high : USize = @items.size
    while low < high
      maintains low <= high, high <= @items.size
      maintains low == 0 || (@items[low - 1]? || Int64.max_value) < x
      maintains high == @items.size || (@items[high]? || Int64.min_value) >= x
      mid = low + (high - low) / 2
      value = @items[mid]! rescue unreachable
      if value < x
        low = mid + 1
      else
        high = mid
      end
    end
    low
  end

  def has?(x : Int64) : Bool
    guarantees result == @items.includes?(x)
    @items[place(x)]? == x
  end

  def ref add(x : Int64)
    guarantees @items.includes?(x)
    guarantees @items.size == old(@items.size) + (old(@items.includes?(x)) ? 0 : 1)
    modifies @items
    i = place(x)
    return if @items[i]? == x
    @items.insert!(i, x) rescue unreachable
  end
end
```

- **Say how the size changes.** Without the second `guarantees` of `add`, one that empties the array first and then adds `x` is proved too.
- **Without the first `maintains`**, `has?` has a counterexample: the search may miss an `x` that is out of place.
- **The block** compares its two parameters with `<`, `<=`, `>` or `>=`, and the elements are integers. Any other is `not covered`, but still checked when the program runs.
- **`includes?`** works for integers, `Bool`, `String` and enums.
- **Insert where the item belongs.** What `sort_in_place` leaves is not known to be in order.
- **A counterexample may be one that cannot happen** if the proof needs an element that neither the method nor its clauses read. Name that element in a clause.

## Strings and characters

A `String` never changes, so the prover knows that its `size` and its bytes stay the same. A clause may name them, and a character is its number:

```crystal
class Reader
  @at : USize = 0

  def ref skip_digits(s : String)
    guarantees @at <= s.size
    @at = 0
    while @at < s.size
      maintains @at <= s.size
      byte = s[@at]! rescue unreachable
      break if digit(byte).nil?
      @at += 1
    end
  end

  def digit(byte : UInt8) : UInt32?
    guarantees result.nil? || result < 10
    byte >= '0' && byte <= '9' ? (byte - '0').to_u32 : nil
  end
end
```

For an optional string, rule `nil` out first: `guarantees result.nil? || result.size > 0`.

Say how far a loop over a string got. A checksum that promises `@count == text.size` is known to have read every byte; without that, a loop that never runs keeps its other promises. What the bytes add up to is for the specs to check.

An interpolation has at least the bytes written around it: `"#{n} jobs".size >= 5`. `s + t` has the size of the two together. What `lower` gives is a string the prover knows nothing about.

## What it cannot model

A clause with one of these is `not covered`:

| A clause that | Such as |
|---|---|
| is about a string that can change, a `ref String` | `t.size == old(t.size)` |
| compares two objects with `==`, which is code of their own | `@items.last? == item`; use `is` |
| is about floats | `result >= 0.0` |
| reads a hash | `result == @h.size` |
| calls a method with a block, other than `all?` and `sorted?` | `@xs.any? { \|x\| x > 3 }` |
| asks for an order other than of integers, compared directly | `@xs.sorted? { \|a, b\| a.score < b.score }` |
| looks for a float or an object | `@items.includes?(item)` |
| calls your own method with an argument | `ok?(result)` |
| calls another object's getter, for a field that can change | `result == b.n`, where a method assigns `@n` |

A getter of a field that only the constructor sets does work, if the field holds an integer, a `Bool`, an enum, a `String` or an object, or may be nil. So a search can promise what it found:

```crystal
class val Job
  getter name : String

  def val self.new(name : String)
    @name = name
  end
end

primitive Jobs
  def find(jobs : box Array(Job), name : String) : Job?
    guarantees result.nil? || result.name == name

    jobs.each do |job|
      return job if job.name == name
    end
    nil
  end
end
```

```prove
main.spk:11:16: guarantees result.nil? || result.name == name (return at 14:7): proved
main.spk:11:16: guarantees result.nil? || result.name == name: proved
```

Say it with integers, `Bool`s, `nil`, enum members or an array's size if you can. Otherwise keep the clause, which runs, and test it in a spec.

A method of your own without arguments whose body is one expression, such as `big?`, is read in place, and does work. So do an optional, `result.nil? || result > 0` or `result == nil`; an enum, `@state == State::Open` or `@state.open?`; a choice, `result == (n > 0 ? n : 0)`; and the parts of a tuple, `result[0] == n`, unless the part is an array or an object:

```crystal
enum State
  Open
  Shut
end

class Door
  @state : State = State::Shut
  @opened : USize = 0

  def ref open
    guarantees @state == State::Open, @state.open?

    @opened = 1
    @state = State::Open
  end

  def count : USize?
    guarantees result.nil? || result > 0

    @opened if @opened > 0
  end

  def ref shut : USize?
    guarantees result == nil

    @state = State::Shut
    nil
  end
end

actor Main
  def self.new(env : Env)
    door = Door.new
    door.open
    env.out <~ print("#{door.count}")
  end
end
```

```text
1
```

```prove
main.spk:11:16: guarantees @state == State::Open: proved
main.spk:11:39: guarantees @state.open?: proved
main.spk:18:16: guarantees result.nil? || result > 0: proved
main.spk:24:16: guarantees result == nil: proved
```

## Methods without a contract

The prover checks what you wrote, and is silent about what you did not. The last line of its report says how much that is, and `--strict` names the methods:

```text
$ sparkle prove src --strict
stack.spk:7:16: guarantees @items.size == old(@items.size) + 1: proved
1 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping
contracts: 1 of 2 methods state one
stack.spk:11:11: Stack.clear states no contract
```

With `--strict` the exit code is 1 while any is listed. To satisfy it:

- A method needs an `expects`, a `guarantees` or a `modifies`, unless it returns a type, or an optional of one, that has a `maintains`: that rule is what its caller learns. Do not repeat it in a `guarantees`, where it says nothing; add one for what this method in particular returns.
- A method that changes a field needs a `guarantees`, which says how: `guarantees @items.empty?`. An `expects` alone gives `Shop.sell changes a field, and no `guarantees` says how`, as what it did could be anything that `maintains` allows.
- Its clauses name each field that it changes: else `Ring.push changes @tail, and no clause names it`. Say what became of it, `guarantees @tail == (old(@tail) + 1) % 3`, or at least that it may change, `modifies @tail`. The first is better, as a caller learns more.
- A message handler that changes a field needs an `expects`, or a `maintains` on its actor.
- A `_` helper is a method like any other: its callers know of it only what its clauses say. Its type's `maintains` is not checked after it, so state what it leaves true.
- Constructors, plain getters and setters, and methods that only print or return text are not counted.

A useful clause is one that a wrong body would break. The report names those that no body could:

```text
tank.spk:4:13: the expects of Tank.fill cannot all hold: what is proved of it means nothing
tank.spk:9:16: guarantees result >= 0 of Tank.level says nothing: it holds whatever the body does
tank.spk:13:29: expects n < 200 already follows from the types, maintains and the clauses before it
```

- **`expects` that cannot all hold**, such as `expects n > 10, n < 5`: no call is allowed. The exit code is 1. Correct the clause.
- **A `guarantees` or `maintains` that says nothing**, such as `result >= 0` for a `USize`: it does not count as a contract, and with `--strict` the exit code is 1. Say what the method did, `guarantees result == @level`, or delete it.
- **An `expects` that already holds** is harmless. Delete it, or leave it.

A clause that says little, but something, is not named. The usual case is a method that changes two fields and states one: `_binary` pushes to `@output` on an error and otherwise puts one number on `@stack` for two, and `guarantees @output.size >= old(@output.size)` is proved even if it forgets to pop. So:

1. List the fields the method changes.
2. Name each in a `guarantees`: `guarantees result ? @stack.size == old(@stack.size) : @stack.size + 1 == old(@stack.size)`, where `result` is the error or `nil`.
3. What is stored, and which operand comes first, a size does not say. Give that a spec with numbers for which a wrong order shows: `5 3 -`, not `4 4 -`.
