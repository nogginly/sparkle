# A field kept to itself

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

`Queue` and `Leaky` are the same class, except that `Leaky` has a getter for its array.

```crystal
class Queue
  @items : Array(USize) = [] of USize

  def ref put(x : USize)
    guarantees @items.size == old(@items.size) + 1
    @items.push(x)
  end
end

class Leaky
  @items : Array(USize) = [] of USize

  def ref put(x : USize)
    guarantees @items.size == old(@items.size) + 1
    @items.push(x)
  end

  def ref items : Array(USize)
    @items
  end
end
```

**Question.** Both `guarantees` are proved, but only `Queue`'s check is dropped. `@items` is a `ref` array in both, and no capability stops another reference to a `ref` array. So what lets the prover trust `Queue`'s size? And why does a getter that never changes the array take that away?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

How could anyone else come to hold `Queue`'s array? List every way a reference to it could leave the object.

</details>

<details>
<summary>Answer</summary>

Another reference to `@items` can exist only if the array leaves the object: returned, stored somewhere, passed to a call, or assigned to another name. `Queue` only ever uses `@items` as the receiver of a call (`push`, `size`). A receiver isn't handed over, since `Array`'s own methods don't store it anywhere. So no other reference can exist, and only `Queue`'s own code changes the size. That rests on the code, not on a capability.

`Leaky`'s getter hands the array out. It doesn't change it, but now a caller can hold it and push onto it between any two of `Leaky`'s methods.

```prove
main.spk:5:16: guarantees @items.size == old(@items.size) + 1: proved
main.spk:14:16: guarantees @items.size == old(@items.size) + 1: proved
dropped 0 of 1 arithmetic checks and 1 of 2 contract checks
```

The prover checks every use of the field in the type: a receiver, an index, `<<`, or a new array assigned to it. Any other use shares it. That is why Savina's bounded buffer drops all its contract checks: its buffer is only ever pushed to, shifted from and measured.

</details>

**Read more:** [Contracts: what the prover may rely on](../../skills/sparkle/reference/contracts.md), [A returned array the callee also keeps](returned-and-kept.md)
