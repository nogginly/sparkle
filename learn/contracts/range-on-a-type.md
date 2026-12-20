# A range on a type

**Group:** [Contracts](../README.md#contracts)

```crystal
primitive Ports
  def above(port : UInt16) : UInt16
    expects port >= 1024 && port <= 49151
    port + 1
  end

  def offset(port : UInt16) : UInt16
    expects port >= 1024 && port <= 49151
    port - 1024
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Ports.above(8080)} #{Ports.offset(8080)}")
    env.out <~ print("#{Ports.above(80)}")
  end
end
```

```prove
main.spk:4:5: overflow: proved
main.spk:9:5: overflow: proved
main.spk:16:25: expects port >= 1024 && port <= 49151 of Ports.above: counterexample
```

```console
$ sparkle run .
main.spk:3:13: contract failed in Ports.above: expects port >= 1024 && port <= 49151
```

**Question.** Ada states this range once, on a type: `subtype Port is Unsigned_16 range 1024 .. 49151`. Sparkle has no such constrained type, so each method repeats the range in its `expects`. Once there is a prover, does a constrained type become more useful, or less?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Look at the two kinds of line in the `prove` report. One is about using a port; the other is about making one. Without the prover, when would `Ports.above(80)` be caught?

</details>

<details>
<summary>Answer</summary>

More useful. A range on a type is a promise attached to the data rather than to each method, and the prover can use it in two ways.

1. **Where a value is used, it is a fact.** `port + 1` and `port - 1024` are proved because the range bounds `port`. A constrained type would give every method that fact for free, without an `expects` repeated in each.
2. **Where a value is made, it is an obligation.** Without a prover, a range is a check at run time, so `Ports.above(80)` is caught only when that line runs, as the session above shows. With one, the obligation is proved in advance at the place the value is made, and the counterexample on line 16 is reported before anything runs.

The cost is that every value that becomes a `Port` has to be shown in range. A port read from the command line needs a test first. So does arithmetic that gives a `Port`: if `above` returned a `Port`, it would need `port < 49151`, because 49151 + 1 is out of range. In Ada without a prover, these are run-time checks that may fail. With a prover, they are proof obligations that someone has to discharge.

Sparkle can get most of this today by wrapping the value in a type that `maintains` the range. The constructor's `expects` is the obligation, and the field, which only the constructor assigns, carries the fact into every method:

```crystal
class val Port
  maintains @n >= 1024 && @n <= 49151

  @n : UInt16

  def self.new(n : UInt16)
    expects n >= 1024 && n <= 49151
    @n = n
  end

  def above : UInt16
    @n + 1
  end
end
```

```prove
main.spk:2:13: maintains @n >= 1024 && @n <= 49151 after Port.new: proved
main.spk:12:5: overflow: proved
```

What it costs over a constrained type is an object for each port, where `UInt16` is a plain number.

</details>

**Read more:** [Contracts](../../skills/sparkle/reference/contracts.md), [Checked arithmetic](../../skills/sparkle/reference/types.md)
