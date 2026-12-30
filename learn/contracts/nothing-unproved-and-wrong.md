# Nothing unproved, and wrong

**Group:** [Contracts](../README.md#contracts)

```crystal
primitive Bill
  def total(price : UInt64, count : UInt64) : UInt64
    expects price <= 10_000, count <= 100
    price + count
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("3 at 250: #{Bill.total(250, 3)}")
  end
end
```

```text
3 at 250: 253
```

**Question.** `sparkle prove` reports `0 unproved` for this program. Three at 250 cost 750. What did the prover prove, and why did it not notice?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

List what the report names. Which of those lines is about the price of three?

</details>

<details>
<summary>Answer</summary>

None of them:

```prove
main.spk:4:5: overflow: proved
main.spk:10:35: expects price <= 10_000 of Bill.total: proved
main.spk:10:35: expects count <= 100 of Bill.total: proved
```

The sum fits in a `UInt64`, and the caller kept the bounds. Both are true. The prover answers the questions it is asked: those that every program raises, such as overflow, and those that your clauses add. Nobody asked what `total` should come to.

**“0 unproved” counts the questions, not the bugs.** Ask, and it answers:

```console
$ perl -pi -e 's/^(    )(expects price.*)/$1$2\n$1guarantees result == price * count/' main.spk
$ sparkle prove .
main.spk:4:16: guarantees result == price * count: counterexample, when count = 1, price = 0
```

Here the clause is nearly the body over again, and could carry the same mistake. That is common for a one-line method. A spec with a sum worked out by hand, `Bill.total(250, 3).should eq(750)`, is the better check of the formula; clauses earn more where a promise is shorter than the code that keeps it.

</details>

**Read more:** [The prover: methods without a contract](../../skills/sparkle/reference/prover.md#methods-without-a-contract), [Specs](../../skills/sparkle/reference/specs.md)
