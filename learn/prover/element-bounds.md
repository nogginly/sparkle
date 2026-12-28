# Bounding the elements, not just the argument

**Group:** [The prover](../README.md#the-prover)

This is the core of the Savina nqueens benchmark's `safe?`, twice: once with a promise about the board's elements, once without.

```crystal
primitive Board
  def safe?(board : box Array(USize), col : USize) : Bool
    expects col <= 4_294_967_295, board.size <= 4_294_967_295
    expects board.all? { |c| c <= 4_294_967_295 }
    row = board.size
    board.each_with_index do |c, r|
      return false if c + (row - r) == col
    end
    true
  end

  def unsafe?(board : box Array(USize), col : USize) : Bool
    expects col <= 4_294_967_295, board.size <= 4_294_967_295
    row = board.size
    board.each_with_index do |c, r|
      return false if c + (row - r) == col
    end
    true
  end
end
```

**Question.** Both methods bound `col` and `board.size`. Why does `c + (row - r)` need `board.all? { |c| c <= 4_294_967_295 }` as well, when `col <= 4_294_967_295` can't help?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Which values does the sum add? Is `col` one of them?

</details>

<details>
<summary>Answer</summary>

The sum adds `c`, an element of the board, to `row - r`. `col` only appears on the other side of the `==`, after the sum has been computed. So a bound on `col` says nothing about whether the sum fits. Without a bound on the elements, `c` could be the largest `USize`, and adding even 1 overflows. The prover finds exactly that:

```prove
main.spk:7:23: overflow: proved
main.spk:16:23: overflow: counterexample, when board.size = 1, c = 18446744073709551615, r = 0
main.spk:16:28: overflow: proved
```

With `all?`, each `c` is at most 2³² − 1, and `row - r` is at most `board.size`, also at most 2³² − 1. Their sum is below 2³³, far inside a 64-bit `USize`. `row - r` (column 28) is safe in both methods, because `r < row` inside the loop.

The general lesson: a precondition must bound the values the operation actually uses. For a value read from an array, that means a promise about the elements, and `all?` is how to write one.

</details>

**Read more:** [The prover: `all?`](../../skills/sparkle/reference/prover.md#elements-of-arrays), `bench/savina/nqueens/main.spk`
