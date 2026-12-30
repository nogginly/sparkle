# Rules at the door, or for life

**Group:** [Contracts](../README.md#contracts)

```crystal
class Scores
  @a : Int32
  @b : Int32
  @c : Int32

  def self.new(a : Int32, b : Int32, c : Int32)
    expects a >= 0, a <= 100
    expects b >= 0, b <= 100
    expects c >= 0, c <= 100
    @a = a
    @b = b
    @c = c
  end

  def average : Int32
    (@a + @b + @c) / 3
  end

  def ref retake(c : Int32)
    @c = c
  end
end

actor Main
  def self.new(env : Env)
    scores = Scores.new(70, 80, 90)
    env.out <~ print("#{scores.average}")
  end
end
```

```text
80
```

**Question.** The constructor lets in only scores from 0 to 100, so the sum is at most 300. What does `sparkle prove` say of `@a + @b + @c`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

The prover looks at `average` by itself. What does it know of `@c` there, and which method could have made that false since?

</details>

<details>
<summary>Answer</summary>

It says that the sum may overflow:

```console
$ sparkle prove .
main.spk:16:6: overflow: counterexample, when @a = 1, @b = 2147483647
```

`expects` is a check at the door. It holds when the constructor is called, and is about its **parameters**. Nothing says that the **fields** stay that way, and in this program they need not: `retake` takes any score. `scores.retake(2_000_000_000)` is a call away.

What is meant to be true for the object's whole life is a `maintains`:

```crystal
class Scores
  maintains @a >= 0, @a <= 100
  maintains @b >= 0, @b <= 100
  maintains @c >= 0, @c <= 100

  @a : Int32
  @b : Int32
  @c : Int32

  def self.new(a : Int32, b : Int32, c : Int32)
    expects a >= 0, a <= 100
    expects b >= 0, b <= 100
    expects c >= 0, c <= 100
    @a = a
    @b = b
    @c = c
  end

  def average : Int32
    (@a + @b + @c) / 3
  end

  def ref retake(c : Int32)
    expects c >= 0, c <= 100
    @c = c
  end
end

actor Main
  def self.new(env : Env)
    scores = Scores.new(70, 80, 90)
    env.out <~ print("#{scores.average}")
  end
end
```

```prove
main.spk:20:6: overflow: proved
main.spk:4:22: maintains @c <= 100 after Scores.new: proved
main.spk:4:22: maintains @c <= 100 after Scores.retake: proved
```

The rule turned up a second hole. With it, `retake` has to keep `@c` in range, and could not without an `expects` of its own.

The constructor keeps its `expects`. They say whose fault a bad score is: without them, a caller's 101 would be reported as a type that broke its own rule.

</details>

**Read more:** [Contracts: clauses](../../skills/sparkle/reference/contracts.md#clauses), [A `property` under `maintains`](property-and-maintains.md)
