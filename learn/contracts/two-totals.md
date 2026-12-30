# Two totals

**Group:** [Contracts](../README.md#contracts)

`Main` tells the printer what total to print, though the printer has been counting.

```crystal
actor Printer
  @env : Env
  @total : UInt64 = 0

  def self.new(env : Env)
    @env = env
  end

  on add(n : UInt64)
    expects n <= 1_000
    @total &+= n
  end

  on finish(total : UInt64)
    @env.out <~ print("total #{total}")
  end
end

actor Main
  def self.new(env : Env)
    printer = Printer.new(env)
    printer <~ add(30)
    printer <~ add(12)
    printer <~ finish(41)
  end
end
```

```text
total 41
```

**Question.** 30 and 12 make 42. Which one-line `expects` on `finish` would refuse the 41? Can the prover show, at `printer <~ finish(41)`, that it holds or that it does not?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

What does `Main` know of the printer's `@total` when it posts the message?

</details>

<details>
<summary>Answer</summary>

`expects total == @total`. It stops the program:

```console
$ perl -pi -e 's/^(  on finish.*)/$1\n    expects total == \@total/' main.spk
$ sparkle run .
main.spk:15:13: contract failed in Printer.finish: expects total == @total
$ sparkle prove .
main.spk:25:5: not covered: expects total == @total of Printer.finish: it reads the object's state, which the prover does not know here
```

The prover can do neither. A message is not a call: it is posted now and handled later, and other messages may be handled in between. Whatever `Main` knows about `@total` may be out of date by the time `finish` runs. So the clause is `not covered`, and its check stays in the program. `finish(42)` would get the same verdict.

That makes it a guard worth having, but there is a better repair. The clause says that `total` is always equal to something the printer already has. Then why send it? `on finish` with no parameter, printing `@total`, leaves nothing to disagree.

</details>

**Read more:** [Actors](../../skills/sparkle/reference/actors.md), [The prover: what it cannot model](../../skills/sparkle/reference/prover.md#what-it-cannot-model)
