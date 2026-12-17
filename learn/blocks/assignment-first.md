# An assignment that must come first

**Group:** [Blocks, control flow and narrowing](../README.md#blocks-control-flow-and-narrowing)

```crystal
actor Main
  def self.new(env : Env)
    queue = [5, 7] of Int64
    ready = false
    if ready
      if (v = queue.shift?) && v > 0
        env.out <~ print("took #{v}")
      end
    end
    env.out <~ print("left #{queue.size}")
  end
end
```

```text
left 2
```

**Question.** Join the two `if`s into one chain, `if ready && (v = queue.shift?) && v > 0`, and Sparkle refuses it. A plain local can sit anywhere in a chain: `if ready && x && x > 0` narrows `x`. Why must `v = expr` come first?

```console
$ perl -pi -e 's/^    if ready$/    if ready && (v = queue.shift?) && v > 0/' main.spk
$ sparkle check .
main.spk:5:18: to narrow `v`, put `v = …` first in the `&&` chain, or test the terms before it in an `if` around this one
```

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Pony narrows only in a `match`, so a narrowing `if` becomes `match` on its subjects, with the rest of the chain as the guard. When does a `match` evaluate its subject? When would Crystal evaluate `queue.shift?`?

</details>

<details>
<summary>Answer</summary>

A narrowing `if` becomes a `match`. The subjects are evaluated first, and the rest of the chain runs as the pattern's guard. That changes the order of evaluation.

- For a plain local, the change is harmless. Reading `x` early gives the same value as reading it late.
- `queue.shift?` changes the queue. Matched first, it would run before `ready` is tested and take the `5` even though `ready` is false. The program would print `left 1`, where Crystal prints `left 2`.

So Sparkle narrows a `v = expr` only where it leads the chain, which is where Crystal evaluates it first anyway. Anywhere else, the error asks you to move it or to nest the `if`s, as the program does.

A leading `v = expr` becomes a statement of its own, `v = queue.shift?`, followed by `if v && v > 0`. Pony cannot read `v` later in the same chain, where `v` might not be assigned.

</details>

**Read more:** [Optionals and narrowing](../../skills/sparkle/reference/types.md), the narrowing rules in [the translation spec](../../docs/step1-spec.md)
