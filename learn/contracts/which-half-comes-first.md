# Which half comes first

**Group:** [Contracts](../README.md#contracts)

`left` and `right` make the same promise, with its halves the other way round.

```crystal
primitive Share
  def left(a : UInt32, b : UInt32) : UInt32
    guarantees b == 0 || result == a / b
    b == 0 ? 0 : a / b
  end

  def right(a : UInt32, b : UInt32) : UInt32
    guarantees result == a / b || b == 0
    b == 0 ? 0 : a / b
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Share.left(7, 0)}")
    env.out <~ print("#{Share.right(7, 0)}")
  end
end
```

**Question.** In logic `P or Q` and `Q or P` are the same. The prover accepts one of these and refuses the other. Which, and why? What happens at `Share.right(7, 0)`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

How would you work out the clause yourself, from left to right, when `b` is 0?

</details>

<details>
<summary>Answer</summary>

It refuses `right`. A clause is code: it is evaluated, left to right, and `||` stops at the first half that is true.

- In `left`, `b == 0` is tested first. When it is true, the division is never reached.
- In `right`, `a / b` comes first, and divides by zero before anyone asks about `b`.

```console
$ sparkle prove .
main.spk:3:16: guarantees b == 0 || result == a / b: proved
main.spk:8:16: guarantees result == a / b || b == 0: counterexample, when a = 0, b = 0
$ sparkle run .
main.spk:8:26: division by zero
```

The body of `right` is fine. It is the clause that stops the program, in a build that checks it.

So the prover has two questions about each clause: does it hold, and can it be worked out at all? Put the test that makes the rest safe first, in a clause as in an `if`: `i < xs.size && xs[i]! > 0`, not the reverse.

</details>

**Read more:** [Contracts: clauses](../../skills/sparkle/reference/contracts.md#clauses)
