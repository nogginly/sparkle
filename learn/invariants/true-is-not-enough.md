# True at every pass, and still not proved

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

Both loops add 3 to `@n` five times, starting from 0. `@n` takes the values 0, 3, 6, 9, 12 and 15.

```crystal
class Counter
  @n : U32 = 0

  def ref loose
    expects @n == 0
    i : U32 = 0
    while i < 5
      maintains @n <= 15
      @n += 3
      i += 1
    end
  end

  def ref tight
    expects @n == 0
    i : U32 = 0
    while i < 5
      maintains @n == 3 * i && i <= 5
      @n += 3
      i += 1
    end
  end
end
```

**Question.** `@n <= 15` is true at every test of `loose`'s loop, yet the prover finds a counterexample after a pass, when `@n` is 13. Why does a true clause fail? Why does `tight`'s clause pass?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

From `@n <= 15` alone, what can you say about `@n + 3`?

</details>

<details>
<summary>Answer</summary>

The step assumes only the clause and the condition. `@n <= 15` allows `@n = 13`, and then `@n + 3 = 16`. The clause is true of the loop, but too weak to carry itself across a pass: it isn't *inductive*.

```prove
main.spk:8:17: maintains @n <= 15 after a pass of the loop at 7:5: counterexample, when @n in the loop = 13
main.spk:18:17: maintains @n == 3 * i && i <= 5 after a pass of the loop at 17:5: proved
```

`tight` ties `@n` to the counter. From `@n == 3 * i`, `i < 5` and the pass's `@n += 3; i += 1`, the new values satisfy `@n == 3 * i` again, with `i <= 5`. And `@n <= 15` follows from `@n == 3 * i && i <= 5`.

The general move: when a clause is true but not inductive, say *how* the changing values relate to each other, not just how big they get.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md)
