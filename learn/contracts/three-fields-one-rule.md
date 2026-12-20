# One rule across three fields

**Group:** [Contracts](../README.md#contracts)

```crystal
class Buffer
  maintains @items.size + @promised <= @capacity

  @items : Array(Int32) = [] of Int32
  @promised : USize = 0
  @capacity : USize

  def self.new(capacity : USize)
    @capacity = capacity
  end

  def ref promise : Bool
    return false if @items.size + @promised >= @capacity
    @promised += 1
    true
  end

  def ref deliver(x : Int32)
    expects @promised > 0
    @items << x
    @promised -= 1
  end

  def size : USize
    @items.size
  end
end

actor Main
  def self.new(env : Env)
    buffer = Buffer.new(1)
    if buffer.promise
      buffer.deliver(7)
    end
    env.out <~ print("#{buffer.size} #{buffer.promise}")
  end
end
```

```text
1 false
```

```prove
main.spk:2:13: maintains @items.size + @promised <= @capacity after Buffer.promise: proved
main.spk:2:13: maintains @items.size + @promised <= @capacity after Buffer.deliver: proved
```

**Question.** A producer calls `promise` to reserve a slot and `deliver` to fill it. Ada and Eiffel let you attach a rule to a single field instead, checked whenever that field changes. Could a rule on each field say what this `maintains` says?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Count the fields the rule names. Then follow the sum through `deliver`, one line at a time, starting from a full buffer with one promise outstanding.

</details>

<details>
<summary>Answer</summary>

No, for two reasons.

**What it can say.** A field's rule sees one field. The best you can write per field is `@promised <= @capacity` and `@items.size <= @capacity`. A buffer of capacity 1 holding one item and one promise keeps both, yet the next `deliver` overfills it. The rule that matters is about the sum, and a sum needs every field it adds up.

**When it is checked.** At capacity 1, with one promise and no items, the sum is 1. In `deliver`, after `@items << x` it is 2, and after `@promised -= 1` it is 1 again. A rule checked each time a field changes would fail between the two lines, though the method is correct. A type's `maintains` is checked after the method, so the state may be broken mid-method as long as the method mends it before it returns. And `@items << x` never assigns `@items`: the array changes in place, so a check on assignment would miss it.

A `promise` that forgets the items keeps both per-field rules, and breaks this one:

```console
$ perl -pi -e 's/\@items.size \+ \@promised >= \@capacity/\@promised >= \@capacity/' main.spk
$ sparkle prove .
main.spk:2:13: maintains @items.size + @promised <= @capacity after Buffer.promise: counterexample, when @capacity = 1, @items.size = 1, @promised = 0
$ sparkle run .
main.spk:2:13: contract failed after Buffer.promise: maintains @items.size + @promised <= @capacity
```

</details>

**Read more:** [Contracts](../../skills/sparkle/reference/contracts.md)
