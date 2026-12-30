# One clause, two methods

**Group:** [Contracts](../README.md#contracts)

`_add` was meant to add 1.

```crystal
class Counter
  maintains @n <= 5

  @n : USize = 0

  def ref add
    guarantees @n <= 5
    _add if @n < 5
  end

  def ref _add
    expects @n < 5
    guarantees @n <= 5
    @n += 2
  end
end

actor Main
  def self.new(env : Env)
    counter = Counter.new
    3.times { counter.add }
  end
end
```

**Question.** Both methods guarantee `@n <= 5`, the type's own rule. The report says that one of the two clauses says nothing, and the other finds the bug. Which is which, and why?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

After which methods is `maintains` checked?

</details>

<details>
<summary>Answer</summary>

On `add` it says nothing. `maintains @n <= 5` is checked after every public method that may change the object, so the promise was already made. On `_add` it is the only one: `maintains` is **not** checked after a method whose name starts with `_`, which may leave the rule broken for its caller to mend.

```console
$ sparkle prove .
main.spk:7:16: guarantees @n <= 5: proved, assuming Counter._add
main.spk:13:16: guarantees @n <= 5: counterexample, when @n = 4
main.spk:7:16: guarantees @n <= 5 of Counter.add says nothing: it holds whatever the body does
```

Look at what `add` rests on: `assuming Counter._add`. It calls the helper, and believes it. Drop the clause from `_add`, and `add` has nothing to believe: the helper might have left anything in `@n`.

So a private method has to state what it leaves true, **because** nobody checks the type's rule after it. A public one need not repeat the rule. It should say what `maintains` cannot: what this call did.

</details>

**Read more:** [The prover: methods without a contract](../../skills/sparkle/reference/prover.md#methods-without-a-contract), [A rule broken for a line](a-rule-broken-for-a-line.md)
