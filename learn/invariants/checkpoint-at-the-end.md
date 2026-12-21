# The same clause at the end of the body

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

A `maintains` after statements is a checkpoint: it is checked where it stands, each time a pass reaches it. Here the same clause sits at the top of one loop and at the end of the other.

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

  def up_to_checkpoint(n : I32) : I32
    guarantees result >= n
    i : I32 = 0
    while i < n
      i += 1
      maintains i <= n
    end
    i
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Count.up_to_checkpoint(-1)} #{Count.up_to_checkpoint(3)}")
  end
end
```

```text
0 3
```

**Question.** After each pass, both clauses are checked at the same point: the end of the body. So why does `up` fail when `n = -1`, while `up_to_checkpoint` is proved with no `expects`, and even guarantees `result >= n`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Count the checks `up(-1)` makes, then those `up_to_checkpoint(-1)` makes. When does each loop first check its clause?

</details>

<details>
<summary>Answer</summary>

The two differ only in the first check. A clause at the top holds at the loop's head, so it is checked before the first test of the condition, even when no pass follows. A checkpoint is checked only when a pass reaches it, so the first check comes after a pass, when `i < n` was true.

```prove
main.spk:5:17: maintains i <= n on entry to the loop at 4:5: counterexample, when n = -1
main.spk:5:17: maintains i <= n after a pass of the loop at 4:5: proved
main.spk:16:17: maintains i <= n on first reaching it in the loop at 14:5: proved
main.spk:16:17: maintains i <= n on reaching it again in the loop at 14:5: proved
main.spk:12:16: guarantees result >= n: proved
```

The base case has moved. With the clause at the top, it is "true before the loop", which `n = -1` breaks. With a checkpoint, it is "true after the first pass", which only a run with `0 < n` has to meet: `i` becomes 1 and `1 <= n`.

After the loop the prover knows one of two things:
1. No pass ran: `i` is still 0, and `0 < n` was false.
2. The last pass reached the checkpoint: `i <= n`, and then `i < n` was false.

Either way `i >= n`, which is the guarantee.

What is lost: `up_to_checkpoint` never checks anything when no pass runs. That is fine here, since nothing has changed. But a checkpoint cannot catch a loop that starts from a bad state and never runs.

</details>

**Read more:** [Contracts: after statements](../../skills/sparkle/reference/contracts.md#after-statements), [spec: `maintains` after statements](../../docs/step1-spec.md#maintains-after-statements)
