# What a loop makes the prover forget

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

Each method sets `x` to 0, runs a loop, and returns `x + 1`.

```crystal
primitive Loops
  def untouched(n : USize, xs : Array(USize)) : USize
    x : USize = 0
    n.times { |k| xs << k }
    x + 1
  end

  def counted(n : USize) : USize
    x : USize = 0
    i : USize = 0
    while i < n
      x += 1
      i += 1
    end
    x + 1
  end
end
```

**Question.** Is `x + 1` provable after each loop? Neither loop has a `maintains`.

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

After a loop with no clause, what does the prover know about a variable the loop assigns? About one it never mentions?

</details>

<details>
<summary>Answer</summary>

In `untouched`, yes. In `counted`, no.

```prove
main.spk:5:5: overflow: proved
main.spk:15:5: overflow: counterexample, when x = 18446744073709551615
```

The prover can't follow a loop pass by pass, since it doesn't know how many passes there are. So after a loop it forgets every variable the loop assigns, and keeps every one the loop leaves alone. `untouched`'s loop only pushes onto `xs`, so `x` is still 0. `counted`'s loop assigns `x`, so `x` could be anything, including the largest `USize`.

The `x += 1` inside the loop gets a counterexample for the same reason. `maintains x == i` proves that one, since `i < n` then bounds `x`. It can't prove the `x + 1` after the loop, and rightly: with `n` the largest `USize`, `x` ends there.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md)
