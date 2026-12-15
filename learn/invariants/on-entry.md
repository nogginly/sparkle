# On entry, before the first pass

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

`maintains` on a loop holds each time the loop tests its condition: before the first pass as well as after each one.

```crystal
primitive Count
  def up(n : I32) : I32
    i : I32 = 0
    while i < n
      maintains i <= n
      i += 1
    end
    i
  end

  def up_from_zero(n : I32) : I32
    expects n >= 0
    i : I32 = 0
    while i < n
      maintains i <= n
      i += 1
    end
    i
  end
end
```

**Question.** `up` and `up_from_zero` differ by one line. In `up`, `prove` shows that every pass keeps `i <= n`, yet finds a counterexample on entry, when `n = -1`. What goes wrong there, and why does `expects n >= 0` fix it?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

How many passes does `up(-1)` make? Is the clause checked anyway?

</details>

<details>
<summary>Answer</summary>

`up(-1)` makes no passes, since `0 < -1` is false. But the loop still tests its condition once, and the clause is checked at that test. At that point `i` is 0 and `n` is -1, so `i <= n` is false and the program stops with a contract failure.

```prove
main.spk:5:17: maintains i <= n on entry to the loop at 4:5: counterexample, when n = -1
main.spk:5:17: maintains i <= n after a pass of the loop at 4:5: proved
main.spk:15:17: maintains i <= n on entry to the loop at 14:5: proved
```

A loop invariant takes two proofs, like a proof by induction:
1. **On entry:** it holds before the first test. That is the base case, and it is about what comes *before* the loop.
2. **After a pass:** if it held and the condition was true, it holds again. That is the step.

`up` passes the step and fails the base case. `expects n >= 0` passes the problem to the caller, who must not call `up(-1)`. `maintains i <= n || n < 0` would also work, but it says less.

</details>

**Read more:** [Contracts: loops and blocks](../../skills/sparkle/reference/contracts.md), [spec: the prove paragraph](../../docs/step1-spec.md)
