# A counterexample that can never happen

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

`evens` counts up in steps of 2.

```crystal
primitive Count
  def evens(n : I32) : I32
    expects n >= 0
    i : I32 = 0
    while i < n
      maintains i <= n
      i += 2
    end
    i
  end
end
```

**Question.** `prove` says the clause fails after a pass, "when i = -1, n = 0". But `i` starts at 0 and only grows, so it is never -1. Why does the prover consider a state the loop never reaches? Why can't it just remember that `i` started at 0? And is the loop actually correct?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

The step is proved once, for every pass at once. What may it assume about the first pass that it may not assume about the fifth?

</details>

<details>
<summary>Answer</summary>

A pass is checked once, for every pass, from *any* state the clause and the condition allow: here `i <= n` and `i < n`. The prover can't remember `i = 0`, because that is true only before the first pass. If the step assumed it, it would prove only the first pass. So the clause is all it knows about `i`, and `i = -1, n = 0` satisfies it: then `i + 2 = 1 > 0`.

z3 picks values as close to zero as it can, so the witness can be one the loop never reaches. But the failure it stands for is real: with `n = 1`, `i` goes from 0 to 2, and `2 <= 1` is false. A step of 2 can overshoot an odd `n`.

```prove
main.spk:6:17: maintains i <= n after a pass of the loop at 5:5: counterexample, when i = -1, n = 0
```

So read a counterexample as "the clause doesn't rule this out", not as "this happens". The fix is a clause that is true of the loop *and* strong enough for the step. `i` can end up one past `n`:

```crystal
primitive Count
  def evens(n : I32) : I32
    expects n >= 0, n < 2_147_483_647
    i : I32 = 0
    while i < n
      maintains i <= n + 1
      i += 2
    end
    i
  end
end
```

```prove
main.spk:6:17: maintains i <= n + 1 after a pass of the loop at 5:5: proved
```

`n < 2_147_483_647` keeps `n + 1` from overflowing.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md), [spec: the prove paragraph](../../docs/step1-spec.md)
