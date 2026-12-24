# `rescue unreachable`, or a default

**Group:** [Contracts](../README.md#contracts)

```crystal
primitive Sizes
  def guess(n : USize) : String
    expects n < 3
    names = ["small", "medium"]
    names[n]! rescue "?"
  end

  def claim(n : USize) : String
    expects n < 3
    names = ["small", "medium"]
    names[n]! rescue unreachable
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Sizes.guess(1)} #{Sizes.claim(1)}")
  end
end
```

```text
medium medium
```

**Question.** Both methods accept 0, 1 and 2, and both have the same mistake: the list is one name short. What does `rescue unreachable` claim that `rescue "?"` does not? What happens when each is called with 2? Which mistake can `sparkle prove` find, and why not the other?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`rescue "?"` says what to do when the lookup fails. `rescue unreachable` says something about whether it can.

</details>

<details>
<summary>Answer</summary>

`rescue "?"` makes no claim. It says "this may fail, and then use `?`", so a missing name is an ordinary result. `rescue unreachable` claims that the lookup never fails: whoever keeps `n < 3` always gets a name.

With 2, `guess` returns `"?"` and the program carries on. The mistake turns up later, as a `?` on a page, far from its cause. `claim` stops the program and names the line. It stops at once, so the `?` that `guess` sent to be printed may be lost:

```crystal
primitive Sizes
  def guess(n : USize) : String
    expects n < 3
    names = ["small", "medium"]
    names[n]! rescue "?"
  end

  def claim(n : USize) : String
    expects n < 3
    names = ["small", "medium"]
    names[n]! rescue unreachable
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print(Sizes.guess(2))
    env.out <~ print(Sizes.claim(2))
  end
end
```

```console
$ sparkle run .
main.spk:11:22: unreachable code was reached
$ sparkle prove .
main.spk:11:22: unreachable: counterexample
```

`prove` finds the mistake in `claim` without running anything: 2 meets `expects n < 3`, and the list has two names. It has nothing to say about `guess`, because nothing there can be wrong. A default is a decision, and the prover has no way to know that you didn't mean it.

With the third name added, the claim is true and is proved:

```crystal
primitive Sizes
  def claim(n : USize) : String
    expects n < 3
    names = ["small", "medium", "large"]
    names[n]! rescue unreachable
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print(Sizes.claim(2))
  end
end
```

```text
large
```

```prove
main.spk:5:22: unreachable: proved
```

So use a default when a correct program can miss, such as a word that is not in the dictionary. Use `unreachable` when a miss would mean that the code is wrong. Never use it for what the outside world decides, such as whether a file exists.

</details>

**Read more:** [`unreachable`](../../skills/sparkle/reference/errors.md#unreachable), [Choosing](../../skills/sparkle/reference/errors.md#choosing), *`unreachable`* in [the translation spec](../../docs/step1-spec.md)
