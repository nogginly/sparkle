# A `property` under `maintains`

**Group:** [Contracts](../README.md#contracts)

```crystal
class Account
  maintains @balance <= @limit

  @balance : Int64 = 0
  property limit : Int64 = 100

  def ref deposit(amount : Int64)
    expects amount > 0, amount <= @limit - @balance
    @balance += amount
  end
end

actor Main
  def self.new(env : Env)
    account = Account.new
    account.deposit(80)
    account.limit = 50
    env.out <~ print("limit #{account.limit}")
  end
end
```

**Question.** `property limit` lets any caller set the limit. `maintains` is checked after every public method. Does `account.limit = 50` leave the account broken, and if not, who is blamed for it?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`property` writes two methods for you. Which of them changes the object, and is it public?

</details>

<details>
<summary>Answer</summary>

The account is not left broken: the program stops. `property limit` declares a getter and a setter, `limit=`. The setter is a public `ref` method, so `maintains` is checked after it like any other:

```console
$ sparkle run .
main.spk:2:13: contract failed after Account.limit=: maintains @balance <= @limit
```

The blame is misplaced, though. A failed `maintains` says the type broke its own rule, but the setter did only what it was asked; the caller chose 50. The prover agrees, and the doubt spreads: `deposit` is proved only on the assumption that `limit=` keeps the rule.

```console
$ sparkle prove .
main.spk:2:13: maintains @balance <= @limit after Account.limit=: counterexample, when @balance = 1, value = 0
main.spk:2:13: maintains @balance <= @limit after Account.deposit: proved, assuming Account.limit=
```

Write the setter yourself, with an `expects` that keeps the rule. Then a bad value is the caller's fault, reported at the call, and every method of `Account` is proved:

```crystal
class Account
  maintains @balance <= @limit

  @balance : Int64 = 0
  getter limit : Int64 = 100

  def ref limit=(value : Int64)
    expects value >= @balance
    @limit = value
  end
end
```

```prove
main.spk:2:13: maintains @balance <= @limit after Account.new: proved
main.spk:2:13: maintains @balance <= @limit after Account.limit=: proved
```

So `property` suits a field that no `maintains` names, or one that any value of its type keeps. For a field the rule names, a `getter` and a setter with `expects`.

</details>

**Read more:** [Contracts](../../skills/sparkle/reference/contracts.md), [Accessors](../../docs/step1-spec.md)
