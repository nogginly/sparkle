# The third item down

**Group:** [Contracts](../README.md#contracts)

The promises of `swap` are careful ones. A `swap` that did nothing would break the first two, as would one that copied an item over the other.

```crystal
class Machine
  @stack : Array(Int64) = [1, 2, 3]

  def ref swap
    expects @stack.size >= 2
    guarantees @stack[@stack.size - 1]? == old(@stack[@stack.size - 2]?)
    guarantees @stack[@stack.size - 2]? == old(@stack[@stack.size - 1]?)
    guarantees @stack.size == old(@stack.size)

    top = @stack.pop! rescue unreachable
    below = @stack.pop! rescue unreachable
    @stack << top
    @stack << below
    if @stack.size > 2
      @stack[0]! = 0 rescue unreachable
    end
  end

  def show : String
    "#{@stack}"
  end
end

actor Main
  def self.new(env : Env)
    machine = Machine.new
    machine.swap
    env.out <~ print(machine.show)
  end
end
```

```text
[0, 3, 2]
```

**Question.** 3 and 2 changed places, as promised. But the 1 at the bottom has become 0, and all three clauses are proved. Why, and what is missing?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Point at each item of the stack, and name the clause that speaks of it.

</details>

<details>
<summary>Answer</summary>

No clause speaks of the 1. Two are about the top two slots, the third is about the number of items, and all of them are true:

```prove
main.spk:6:16: guarantees @stack[@stack.size - 1]? == old(@stack[@stack.size - 2]?): proved
main.spk:7:16: guarantees @stack[@stack.size - 2]? == old(@stack[@stack.size - 1]?): proved
main.spk:8:16: guarantees @stack.size == old(@stack.size): proved
```

You could add a clause for the third item, but not one for each of the items below it. What you mean is “and nothing else”, which is what `modifies` is for. It lists what may change, and so promises the rest:

```console
$ perl -pi -e 's/^(    )(guarantees \@stack.size.*)/$1$2\n$1modifies \@stack[\@stack.size - 1], \@stack[\@stack.size - 2]/' main.spk
$ sparkle prove .
main.spk:9:14: modifies @stack[@stack.size - 1], @stack[@stack.size - 2]: counterexample, @stack may change elsewhere
$ sparkle run .
main.spk:9:14: contract failed in Machine.swap: modifies @stack[@stack.size - 1], @stack[@stack.size - 2]: @stack[0] changed
```

Three things to ask of any method that changes something:

1. **What changed?** `guarantees`, with `old`.
2. **How much is there now?** `guarantees`, on the size.
3. **What was left alone?** `modifies`.

</details>

**Read more:** [Contracts: what a method leaves alone](../../skills/sparkle/reference/contracts.md#what-a-method-leaves-alone), [A promise about one slot](../prover/a-promise-about-one-slot.md)
