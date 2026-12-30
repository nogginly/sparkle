# Two promises that cannot both hold

**Group:** [Contracts](../README.md#contracts)

`trusted` tells the prover to take a method's promises as given. This one promises that its result is 1, and that it is 2.

```crystal
require "random"

class Coin
  @rand : Rand = Rand.new(7, 0)

  trusted def ref flip : USize
    guarantees result == 1, result == 2
    @rand.int(2).usize
  end
end

actor Main
  def self.new(env : Env)
    n = Coin.new.flip
    env.out <~ print("#{n - 5}")
  end
end
```

**Question.** No number is both. What can the prover conclude about `n - 5`, which overflows for 1 and for 2? And what does the program print?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

If `n` is 1 and `n` is 2, then 1 is 2. What else follows?

</details>

<details>
<summary>Answer</summary>

It concludes that `n - 5` is safe:

```console
$ sparkle prove .
main.spk:15:25: overflow: proved, trusting Coin.flip
main.spk:7:16: the guarantees of Coin.flip cannot all hold: it would always stop the program
```

To prove a check, the prover looks for values that satisfy all it knows and break the check. Nothing satisfies `n == 1` and `n == 2`, so there is nothing to find, and **every** check is proved, true or not. Logicians have known it for centuries: from a contradiction, anything follows.

The program prints nothing. A `trusted` promise is checked in every build, so the first one that fails stops it, before `n` has a value:

```console
$ sparkle run .
main.spk:7:16: contract failed in Coin.flip: guarantees result == 1
```

This is why the report has a line for clauses that cannot all hold. Without it, a careless `trusted` would look like a triumph: nothing unproved anywhere below. When a proof seems too easy, check that what it rests on is possible.

</details>

**Read more:** [Contracts: around a library](../../skills/sparkle/reference/contracts.md#around-a-library), [A label that is wrong](a-wrong-label.md)
