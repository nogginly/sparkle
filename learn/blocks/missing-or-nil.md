# Missing, or there and `nil`

**Group:** [Blocks, control flow and narrowing](../README.md#blocks-control-flow-and-narrowing)

```crystal
actor Main
  def self.new(env : Env)
    ns = [1, nil] of Int32?
    3.times do |i|
      a = ns[i]? || 7
      b = ns[i]! rescue 7
      env.out <~ print("#{i}: #{a} #{b}")
    end
  end
end
```

**Question.** Both lines say "or else 7". What does the program print for each index? If `ns` were an `Array(Int32)`, could the two ever differ?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

One form asks "is the value `nil`?". The other asks "did the lookup fail?". At which index are the answers different?

</details>

<details>
<summary>Answer</summary>

```crystal
actor Main
  def self.new(env : Env)
    ns = [1, nil] of Int32?
    3.times do |i|
      a = ns[i]? || 7
      b = ns[i]! rescue 7
      env.out <~ print("#{i}: #{a} #{b}")
    end
  end
end
```

```text
0: 1 1
1: 7 nil
2: 7 7
```

| Index | What is there | `ns[i]? \|\| 7` | `ns[i]! rescue 7` |
|---|---|---|---|
| 0 | `1` | 1 | 1 |
| 1 | a stored `nil` | 7: the value is `nil` | `nil`: the lookup worked |
| 2 | nothing | 7: `[]?` gives `nil` | 7: the lookup failed |

`ns[i]?` gives `nil` for two different reasons, and `||` cannot tell them apart. `rescue` sees only the failure.

In an `Array(Int32)` no element can be `nil`, so "missing" is the only reason left and the two forms always agree. Sparkle relies on this. For an array or a hash of numbers it compiles the first form as the second, which saves Pony from allocating a number that may be `nil`. For `ns` it must not.

An `Array(Bool)` holds no `nil` either, but there `||` has a second reason to fall through: `false`. In Crystal, `flags[0]? || true` is `true` when the element is `false`. Sparkle refuses to guess, and says that a `Bool?` condition is ambiguous. The other form has one meaning:

```crystal
actor Main
  def self.new(env : Env)
    flags = [false]
    a = flags[0]! rescue true
    b = flags[1]! rescue true
    env.out <~ print("#{a} #{b}")
  end
end
```

```text
false true
```

</details>

**Read more:** [Optionals](../../skills/sparkle/reference/types.md#optionals), [Errors](../../skills/sparkle/reference/errors.md), *Nil* in [the translation spec](../../docs/step1-spec.md)
