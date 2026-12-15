# A guarantee that rests on an unproved invariant

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

This is `loose` from [True at every pass](true-is-not-enough.md), with a guarantee.

```crystal
class Counter
  @n : U32 = 0

  def ref fill
    expects @n == 0
    guarantees @n <= 15
    i : U32 = 0
    while i < 5
      maintains @n <= 15
      @n += 3
      i += 1
    end
  end
end
```

**Question.** The loop's clause fails to prove. Yet the guarantee, whose proof rests on that clause, is "proved", with no "assuming", and its check is dropped. Is that sound?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Which checks stay in the binary? What has happened by the time the program reaches the end of `fill`?

</details>

<details>
<summary>Answer</summary>

It is sound. The clause's own check stays in the binary, because it isn't proved. It runs each time the loop tests its condition, including the last test, the one that ends the loop. So any run that reaches the end of `fill` has just passed `@n <= 15`, and the guarantee follows. A run where the clause breaks stops there with a contract failure, and never reaches the guarantee.

```prove
main.spk:6:16: guarantees @n <= 15: proved
main.spk:9:17: maintains @n <= 15 after a pass of the loop at 8:5: counterexample, when @n in the loop = 13
```

So within one method, an unproved check that stays acts as a fact for what follows it. "Proved, assuming" is about other methods: it marks a proof that takes another method's *promise* on trust. Under `--release`, which drops a loop's `maintains`, the guarantee is dropped too, so nothing rests on a check that is gone.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md), [spec: the prove paragraph](../../docs/step1-spec.md)
