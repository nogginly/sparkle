# A loop that runs up to `n` inclusive

**Group:** [Loops and invariants](../README.md#loops-and-invariants)



```crystal
primitive Count
  def through(n : U32) : U32
    i : U32 = 0
    while i <= n
      i += 1
    end
    i
  end
end
```

**Question.** There is no `maintains`, and the condition guards the loop. Yet `i += 1` gets a counterexample. Which `n` breaks it, and what happens to the loop?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

What is the largest value `i <= n` lets through?

</details>

<details>
<summary>Answer</summary>

`n = 4_294_967_295`, the largest `U32`. Every `i` satisfies `i <= n`, including `n` itself. So the loop reaches `i = n`, and `i += 1` overflows. With checked arithmetic the program stops; with wrapping arithmetic `i` would go back to 0, and the loop would never end.

```prove
main.spk:5:7: overflow: counterexample, when i = 4294967295
```

`i < n` can't do this: the largest `i` it lets through is `n - 1`, so `i + 1` fits. With an inclusive bound, either rule the top value out (`expects n < 4_294_967_295`) or test before you step.

</details>

**Read more:** [Integers](../../skills/sparkle/reference/types.md), [spec: the prove paragraph](../../docs/step1-spec.md)
