# Projects

Any program worth keeping has this shape: code in `src/`, tests in `spec/`, and one type per file.

```text
account/
  src/
    main.spk            actor Main, and little else
    account.spk         class Account, with its contracts
  spec/
    spec_helper.spk     requires the code under test
    account_spec.spk    the examples for Account
```

A file is part of the program only when something requires it. `main.spk` requires what it uses, each file requires what it uses, and `spec_helper.spk` requires every type that has a spec.

## The work, in order

Run every command from the project's directory, `account/`.

| Step | Command | Done when |
|---|---|---|
| 1. Write a type with its contracts | `sparkle check src` | it prints nothing and exits 0 |
| 2. Write its spec | `sparkle spec` | `0 failures` |
| 3. Prove it | `sparkle prove src --strict` | `0 unproved`, no method is listed as stating no contract, and no clause as saying nothing |
| 4. Run it | `sparkle run src` | the output is right |
| 5. Look for leftovers | `sparkle lint` | it prints nothing and exits 0; after a fix, run steps 1 to 4 again |
| 6. Lay it out | `sparkle format` | always: it changes only space, so nothing needs to run again |

`sparkle lint` names what compiles but looks like a mistake. Fix the cause: delete what nothing uses, or use it. A field that is set and never read, such as `@expected_total` in a test's actor, often means a check that was never written.

```text
src/account.spk:12:5: `fee` is never read
src/account.spk:30:7: `_round` is never called
spec/account_spec.spk:9:3: this example tests nothing: it has no `should` or `expect_…`
```

Run it on the whole project, as a method may be called from another file. It has no switch to silence a finding; a local that only fills a place can start with `_`.

Take one type through steps 1 to 3 before you start the next. After any change to the code, run steps 1 to 3 again: a fix for the prover can break an example.

A spec and a proof answer different questions. A spec shows that the code gives the right answer for the cases you chose. A proof shows that what you wrote in the contracts, and the arithmetic, holds for every case. The prover does not read specs, and says nothing of a promise you did not write: with `guarantees @items.size == old(@items.size) - 1`, a `pop` that gives back the wrong item is still proved.

## An example

```text
# src/account.spk
class Account
  maintains @balance >= 0
  getter balance : Int64 = 0

  def ref deposit(amount : Int64)
    expects amount > 0, amount <= Int64.max_value - @balance
    guarantees @balance == old(@balance) + amount
    @balance += amount
  end

  def ref withdraw(amount : Int64)
    expects amount > 0, amount <= @balance
    guarantees @balance == old(@balance) - amount
    @balance -= amount
  end
end
```

```text
# src/main.spk
require "./account"

actor Main
  def self.new(env : Env)
    account = Account.new
    account.deposit(100)
    account.withdraw(30)
    env.out <~ print("balance: #{account.balance}")
  end
end
```

```text
# spec/spec_helper.spk
require "../src/account"
```

```text
# spec/account_spec.spk
require "./spec_helper"

describe Account do
  it "holds what is left after a withdrawal" do
    account = Account.new
    account.deposit(100)
    account.withdraw(30)
    account.balance.should eq(70)
  end

  it "refuses to be overdrawn" do
    expect_stop("expects amount <= @balance") { Account.new.withdraw(1) }
  end
end
```

```text
$ sparkle spec
..
2 examples, 0 failures

$ sparkle prove src --strict
account.spk:2:13: maintains @balance >= 0 after Account.withdraw: proved
account.spk:13:16: guarantees @balance == old(@balance) - amount: proved
main.spk:7:5: expects amount <= @balance of Account.withdraw: proved
11 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping
contracts: 2 of 2 methods state one

$ sparkle run src
balance: 70
```

(Some lines of the reports are left out.)

## Choosing contracts and examples

- **State with rules of its own** gets a class, such as `Stack` with `push` and `pop`, and not a bare array handed from method to method. The class can state the rules once, and keep the array to itself, so `--prove` can drop more of its checks.
- **A type that holds state** gets a `maintains` for what is always true of it.
- **A method that changes state or computes a value** gets a `guarantees` for what it did, and an `expects` for what it needs.
- **A rule about a result** belongs in a `maintains` on the result's type: `maintains @error == nil || @value == 0` on `Evaluation` speaks for every method that returns one.
- **A plain getter, or a `Main` that prints,** needs none. Do not write a clause that says nothing, such as `guarantees true`, to satisfy `--strict`.
- **An interface** needs no spec of its own: an example that sends to a stand-in tests the stand-in.
- **Actors that work together** get one example with the real ones wired as `main.spk` does, and a stand-in only for the output.
- **Each branch** gets an example, the error ones too: an unknown word, a bad number.
- **Each public method** gets an example of ordinary use and one at an edge: empty, zero, the largest value.
- **Each `expects`** gets an `expect_stop`. Each condition is reported on its own, so name one: `"expects amount <= @balance"`.
- **What the prover cannot model**, reported as `not covered`, needs an example most of all.

See [specs](specs.md) for `describe` and the matchers, [the prover](prover.md) for reading `prove`'s report, and [files](packages.md) for `require`.
