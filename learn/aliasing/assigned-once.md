# A field assigned once

**Group:** [Aliasing and sharing](../README.md#aliasing-and-sharing)

`Grid` sets `@side` in its constructor; `Late` sets it in `start`, which the program calls once. Each method then calls out before using `@side`.

```crystal
class Grid
  @side : USize

  def self.new(side : USize)
    @side = side
  end

  def cells(other : Other) : USize
    expects @side <= 4_294_967_295
    other.poke
    @side * @side
  end
end

class Late
  @side : USize = 0

  def ref start(side : USize)
    @side = side
  end

  def cells(other : Other) : USize
    expects @side <= 4_294_967_295
    other.poke
    @side * @side
  end
end

class Other
  @late : Late? = nil

  def ref hold(late : Late)
    @late = late
  end

  def ref poke
    if late = @late
      late.start(0)
    end
  end
end
```

**Question.** `Late`'s `start` is called exactly once in the program, like `Grid`'s constructor. Why is `@side * @side` proved in `Grid` but a counterexample in `Late`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

"Exactly once" is a fact about this program's calls. Which of the two is a rule that the language guarantees?

</details>

<details>
<summary>Answer</summary>

A constructor runs once per object, before anyone else holds the object. After that, if only constructors assign `@side`, nothing can change it, and the prover may keep `expects @side <= 4_294_967_295` across `other.poke`. `Grid`'s check is proved and dropped.

`start` is an ordinary `ref` method. That the program calls it once is a fact about today's callers, not a rule of the type. Anyone holding a `ref` to the `Late` can call it again, and `other.poke` might be such a caller: an `Other` can hold a `Late`, perhaps this one. So after the call, `@side` is unknown, and the `expects` no longer covers it. Had `Other` no field that leads to a `Late`, the prover would see that from its types, and keep `@side` in both.

```prove
main.spk:11:5: overflow: proved
main.spk:25:5: overflow: counterexample
```

Savina's apsp benchmark has this shape: `@per_side` is set in the `start` message handler, so it isn't treated as fixed. A handler is like `start` here, since it can be sent again. To make a field fixed, set it in the constructor.

</details>

**Read more:** [Contracts: what the prover may rely on](../../skills/sparkle/reference/contracts.md)
