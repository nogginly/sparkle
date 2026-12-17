# A conversion the prover cannot model

**Group:** [The prover](../README.md#the-prover)

The prover has no model of floating point, so it can't say anything about `x.to_u8`.

```crystal
primitive Mix
  def bump(x : Float64, n : U8) : U8
    y = x.to_u8
    if n < 10
      n + 1
    else
      n
    end
  end
end
```

**Question.** The prover can't model the conversion, yet it drops the check on `n + 1`. What makes that sound? And what would break if the conversion's own runtime check were dropped too?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Does `n + 1` depend on `y`? What does the conversion's check do when `x` is 300.0 or NaN?

</details>

<details>
<summary>Answer</summary>

`n + 1` depends only on `n`, and `n < 10` bounds it. The prover treats `y` as an unknown value, and walks on. Nothing it says about `n + 1` uses `y`, so not knowing `y` costs nothing. The conversion's own check is reported "not covered" and stays in the binary.

```prove
main.spk:3:9: not covered: a conversion from a float
main.spk:5:7: overflow: proved
dropped 1 of 2 arithmetic checks
```

The conversion's check is what makes `y` safe to treat as "some `U8`". It stops the program when `x` doesn't fit: 300.0, -1.0, or NaN. Drop it, and the program carries on with a value that isn't what the code says. Pony's plain conversion from a float saturates, so 300.0 would quietly become 255, and any later proof that took `y` to be `x` converted would rest on nothing. Kept checks are the facts the dropped ones stand on.

</details>

**Read more:** [A guarantee that rests on an unproved invariant](../invariants/invariant-behind-a-guarantee.md), [spec: the prove paragraph](../../docs/step1-spec.md)
