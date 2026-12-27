# A label that is wrong

**Group:** [Contracts](../README.md#contracts)

`Dice` wraps a library that knows nothing of contracts. The library counts from 0, which its wrapper has overlooked.

```crystal
require "random"

class Dice
  @rand : Rand = Rand.new(7, 0)

  trusted def ref roll : USize
    guarantees result >= 1, result <= 6
    @rand.int(6).usize
  end
end

class Pool
  def ref share(dice : Dice) : USize
    n = dice.roll
    n - 1
  end
end
```

**Question.** `n - 1` overflows when `n` is 0. What does `sparkle prove` say of it? And when the program is built with `--release --prove`, what happens at the first 0: does it stop, and if so, where?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

A `trusted` contract is taken as given by the prover. Who else reads it?

</details>

<details>
<summary>Answer</summary>

The prover believes the label, so it finds nothing wrong. It says whose word it took:

```prove
main.spk:7:16: guarantees result >= 1: trusted, checked when it runs
main.spk:17:5: overflow: proved, trusting Dice.roll
```

`--prove` then drops the check of `n - 1`. Without one, 0 less 1 would be 18,446,744,073,709,551,615, and the program would carry on with it.

It does not come to that. The program reads the label too, in every build, and stops where the lie is told rather than where it hurts:

```text
main.spk:7:16: contract failed in Dice.roll: guarantees result >= 1
```

An ordinary `guarantees` is not checked under `--release`. That is safe for another reason: a caller of one that is not proved is `proved, assuming`, and keeps its own check.

</details>

**Read more:** [Contracts: around a library](../../skills/sparkle/reference/contracts.md#around-a-library), [Trusted code](../../docs/trusted-design.md)
