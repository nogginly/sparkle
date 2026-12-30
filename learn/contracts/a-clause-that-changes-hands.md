# A clause that changes hands

**Group:** [Contracts](../README.md#contracts)

```crystal
interface Shape
  abstract def height : USize
    guarantees result <= 100
end

primitive Area
  def side(shape : box Shape) : USize
    shape.height * 2
  end
end
```

**Question.** The guarantee is about `height`, and `shape.height * 2` cannot overflow. Someone inserts a new line, `abstract def depth : USize`, just below `abstract def height : USize`. What changes, and does `sparkle prove` tell them?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

An abstract method has no `end`. How does Sparkle know which method a clause belongs to?

</details>

<details>
<summary>Answer</summary>

It belongs to the abstract method **above** it. With `depth` inserted, the clause is a promise about `depth`, and `height` promises nothing:

```console
$ sparkle prove .
main.spk:8:5: overflow: proved, assuming every other Shape.height
$ perl -pi -e 's/^(  abstract def )height(.*)/$1height$2\n$1depth$2/' main.spk
$ sparkle prove .
main.spk:9:5: overflow: counterexample
```

The prover tells them, but only through the back door: `side` relied on the bound, and lost it. Nothing says that a clause has moved. Had no method relied on `height`, there would have been silence, for both lines are legal and `depth` may well be at most 100.

The indentation makes the clause look as if it belongs to `height`'s block. Sparkle goes by the order of the lines, not by the indentation. So add a new abstract method **after** the clauses of the one above it, and leave a blank line between the two.

</details>

**Read more:** [Contracts: on an interface or a trait](../../skills/sparkle/reference/contracts.md#on-an-interface-or-a-trait)
