# A primitive that hands the array back

**Group:** [The prover](../README.md#the-prover)

`make` builds an array of digits and promises each is below 10. `counted!` passes the array to `Count.size`; `kept!` passes it to `Keeper.keep`. Both callees are primitives, so neither has fields, and both make the same promises.

```crystal
primitive Digits
  def make(n : USize) : Array(U32)
    guarantees result.all? { |d| d < 10 }
    out = [] of U32
    n.times do |i|
      maintains out.all? { |d| d < 10 }
      out << (i % 10).u32
    end
    out
  end

  def counted!(n : USize) : U32
    xs = make(n)
    Count.size(xs)
    xs[0]! + 1
  end

  def kept!(n : USize) : U32
    xs = make(n)
    Keeper.keep(xs)
    xs[0]! + 1
  end
end

primitive Count
  def size(xs : Array(U32)) : USize
    expects xs.all? { |d| d < 10 }
    guarantees xs.all? { |d| d < 10 }
    xs.size
  end
end

primitive Keeper
  def keep(xs : Array(U32)) : Array(U32)
    expects xs.all? { |d| d < 10 }
    guarantees xs.all? { |d| d < 10 }
    xs
  end
end
```

**Question.** Both `+ 1`s are proved, but only the one in `counted!` is dropped. A call to a primitive keeps no reference to an array it is passed when two conditions hold:

1. it returns nothing, an integer or a `Bool`;
2. its other arguments are plain values or arrays of integers.

Which condition does `Keeper.keep` fail? Why does that condition matter, when a primitive has nowhere to store the array?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

A primitive can't keep a reference. Can it give one to someone who can?

</details>

<details>
<summary>Answer</summary>

It fails the first: it returns an array. Returning is the one way a primitive can hand a reference on. The caller can store the result in a field, or pass it to an object that does. After that, a second reference to `xs` exists outside the method, and a later call may change the array through it. So `xs` is shared from the call on. The proof that `xs[0]! + 1` fits rests on what was known of a shared array after a call, and that check stays.

`Count.size` returns a `USize`, which can't carry a reference. Its argument is the array itself, so nothing else passed in could take one away either. `xs` stays unshared, and its check is dropped.

```prove
main.spk:15:5: overflow: proved
main.spk:21:5: overflow: proved
dropped 2 of 3 arithmetic checks
```

(The third arithmetic check is the `i % 10` in `make`, which is dropped too.)

</details>

**Read more:** [Contracts](../../skills/sparkle/reference/contracts.md), [spec: the prove paragraph](../../docs/step1-spec.md)
