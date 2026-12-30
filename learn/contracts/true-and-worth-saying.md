# True, and worth saying

**Group:** [Contracts](../README.md#contracts)

```crystal
primitive Halves
  def half(n : USize) : USize
    guarantees result <= n, result >= 0
    n / 2
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Halves.half(9)}")
  end
end
```

```text
4
```

**Question.** Both promises are true, and both are proved. One of them is worth writing. Which, and what test tells them apart?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Try to write a body for `half` that breaks each one.

</details>

<details>
<summary>Answer</summary>

**Could a wrong body break it?** That is the test.

- `result <= n`: yes. `n + 1` breaks it, so the clause rules something out.
- `result >= 0`: no body can. `result` is a `USize`, which has no negative values. The clause repeats the type.

`sparkle prove` puts the same question to each clause, and names those that fail it:

```console
$ sparkle prove .
main.spk:3:29: guarantees result >= 0 of Halves.half says nothing: it holds whatever the body does
```

`result <= n` passes the test, but only just. A body that returned `n`, with no halving at all, would keep it. The clause says something, not everything. For that you would write `guarantees result == n / 2`.

</details>

**Read more:** [The prover: methods without a contract](../../skills/sparkle/reference/prover.md#methods-without-a-contract), [A clause with room in it](a-clause-with-room-in-it.md)
