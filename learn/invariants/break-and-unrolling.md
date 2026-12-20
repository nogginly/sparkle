# A `break` that stops the unrolling

**Group:** [Loops and invariants](../README.md#loops-and-invariants)

```crystal
primitive Tally
  def fill : Int32
    total = 0
    3.times do
      total += 2
      break if total > 5
    end
    total
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Tally.fill}")
  end
end
```

```text
6
```

```prove
main.spk:5:7: overflow: counterexample, when total = 2147483646
```

```console
$ perl -ni -e 'print unless /break if/' main.spk
$ sparkle prove .
main.spk:5:7: overflow: proved
```

**Question.** Without the `break`, the prover unrolls the three runs: it walks the block once for each, from the exact state, and proves `total += 2`. With the `break`, it treats the block as a loop and finds a counterexample that can never happen. Suppose it unrolled anyway. After run 1, what would it have to carry into run 2 that it does not need without `break`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Without `break`, how many ways are there to reach the start of run 2? With it, how many ways are there to reach the line after `3.times`?

</details>

<details>
<summary>Answer</summary>

A condition on the path: run 2 happens only if run 1 did not break, so its start must assume `total <= 5` after run 1. Without `break` there is one path through the runs and nothing to assume; each run starts where the last ended.

The other side is the exit. Without `break` the call ends one way, after run 3. With it there is one exit per run, plus the end, so the state after `3.times` is a join of four states, each with its own path condition. Here the values are exact, so each condition is simply true or false. Where they are unknown, every run adds an exit that the prover has to carry to the end.

Today the prover takes the other road. It walks the block as a loop and assumes nothing about `total` at the start of a run, so it needs an invariant:

```crystal
primitive Tally
  def fill : Int32
    total = 0
    3.times do
      maintains total <= 6
      total += 2
      break if total > 5
    end
    total
  end
end
```

```prove
main.spk:5:17: maintains total <= 6 at the start of a run of the block at 4:5: proved
main.spk:5:17: maintains total <= 6 after a run of the block at 4:5: proved
main.spk:6:7: overflow: proved
```

The step is proved because the `break` does the work. A run that leaves `total` above 5 breaks before the end check, so the check at the end of a run only ever sees `total <= 5`.

</details>

**Read more:** [Contracts: in a block](../../skills/sparkle/reference/contracts.md#in-a-block), [Unrolling](../../docs/step1-spec.md#maintains-in-a-block)
