# What `push` and `shift?` must say

**Group:** [The prover](../README.md#the-prover)

```crystal
class Buffer
  maintains @items.size + @promised <= @capacity

  @items : Array(Int32) = [] of Int32
  @promised : USize = 0
  @capacity : USize

  def self.new(capacity : USize)
    @capacity = capacity
  end

  def ref promise : Bool
    return false if @items.size + @promised >= @capacity
    @promised += 1
    true
  end

  def ref deliver(x : Int32)
    expects @promised > 0
    @items << x
    @promised -= 1
  end

  def ref take : Int32?
    @items.shift?
  end
end

actor Main
  def self.new(env : Env)
    buffer = Buffer.new(2)
    if buffer.promise
      buffer.deliver(7)
    end
    env.out <~ print("#{buffer.take || 0} #{buffer.take || 0}")
  end
end
```

```text
7 0
```

```prove
main.spk:2:13: maintains @items.size + @promised <= @capacity after Buffer.deliver: proved
main.spk:2:13: maintains @items.size + @promised <= @capacity after Buffer.take: proved
sparkle: dropped 3 of 3 arithmetic checks and 4 of 4 contract checks
```

**Question.** `--prove` proves the buffer's rule after every method and drops every check. The solver knows nothing of arrays, only numbers. What must it be told about `<<` and `shift?` for the proofs after `deliver` and `take`, and what about `@items` lets the build rely on them?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Try wrong answers. If `shift?` always took one away, what would `take` on an empty buffer do to the size? If the solver were told nothing, what would it know of the size after `take`?

</details>

<details>
<summary>Answer</summary>

Each call becomes a statement about the size, which the solver can reason with:

1. `@items << x` makes the size one more than before. After `deliver`, the sum goes up by one and down by one, so it is unchanged.
2. `@items.shift?` makes the size one less when it was above zero, and leaves it alone at zero. Either way the sum does not grow.

Each half matters. Told that `shift?` always removes one, the solver would think an empty buffer's size goes to -1, which a `USize` cannot be. Told nothing, it would treat the size after `take` as any number, and the rule would have a counterexample.

The build needs one more thing: that no one else changes `@items` between the facts and the check. Here `@items` is used only as the receiver of `<<`, `shift?` and `size`, so the type keeps it to itself. A getter would hand it out, and the drops would go, though every proof still holds:

```console
$ perl -pi -e 's/^  \@items : Array/  getter items : Array/' main.spk
$ sparkle build --prove .
sparkle: dropped 1 of 4 arithmetic checks and 1 of 4 contract checks
```

The contract check still dropped is the one after `Buffer.new`, since nothing has run before it. The arithmetic count is now 4 because the clause's own sum, `@items.size + @promised`, is checked again.

</details>

**Read more:** [Contracts](../../skills/sparkle/reference/contracts.md), [A field kept to itself](../aliasing/field-kept-to-itself.md)
