# Asking more, asking less

**Group:** [Contracts](../README.md#contracts)

`Sink` accepts numbers up to 10. Two actors include it, with terms of their own.

```crystal
interface tag Sink
  abstract on put(n : USize)
    expects n <= 10
end

actor Wide
  include Sink

  on put(n : USize)
    expects n <= 20
  end
end

actor Narrow
  include Sink

  on put(n : USize)
    expects n <= 3
  end
end

actor Main
  def self.new(env : Env)
    sinks = [Wide.new, Narrow.new] of Sink
    sinks.each { |sink| sink <~ put(7) }
  end
end
```

**Question.** One of the two is refused by the prover. Which, and why may an actor ask for less than its interface, but not for more?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`Main` sends 7. It has read `Sink`, and nothing else.

</details>

<details>
<summary>Answer</summary>

`Narrow` is refused:

```console
$ sparkle prove .
main.spk:10:13: expects n <= 20 allows all that Sink.put does: proved
main.spk:18:13: expects n <= 3 allows all that Sink.put does: counterexample, when n = 4
main.spk:25:25: expects n <= 10 of Sink.put: proved
$ sparkle run .
main.spk:18:13: contract failed in Narrow.put: expects n <= 3
```

`expects` is what the **caller** owes. `Main` holds a `Sink`, does not know which actor is behind it, and owes `n <= 10`. It pays that with 7.

- `Wide` takes up to 20, so it takes all that a `Sink` must. The extra room costs nobody anything.
- `Narrow` turns down 4 to 10, which `Sink` said were welcome. The caller has kept its side and is stopped anyway.

Think of a shop whose sign says that it takes notes up to 10. A branch may take a 20. It may not refuse a 7.

Promises go the other way. A `guarantees` is what the caller **gets**, so an actor or class behind an interface may promise more, never less.

</details>

**Read more:** [Contracts: on an interface or a trait](../../skills/sparkle/reference/contracts.md#on-an-interface-or-a-trait)
