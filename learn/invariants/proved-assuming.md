# Proved, assuming another method

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

`fill`'s loop is correct, but its `guarantees` is wrong: `@n` ends at 15, not at most 10.

```crystal
class Counter
  @n : U32 = 0

  def ref fill
    expects @n == 0
    guarantees @n <= 10
    i : U32 = 0
    while i < 5
      maintains @n == 3 * i && i <= 5
      @n += 3
      i += 1
    end
  end

  def ref next_after_fill : U32
    expects @n == 0
    fill
    @n + 1
  end
end
```

**Question.** `@n + 1` in `next_after_fill` is reported "proved, assuming Counter.fill". What does that mean, and is its check dropped? If you corrected the guarantee to `@n <= 15`, which lines of the report would change?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

The proof of `@n + 1` uses `fill`'s promise instead of walking `fill` again. What if the promise is false?

</details>

<details>
<summary>Answer</summary>

The caller's proof takes `fill`'s `guarantees` on trust: after `fill`, `@n <= 10`, so `@n + 1` fits. But `fill`'s own guarantee is not proved (it's a counterexample), so the caller's proof is only as good as that promise. The report says so, and the check stays.

```prove
main.spk:6:16: guarantees @n <= 10: counterexample, when @n in the loop = 15
main.spk:18:5: overflow: proved, assuming Counter.fill
```

Correct the guarantee to `@n <= 15`, and two lines change:
1. `fill`'s guarantee becomes `proved`.
2. `@n + 1` loses ", assuming Counter.fill", since every promise it rests on is now proved, and its check is dropped.

Nothing else moves. The loop's clause and the arithmetic in `fill` never depended on the guarantee. A wrong promise is worse than none. Without the guarantee, the caller would know nothing of `@n` and get a counterexample. With a wrong one, it gets a proof that can't be trusted.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md), [spec: the prove paragraph](../../docs/step1-spec.md)
