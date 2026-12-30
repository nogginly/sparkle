# What a `drop` promises

**Group:** [Contracts](../README.md#contracts)

`drop` should remove the top of the stack: the last item.

```crystal
class Machine
  @stack : Array(Int64) = [1, 2, 3]

  def ref drop
    expects @stack.size > 0
    guarantees @stack.size == old(@stack.size) - 1
    @stack.shift?
  end

  def show : String
    "#{@stack}"
  end
end

actor Main
  def self.new(env : Env)
    machine = Machine.new
    machine.drop
    env.out <~ print(machine.show)
  end
end
```

```text
[2, 3]
```

**Question.** It took the bottom instead, and its guarantee is proved. The clause is a good one: it catches a `drop` that removes nothing. What does it leave unsaid, and what second line would catch this version?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

After the right `drop`, which slots hold what they held before?

</details>

<details>
<summary>Answer</summary>

The clause says **how many** are left, not **which**. Taking one from either end leaves one fewer.

```prove
main.spk:6:16: guarantees @stack.size == old(@stack.size) - 1: proved
```

After a right `drop` every item still there is where it was, and only the slot at the top has gone. `modifies` says that:

```console
$ perl -pi -e 's/^(    )(guarantees.*)/$1$2\n$1modifies \@stack[\@stack.size]/' main.spk
$ sparkle prove .
main.spk:7:14: modifies @stack[@stack.size]: counterexample, @stack may change elsewhere
```

`shift?` moves every item down by one, so slot 0 changed. With `pop?` in its place both lines are proved:

```crystal
class Machine
  @stack : Array(Int64) = [1, 2, 3]

  def ref drop
    expects @stack.size > 0
    guarantees @stack.size == old(@stack.size) - 1
    modifies @stack[@stack.size]
    @stack.pop?
  end

  def show : String
    "#{@stack}"
  end
end

actor Main
  def self.new(env : Env)
    machine = Machine.new
    machine.drop
    env.out <~ print(machine.show)
  end
end
```

```prove
main.spk:6:16: guarantees @stack.size == old(@stack.size) - 1: proved
main.spk:7:14: modifies @stack[@stack.size]: proved
```

The index is read after the body, so `@stack[@stack.size]` is the slot just past the end: the one that `drop` emptied.

</details>

**Read more:** [Contracts: what a method leaves alone](../../skills/sparkle/reference/contracts.md#what-a-method-leaves-alone), [The third item down](the-third-item-down.md)
