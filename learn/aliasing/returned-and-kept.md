# A returned array the callee also keeps

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

`Audit.last` gets the ledger's rows and checks they aren't empty. Then it calls `reset`, and finally takes `rows.size - 1`. `Audit.fresh` does the same with an array it builds itself.

```crystal
class Ledger
  @rows : Array(USize) = [] of USize

  def ref rows : Array(USize)
    @rows
  end

  def ref reset
    @rows.clear
  end
end

primitive Audit
  def last(ledger : Ledger) : USize
    rows = ledger.rows
    return 0 if rows.size == 0
    ledger.reset
    rows.size - 1
  end

  def fresh(n : USize) : USize
    rows = [] of USize
    n.times { |i| rows << i }
    return 0 if rows.size == 0
    Clock.tick
    rows.size - 1
  end
end

primitive Clock
  def tick
    None
  end
end
```

**Question.** `rows` in `last` is a fresh name, and the call to `reset` never mentions it. Why can't `sparkle prove` show that `rows.size - 1` in `last` is safe, when it can in `fresh`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

How many references to the array exist once `ledger.rows` returns?

</details>

<details>
<summary>Answer</summary>

Two. `ledger.rows` hands back a pointer to the same array the field `@rows` holds; nothing is copied. The caller's name is new, but the array is not, and the `Ledger` still holds a reference to it. Any later call that reaches the ledger can change the array through the field. Here `reset` empties it, so `rows.size - 1` really would underflow.

So the prover treats a returned array as *shared*: what it knows of the array holds only until the next call that might reach another holder. In `fresh`, `rows` is a new array that only the method can reach, and `Clock.tick` reaches nothing.

```prove
main.spk:18:5: overflow: counterexample
main.spk:26:5: overflow: proved
```

An analogy: you are handed a parcel, but the sender kept a spare key to the box. Trust what you saw inside only until the sender has a chance to visit.

An array stays unshared when no one else can hold a key:
- a new array (`[] of T`);
- an array a primitive builds from plain values (a primitive has no fields to keep it in);
- the result of a `recover` block.

</details>

**Read more:** [Contracts: what the prover may rely on](../../skills/sparkle/reference/contracts.md), [spec: the prove paragraph](../../docs/step1-spec.md)
