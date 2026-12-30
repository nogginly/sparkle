# A field you forgot to mention

**Group:** [Contracts](../README.md#contracts)

```crystal
class Machine
  maintains @paid <= 500, @stock <= 9

  @paid : UInt32 = 0
  @earned : UInt64 = 0
  @stock : UInt32 = 3

  def ref cancel : UInt32
    guarantees result == old(@paid), @paid == 0
    guarantees @earned == old(@earned), @stock == old(@stock)
    back = @paid
    @paid = 0
    back
  end

  def ref coin(cents : UInt32)
    expects cents <= 100, @paid <= 400
    guarantees @paid == old(@paid) + cents
    @paid += cents
    @stock = 9
  end
end

actor Main
  def self.new(env : Env)
    machine = Machine.new
    machine.coin(50)
    env.out <~ print("#{machine.cancel}")
  end
end
```

```text
50
```

**Question.** `cancel` spends two clauses on fields that it does not touch. `coin` does not mention `@stock`, though it fills the machine up, by mistake. Does `sparkle prove` notice? Would `modifies @paid` do the work of those two clauses in `cancel`, and why is it the safer habit?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Suppose you forget a field in each style. What does the reader, or the prover, take your silence to mean?

</details>

<details>
<summary>Answer</summary>

`prove` finds nothing wrong: every clause is true. Only `--strict` asks about the silence:

```console
$ sparkle prove . --strict
main.spk:18:16: guarantees @paid == old(@paid) + cents: proved
main.spk:16:11: Machine.coin changes @stock, and no clause names it
```

`modifies @paid` does replace the two clauses, and in `coin` it catches the mistake with no mention of the stock:

```console
$ perl -pi -e 's/^    guarantees \@earned.*/    modifies \@paid/; s/^(    )(guarantees \@paid == old.*)/$1$2\n$1modifies \@paid/' main.spk
$ sparkle prove .
main.spk:10:14: modifies @paid: proved, assuming Machine.coin
main.spk:19:14: modifies @paid: counterexample, @stock may change, when @stock = 0
```

The two styles read silence in opposite ways:

| You write | A field you forgot is | So forgetting |
|---|---|---|
| `guarantees @stock == old(@stock)`, one per field | free to change | hides a bug |
| `modifies @paid` | not allowed to change | gets you a question |

It is the difference between a list of people who may not come in and a list of those who may. The second stays right when a stranger turns up, or a new field.

</details>

**Read more:** [Contracts: what a method leaves alone](../../skills/sparkle/reference/contracts.md#what-a-method-leaves-alone), [The prover: methods without a contract](../../skills/sparkle/reference/prover.md#methods-without-a-contract)
