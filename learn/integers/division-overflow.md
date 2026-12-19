# A division that overflows

**Group:** [Integers and conversions](../README.md#integers-and-conversions)

```crystal
primitive Ratio
  def per(total : Int32, parts : Int32) : Int32
    expects parts != 0
    total / parts
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Ratio.per(-12, 4)}")
    env.out <~ print("#{Ratio.per(Int32.min_value, -1)}")
  end
end
```

```prove
main.spk:4:5: overflow: counterexample, when parts = -1, total = -2147483648
```

```console
$ sparkle run .
main.spk:4:5: arithmetic overflow
```

**Question.** `expects parts != 0` rules out division by zero. Dividing never makes a number larger, so how can `total / parts` overflow?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Write down the smallest and the largest `Int32`. Are they the same distance from zero?

</details>

<details>
<summary>Answer</summary>

An `Int32` runs from -2,147,483,648 to 2,147,483,647. There is one more negative number than there are positive ones, because zero takes a place on the positive side. Dividing the smallest by -1 gives 2,147,483,648, one past the largest. It is the only signed division that overflows, and no unsigned division can. Negating the smallest, `-total`, fails for the same reason.

"Never makes a number larger" is true of the size of the number, not of its sign. A division by -1 flips the sign, and the positive side has no room for the result.

Either precondition below proves the division. The first is simpler; the second is exact.

```crystal
primitive Ratio
  def per(total : Int32, parts : Int32) : Int32
    expects parts != 0 && (parts != -1 || total != Int32.min_value)
    total / parts
  end
end
```

```prove
main.spk:4:5: overflow: proved
```

`expects parts > 0` proves it too.

</details>

**Read more:** [Checked arithmetic](../../skills/sparkle/reference/types.md), [Contracts](../../skills/sparkle/reference/contracts.md)
