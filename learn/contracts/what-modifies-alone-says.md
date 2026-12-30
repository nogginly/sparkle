# What `modifies` alone tells a caller

**Group:** [Contracts](../README.md#contracts)

`spin` says how `@spins` changes. Of `@tail` it says only that it may change.

```crystal
class Reel
  maintains @tail < 3

  @tail : USize = 0
  @spins : USize = 0
  @prize : UInt32 = 50

  def ref spin
    expects @spins < 100
    guarantees @spins == old(@spins) + 1
    modifies @tail, @spins
    @tail = (@tail + 1) % 3
    @spins += 1
  end

  def ref play
    expects @spins < 100
    guarantees @spins > 0
    guarantees @prize == old(@prize)
    guarantees @tail != old(@tail)
    spin
  end

  def show : String
    "#{@tail}"
  end
end

actor Main
  def self.new(env : Env)
    reel = Reel.new
    reel.play
    env.out <~ print("tail #{reel.show}")
  end
end
```

```text
tail 1
```

**Question.** `play` does nothing but call `spin`, and makes three promises. All three are true. Which can be proved, given only what `spin` states?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

For each field, what does a caller of `spin` know after the call: its value, that it is unchanged, or neither?

</details>

<details>
<summary>Answer</summary>

The first two:

```console
$ sparkle prove .
main.spk:18:16: guarantees @spins > 0: proved, assuming Reel.play
main.spk:19:16: guarantees @prize == old(@prize): proved, assuming Reel.play
main.spk:20:16: guarantees @tail != old(@tail): counterexample, when @tail = 0
```

| Field | What `spin` says | What `play` knows after it |
|---|---|---|
| `@spins` | a `guarantees`, and it is listed | one more than before |
| `@prize` | nothing: `modifies` leaves it out | exactly what it was |
| `@tail` | it is listed, and no more | 0, 1 or 2, from `maintains`; maybe what it was |

The surprise is `@prize`. Saying nothing of it, next to a `modifies`, is a promise that it did not change. Listing `@tail` is the **weaker** statement: it takes that promise back.

`(@tail + 1) % 3` is never `@tail`, but that is in the body of `spin`, and a caller knows a method by its clauses. State it, and the third is proved too: `guarantees @tail == (old(@tail) + 1) % 3`.

`--strict` accepts `spin` as it stands: it has a `guarantees`, and each field that it changes is named. “I touched it, and won't say how” is an honest answer. Saying nothing at all is not.

</details>

**Read more:** [Contracts: what a method leaves alone](../../skills/sparkle/reference/contracts.md#what-a-method-leaves-alone), [The prover: methods without a contract](../../skills/sparkle/reference/prover.md#methods-without-a-contract)
