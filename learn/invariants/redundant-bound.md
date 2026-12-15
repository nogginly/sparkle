# Does `0 <= i` help?

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

Two loops count up to `n`. The second adds `0 <= i` to its clause.

```crystal
primitive Count
  def plain(n : I32) : I32
    expects n >= 0
    i : I32 = 0
    while i < n
      maintains i <= n
      i += 1
    end
    i
  end

  def guarded(n : I32) : I32
    expects n >= 0
    i : I32 = 0
    while i < n
      maintains 0 <= i && i <= n
      i += 1
    end
    i
  end
end
```

**Question.** Does `0 <= i` make any proof in `guarded` go through that fails in `plain`? If not, why not, given that `i` starts at 0 and the counterexample on [the previous page](unreachable-witness.md) had `i = -1`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

For the step, the prover assumes the clause and `i < n`, then looks at `i + 1`. Which of those facts does it use?

</details>

<details>
<summary>Answer</summary>

No. Both loops prove everything:

```prove
main.spk:6:17: maintains i <= n after a pass of the loop at 5:5: proved
main.spk:7:7: overflow: proved
main.spk:16:17: maintains 0 <= i && i <= n after a pass of the loop at 15:5: proved
```

The step needs two facts, and both come from the condition, not the clause:
- `i + 1 <= n` follows from `i < n`, whatever the sign of `i`;
- `i + 1` can't overflow, because `i < n` puts `i` below the largest `I32`.

So `i = -1` is harmless here: from it, `i + 1 = 0 <= n` still holds. On the previous page the trouble was the step of 2, not the sign.

A clause should say what the step needs, and no more. Extra conjuncts cost nothing at proof time, but each one is also checked at run time, when you build without `--prove`.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md)
