# Sizes survive an element write; contents don't

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

```crystal
primitive P
  def last!(xs : Array(U8), ys : Array(U8)) : U8
    expects xs.all? { |x| x < 100 }
    return 0 if xs.size == 0
    ys[0]! = 255
    xs[xs.size - 1]! + 1
  end
end
```

**Question.** After `ys[0]! = 255`, the prover still knows `xs.size` is not 0. But it no longer knows that every element of `xs` is below 100. Why can the size survive the write when the contents can't?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Suppose `xs` and `ys` are the same array. What does an element write change, and what does it leave alone?

</details>

<details>
<summary>Answer</summary>

`xs` and `ys` may be the same array (see [A call that never names the array](call-that-never-names-the-array.md)). An element write replaces one element; it never adds or removes one. So no array's size changes, whichever arrays are the same. But if `ys` is `xs`, its first element is now 255, and `xs.all? { |x| x < 100 }` no longer holds.

So the prover keeps every size and forgets the contents of every *other* shared array. `xs.size - 1` is still proved, and its check is dropped. The `+ 1` is not, as the last element might be the 255:

```prove
main.spk:6:8: overflow: proved
main.spk:6:5: overflow: counterexample
```

A `push` on `ys` is different: it changes a size, which may be `xs`'s, so neither check is dropped.

</details>

**Read more:** [The prover: `all?`](../../skills/sparkle/reference/prover.md#elements-of-arrays), [Collections](../../skills/sparkle/reference/collections.md)
