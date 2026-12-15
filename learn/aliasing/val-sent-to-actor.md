# A `val` array sent to another actor

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

```crystal
actor Printer
  on show(xs : val Array(USize))
    None
  end
end

primitive P
  def send(xs : val Array(USize), printer : Printer) : USize
    return 0 if xs.size == 0
    printer <~ show(xs)
    xs.size - 1
  end
end
```

**Question.** After `printer <~ show(xs)`, another actor holds `xs` and may run at the same time. Is `xs` *shared* in the prover's sense? Is the check on `xs.size - 1` dropped?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

The prover calls an array shared when another reference can *change* it. Who can change a `val`?

</details>

<details>
<summary>Answer</summary>

It is not shared, and the check is dropped. A `val` array is immutable: no one can change it, the printer included. Many references to it are fine. What makes an array shared is a reference that can *write* to it, not the number of references.

```prove
main.spk:11:5: overflow: proved
dropped 1 of 1 arithmetic checks
```

This is why Pony lets a `val` cross between actors freely: two actors can read it at once without a race. The same holds for an `iso` or `trn` parameter. No call can change them behind the caller's back, because handing them on for writing means `consume`-ing them.

</details>

**Read more:** [Capabilities](../../skills/sparkle/reference/capabilities.md), [Actors](../../skills/sparkle/reference/actors.md)
