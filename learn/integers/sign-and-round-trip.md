# A conversion that comes back unchanged

**Group:** [Integers and conversions](../README.md#integers-and-conversions)

```crystal
actor Main
  def self.new(env : Env)
    x : Int32 = -1
    wide = x.u64
    env.out <~ print("#{wide} #{wide.i32}")
  end
end
```

```text
18446744073709551615 -1
```

**Question.** `x.u64` wraps; `x.to_u64` is checked. A checked conversion fails unless two things hold: turning the result back gives `x`, and the sign is kept. Turning 18446744073709551615 back into an `Int32` gives -1, as the output shows, so the round trip passes. Which part stops `x.to_u64`? What does the other part catch that this one can't?

```console
$ perl -pi -e 's/wide = x\.u64/wide = x.to_u64/' main.spk
$ sparkle run .
main.spk:4:12: arithmetic overflow
```

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Converting -1 to `UInt64` keeps all 32 bits and adds more; converting back keeps the low 32. What does each direction lose? Then try `300.to_u8`.

</details>

<details>
<summary>Answer</summary>

The sign check stops it: -1 is negative, and 18446744073709551615 is not.

The round trip can't. Going from `Int32` to `UInt64` keeps every bit of -1, and coming back keeps the low 32, which are -1's bits. Nothing is lost, so the value returns unchanged, even though the `UInt64` means something else.

The round trip catches the other kind of failure, where bits are lost. `300.to_u8` gives 44, the low 8 bits, and 44 turned back is 44, not 300. Both are positive, so the sign check passes it. Each check catches what the other misses: a conversion that drops bits, and one that reads the same bits with another sign.

</details>

**Read more:** [Checked arithmetic and conversions](../../skills/sparkle/reference/types.md), the conversion rules in [the translation spec](../../docs/step1-spec.md#checked-arithmetic)
