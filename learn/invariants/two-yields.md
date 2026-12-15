# A block run twice

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

`twice` yields twice, so the block runs twice. Its `maintains` holds at the start and end of each run.

```crystal
class Tally
  @total : I32 = 0

  def twice
    yield 1
    yield 2
  end

  def ref pair
    expects @total == 0
    twice do |k|
      maintains @total <= 2
      @total += k
    end
  end
end
```

**Question.** Only the end of the second run fails. Its start is proved, though the clause is the same. What does the prover know at the start of the second run that makes that proof go through?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Compare it with what the prover would know at the start of a run inside a loop.

</details>

<details>
<summary>Answer</summary>

It knows `@total` exactly. `twice` makes two `yield`s, so the prover copies the block into `twice` at each one and walks them in order. At the second `yield`, `@total` is the 0 from `expects` plus the 1 from the first run: exactly 1. `1 <= 2` holds, so the start is proved. Then the run adds 2, making 3, and the end fails.

```prove
main.spk:12:17: maintains @total <= 2 at the start of a run of the block at 11:5, yield 2 of 2 in twice: proved
main.spk:12:17: maintains @total <= 2 after a run of the block at 11:5, yield 2 of 2 in twice: counterexample, when @total = 0
```

`@total = 0` in the counterexample is the value on entry to `pair`; the 3 follows from it. A loop that yields gets no such copies, as the [next page](yield-in-a-loop.md) shows.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md), [Blocks](../../skills/sparkle/reference/blocks.md)
