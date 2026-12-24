# Replies in any order

**Group:** [Actors and messages](../README.md#actors-and-messages)

```crystal
actor Collector
  @out : OutStream
  @left : USize
  @total : Int64 = 100

  def self.new(out : OutStream, left : USize)
    @out = out
    @left = left
  end

  on done(n : Int64)
    @total += n
    @left -= 1
    @out <~ print("#{@total}") if @left == 0
  end
end

actor Worker
  on work(n : Int64, collector : Collector)
    collector <~ done(n)
  end
end

actor Main
  def self.new(env : Env)
    collector = Collector.new(env.out, 2)
    Worker.new <~ work(3, collector)
    Worker.new <~ work(5, collector)
  end
end
```

```text
108
```

**Question.** The two workers may reply in either order, yet the program always prints 108. Which of these, in place of `@total += n`, would make the result depend on the order?

1. `@total -= n`
2. `@total = n if n > @total`, starting from 0
3. `@total = @total * 2 + n`
4. `@parts << n`, with `@parts` an empty array, printed at the end
5. `@total = n`

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`a - b` and `b - a` differ, but is that what line 1 computes? Run each line twice from the same start: with 3 then 5, and with 5 then 3.

</details>

<details>
<summary>Answer</summary>

Lines 3, 4 and 5.

| Line | 3, then 5 | 5, then 3 | Depends on the order? |
|---|---|---|---|
| 1. `@total -= n` | 100 → 97 → 92 | 100 → 95 → 92 | no |
| 2. `@total = n if n > @total` | 0 → 3 → 5 | 0 → 5 → 5 | no |
| 3. `@total = @total * 2 + n` | 100 → 203 → 411 | 100 → 205 → 413 | **yes** |
| 4. `@parts << n` | `[3, 5]` | `[5, 3]` | **yes** |
| 5. `@total = n` | 100 → 3 → 5 | 100 → 5 → 3 | **yes** |

Subtraction is the tempting wrong answer, since `a - b` is not `b - a`. But the collector never swaps those two. It takes each reply away from a running total, as two bills are paid from one account: the balance is the same whichever goes first.

The test is not whether `a op b` equals `b op a`. It is whether two replies, handled in either order from the same state, leave the same state.

When you want the list, let each worker send its place along with its result:

```crystal
actor Collector
  @out : OutStream
  @left : USize
  @parts : Array(Int64)

  def self.new(out : OutStream, left : USize)
    @out = out
    @left = left
    @parts = Array(Int64).init(0, left)
  end

  on done(i : USize, n : Int64)
    @parts[i]! = n rescue unreachable
    @left -= 1
    @out <~ print("#{@parts}") if @left == 0
  end
end

actor Worker
  on work(i : USize, n : Int64, collector : Collector)
    collector <~ done(i, n)
  end
end

actor Main
  def self.new(env : Env)
    collector = Collector.new(env.out, 2)
    Worker.new <~ work(0, 3, collector)
    Worker.new <~ work(1, 5, collector)
  end
end
```

```text
[3, 5]
```

On a four-core Linux machine, 300 runs on four threads all printed `[3, 5]`. With `@parts << n` instead, 130 of 300 printed `[5, 3]`.

The place comes from who sent the reply, not from when it arrived. This needs two things: no two workers share a place, or the last to arrive wins, as in line 5; and the collector counts the replies, since a list printed half filled still depends on the order.

</details>

**Read more:** [Replying](../../skills/sparkle/reference/actors.md#replying), [Two senders, one order](causal-order.md), [A count that reaches zero twice](counted-twice.md)
