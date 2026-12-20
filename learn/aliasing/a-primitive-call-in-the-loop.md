# A primitive's call in the loop

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

```crystal
primitive Board
  def logged?(board : box Array(USize), col : USize) : Bool
    row = board.size
    board.each_with_index do |c, r|
      Log.note(c)
      return false if row - r == col
    end
    true
  end
end

primitive Log
  def note(c : USize) : USize
    c
  end
end

actor Main
  def self.new(env : Env)
    board = [3, 1, 4] of USize
    env.out <~ print("#{Board.logged?(board, 2)}")
  end
end
```

```text
false
```

```prove
main.spk:6:23: overflow: proved
sparkle: dropped 1 of 1 arithmetic checks
```

**Question.** `row - r` cannot underflow while `board` keeps its size, since `r` is below `board.size`, which is `row`. In [a call in the loop](a-call-in-the-loop.md), `log.note(c)` makes the build keep this check, because the log may hold the same array. Here `Log.note(c)` is also a call in the loop, and the check is dropped. Why is this call safe, and what change to its arguments would make the check stay?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

To change `board`, code must reach it through some reference. Where could `Log.note` find one?

</details>

<details>
<summary>Answer</summary>

A reference has to come from somewhere: a field of an object, or an argument. `Log` is a primitive, so it has no fields, and Pony has no global variables. Its one argument is a number, which refers to nothing. So `note` can reach no array that existed before the call: only ones it makes itself. `board` keeps its size, and the build relies on it.

`log.note(c)` differs in its receiver. `log` is an object whose fields may hold `board`, as they do in that page.

The check stays as soon as the call is handed a reference: an object, `Log.note_in(log, c)`, or an array, `Log.count(board)`. Even a `box` array passed to a primitive's method counts, since the prover does not follow what the callee does with it.

</details>

**Read more:** [A call in the loop that never names the array](a-call-in-the-loop.md), [Contracts: what the prover may rely on](../../skills/sparkle/reference/contracts.md)
