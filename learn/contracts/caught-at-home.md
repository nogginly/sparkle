# Caught at home

**Group:** [Contracts](../README.md#contracts)

The customer chooses tea, pays, and is served.

```crystal
class Machine
  maintains @paid <= 500

  @paid : UInt32 = 0
  @tea : Bool = false

  def ref choose
    guarantees @tea, @paid == old(@paid)
    @tea = true
  end

  def ref coin(cents : UInt32)
    expects cents <= 100, @paid <= 400
    guarantees @paid == old(@paid) + cents
    @paid += cents
    @tea = false
  end

  def ref serve : String
    expects @tea, @paid >= 50
    guarantees !@tea, @paid == old(@paid) - 50
    @tea = false
    @paid -= 50
    "tea"
  end
end

actor Main
  def self.new(env : Env)
    machine = Machine.new
    machine.choose
    machine.coin(50)
    env.out <~ print(machine.serve)
  end
end
```

**Question.** `coin` drops the tea. Every promise that `Machine` makes is proved, and the prover complains of one line only, in `Main`. Why there, when `Main` has done nothing wrong? Which clause would move the complaint to `coin`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

What did `choose` promise about `@tea`, and which method since then said nothing of it?

</details>

<details>
<summary>Answer</summary>

`serve` expects tea, and by then there is none. The `expects` is where the loss is first **noticed**:

```console
$ sparkle prove .
main.spk:14:16: guarantees @paid == old(@paid) + cents: proved
main.spk:33:22: expects @tea of Machine.serve: counterexample
```

`coin` promises what it does to the money, and does it. That it also emptied the cup breaks no promise, as none mentions the cup. So the fault travels until it meets a clause that does, perhaps in another file.

Either of these stops it at the source. The first names what must survive:

```console
$ perl -pi -e 's/^(    guarantees \@paid == old\(\@paid\) \+ cents)/$1, \@tea == old(\@tea)/' main.spk
$ sparkle prove .
main.spk:14:45: guarantees @tea == old(@tea): counterexample, when @tea = true
```

The second, `modifies @paid`, says it of every other field at once.

A complaint about a caller that looks right is a clue. Follow the value back, and look for the method that touched it and did not say so. `sparkle prove --strict` lists those: `Machine.coin changes @tea, and no clause names it`.

</details>

**Read more:** [The prover: methods without a contract](../../skills/sparkle/reference/prover.md#methods-without-a-contract), [A field you forgot to mention](a-field-you-forgot.md)
