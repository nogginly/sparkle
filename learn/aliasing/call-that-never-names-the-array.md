# A call that never names the array

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

```crystal
primitive P
  def last(xs : Array(USize), ys : Array(USize)) : USize
    return 0 if xs.size == 0
    Trim.cut(ys)
    xs.size - 1
  end
end

primitive Trim
  def cut(ys : Array(USize))
    ys.clear
  end
end
```

**Question.** `Trim.cut(ys)` is passed only `ys`. Why must the prover give up what it knew about `xs.size` across that call?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

What could a caller pass as both arguments?

</details>

<details>
<summary>Answer</summary>

`P.last(a, a)` is a legal call, so `xs` and `ys` may be the same array. Two `ref` parameters are two names, not necessarily two arrays. If they are one, `Trim.cut` empties `xs` too, and `xs.size - 1` underflows.

The prover proves the subtraction from what it saw (`xs.size` was not 0). But it keeps the check, because that proof rests on the size of a shared array and a call ran in between. The build says so:

```prove
main.spk:5:5: overflow: proved
dropped 0 of 1 arithmetic checks
```

Declare `xs : val Array(USize)` and the check is dropped: a `val` array can't change, so no alias can empty it.

</details>

**Read more:** [Contracts](../../skills/sparkle/reference/contracts.md), [Capabilities](../../skills/sparkle/reference/capabilities.md)
