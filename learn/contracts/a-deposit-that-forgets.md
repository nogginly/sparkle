# A deposit that forgets

**Group:** [Contracts](../README.md#contracts)

```crystal
class Account
  maintains @balance >= 0

  @balance : Int64 = 0

  def balance : Int64
    @balance
  end

  def ref deposit(amount : Int64)
    expects amount >= 0
    @balance = amount
  end
end

actor Main
  def self.new(env : Env)
    account = Account.new
    account.deposit(80)
    account.deposit(20)
    env.out <~ print("balance #{account.balance}")
  end
end
```

```text
balance 20
```

**Question.** 80 and 20 were paid in, and the balance is 20: `deposit` says `=` where it means `+=`. The type has a rule and the method has an `expects`. Does `sparkle prove --strict` complain, and which one clause would catch the bug?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Check each clause against the wrong body. Is any of them false?

</details>

<details>
<summary>Answer</summary>

None is false. 20 is not negative, so `maintains` holds, and the caller kept its side. Everything is proved:

```prove
main.spk:2:13: maintains @balance >= 0 after Account.deposit: proved
main.spk:20:5: expects amount >= 0 of Account.deposit: proved
```

`maintains` says what is **always** true of an account. It cannot say what **this call** did, and 20 is as good a balance as 100.

`--strict` does complain, though not of the bug. It cannot know what you meant, only that you did not say:

```console
$ sparkle prove . --strict
main.spk:10:11: Account.deposit changes a field, and no `guarantees` says how
```

Say it, and the bug has nowhere to hide:

```console
$ perl -pi -e 's/^(    )(expects amount >= 0)/$1$2\n$1guarantees \@balance == old(\@balance) + amount/' main.spk
$ sparkle prove .
main.spk:12:16: guarantees @balance == old(@balance) + amount: counterexample, when @balance = 1, amount = 0
```

The clause needs `old`: a promise about a change has to mention both ends of it.

</details>

**Read more:** [Contracts: clauses](../../skills/sparkle/reference/contracts.md#clauses), [The prover: methods without a contract](../../skills/sparkle/reference/prover.md#methods-without-a-contract)
