# A float that looks like an integer

**Group:** [Integers and conversions](../README.md#integers-and-conversions)

```crystal
primitive Split
  def rest(f : Float64) : USize
    expects f > 2.0
    f.usize - 3
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Split.rest(3.5)}")
  end
end
```

```text
0
```

```prove
main.spk:4:5: overflow: counterexample
main.spk:4:5: wraps: .usize
main.spk:10:25: not covered: expects f > 2.0 of Split.rest: it uses something the prover cannot model
```

**Question.** The prover reads `x.usize` on an integer as `x` wrapped into `USize`, its value modulo 2^64. It uses that rule only where it can show `x` is an integer; anything else is an unknown `USize`. Suppose it used the rule for `f` too, reading `f > 2.0` as a fact about an integer. What would it conclude about `f.usize - 3`? What happens when the program passes 2.5?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Which integers are greater than 2? What does `.usize` do to 2.5?

</details>

<details>
<summary>Answer</summary>

Read as an integer, `f > 2` means `f >= 3`. Wrapping leaves 3 and above unchanged, so `f.usize - 3` cannot go below zero. The prover would call it proved, and a `--prove` build would drop the check.

But `f` is a float. `2.5` is greater than 2, and `.usize` truncates it to 2. Then 2 - 3 underflows. With the check dropped, the program would carry on with 18,446,744,073,709,551,615. Today the check stays, so the program stops instead:

```console
$ perl -pi -e 's/rest\(3\.5\)/rest(2.5)/' main.spk
$ sparkle run .
main.spk:4:5: arithmetic overflow
```

The modulo rule is not even true of floats. A float's `.usize` truncates and saturates: -5.0 and NaN give 0, and 1e30 gives the largest `USize`. A fact about an integer can't be carried over to a float. So the prover treats the result as unknown, keeps the check, and reports the clause on a float as not covered.

</details>

**Read more:** [A conversion the prover cannot model](../prover/unmodelled-conversion.md), the prove rules in [the translation spec](../../docs/step1-spec.md)
