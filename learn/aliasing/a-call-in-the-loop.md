# A call in the loop that never names the array

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

`row - r` can't underflow while `board` keeps its size: `r` is always below `board.size`, which is `row`. In nqueens the prover drops that check. Here the loop also calls `log.note(c)`, which is passed an element, never `board`.

```crystal
primitive Board
  def logged?(board : box Array(USize), col : USize, log : Log) : Bool
    row = board.size
    board.each_with_index do |c, r|
      log.note(c)
      return false if row - r == col
    end
    true
  end
end

class Log
  @seen : Array(USize)

  def self.new(seen : Array(USize))
    @seen = seen
  end

  def ref note(c : USize)
    @seen << c
  end
end

actor Main
  def self.new(env : Env)
    board = [3, 1, 4] of USize
    log = Log.new(board)
    Board.logged?(board, 99, log)
  end
end
```

**Question.** The check on `row - r` is proved but kept. `note` is never given `board`, and `board` is `box`, so `logged?` can't change it. Why must the check stay? Whose reference could be changing `board`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`box` means *this method* can't write through `board`. Does it say anything about other references to the same array?

</details>

<details>
<summary>Answer</summary>

`box` limits what `logged?` can do through *its* reference. It says nothing about other references. The caller passed a `ref` array, and here the caller also handed that same array to `Log.new`. So `log.note(c)` pushes onto `board` itself: the array grows while the loop walks it, `r` passes `row`, and `row - r` underflows.

```prove
main.spk:6:23: overflow: proved
dropped 0 of 1 arithmetic checks
```

```console
$ sparkle run .
main.spk:6:23: arithmetic overflow
```

The proof is right about the facts it saw, but `board.size` was read before a call, and the call could reach another holder of the array. So the check stays, and the program stops at the underflow instead of looping on with a huge number.

The same holds for any `ref` or `box` parameter: the method can't see who else holds the array, so any call it makes might be that someone. Only an array no other reference can write, `val` or `iso`, or a local only this method can reach, keeps its size across a call.

</details>

**Read more:** [A call that never names the array](call-that-never-names-the-array.md), [Contracts: what the prover may rely on](../../skills/sparkle/reference/contracts.md)
