# A clause that is only checked when the block runs

**Group:** [Loops and invariants](../README.md#loops-and-invariants)



```crystal
primitive Tail
  def last(xs : Array(U32)) : U32
    last : U32 = 0
    xs.each do |x|
      maintains xs.size > 0
      last = x
    end
    last
  end
end
```

**Question.** `xs` may be empty, so `xs.size > 0` is not true when `last` is called. Yet both proofs of the clause pass. Is that sound, or a loophole?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

When is a block's `maintains` checked? How many times is it checked when `xs` is empty?

</details>

<details>
<summary>Answer</summary>

It is sound. A block's clause is checked at the start and end of each run of the block, and nowhere else. If `xs` is empty, `each` never runs the block, and there is nothing to check. If it does run the block, it is handing over one of `xs`'s elements, so `xs.size > 0`. Nothing in the block changes `xs`, so it still holds at the end.

```prove
main.spk:5:17: maintains xs.size > 0 at the start of a run of the block at 4:5: proved
main.spk:5:17: maintains xs.size > 0 after a run of the block at 4:5: proved
```

The clause promises something about every run, and an empty array has no runs. It is the same logic by which "every element of `[]` is negative" is true. If you meant "`xs` is not empty", say so where it is checked on every call: `expects xs.size > 0`.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md)
