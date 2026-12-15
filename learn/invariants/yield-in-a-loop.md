# A block run in a loop

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

`many` yields 1 five times from a loop. `@total` reaches 5, so the clause must fail somewhere.

```crystal
class Tally
  @total : I32 = 0

  def many
    i : USize = 0
    while i < 5
      yield 1
      i += 1
    end
  end

  def ref repeat
    expects @total == 0
    many do |k|
      maintains @total <= 2
      @total += k
    end
  end
end
```

**Question.** The prover makes three proofs about the clause: at the start of a run, at the end of a run, and between runs. Which one fails, and why?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Inside the loop, the prover can't count the runs. What may it assume at the start of an arbitrary run?

</details>

<details>
<summary>Answer</summary>

The end of a run fails; the other two are proved.

```prove
main.spk:15:17: maintains @total <= 2 at the start of a run of the block at 14:5: proved
main.spk:15:17: maintains @total <= 2 after a run of the block at 14:5: counterexample, when @total = 0, @total in the loop = 2
main.spk:15:17: maintains @total <= 2 between runs of the block at 14:5: proved
```

A loop can't be copied run by run, so the prover reasons about one arbitrary run, as it does for a loop's pass:
- **Start of the first run:** from `@total == 0`, proved.
- **End of a run:** it assumes only the clause, so `@total` may be 2, and adding 1 gives 3. This fails, and it's no artefact: the third run really does take `@total` from 2 to 3.
- **Between runs:** nothing runs between the end of one run and the start of the next, so if the end held, so does the start.

Contrast [two yields](two-yields.md), where the prover knew `@total` exactly at each run.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md), [Blocks](../../skills/sparkle/reference/blocks.md)
