# `expects`, or `nil`

**Group:** [Contracts](../README.md#contracts)

Two ways to find the largest reading. Neither has an answer for an empty list, and each says so differently.

```crystal
primitive Readings
  def largest(xs : box Array(USize)) : USize
    expects xs.size > 0
    found = xs[0]! rescue unreachable
    xs.each { |x| found = x if x > found }
    found
  end

  def largest?(xs : box Array(USize)) : USize?
    return nil if xs.empty?
    largest(xs)
  end
end

actor Main
  def self.new(env : Env)
    readings = [2, 9, 4] of USize
    env.out <~ print("#{Readings.largest(readings)}")
    long = readings.select { |x| x > 20 }
    env.out <~ print("#{Readings.largest?(long)}")
  end
end
```

```text
9
nil
```

**Question.** Both programs are right. When would you make “not empty” an `expects`, and when a `nil`? What must you know of the callers to decide?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Who is in a position to know that the list has something in it, and what would they do if it had not?

</details>

<details>
<summary>Answer</summary>

Ask whether an empty list is a **mistake** or an **answer**.

- The first list is written in the program. If it were empty, someone would have made a mistake, and the program should stop where it was made. That is `expects`.
- The second is what a filter left. No reading above 20 is an ordinary day, and the caller has to print something. That is `nil`, and the type `USize?` makes the caller deal with it.

The prover follows the same line. The promise can be kept for a list whose size is known, and it is:

```prove
main.spk:18:25: expects xs.size > 0 of Readings.largest: proved
```

Call `largest` on what the filter left, and the prover asks the question for you:

```console
$ perl -pi -e 's/largest\?\(long\)/largest(long)/' main.spk
$ sparkle prove .
main.spk:20:25: expects xs.size > 0 of Readings.largest: counterexample
```

Input from outside, such as a file or an argument, is nobody's mistake, so it should never reach an `expects` untested. Note how `largest?` is written: it tests once, then relies on the `expects` of the other.

</details>

**Read more:** [Contracts: clauses](../../skills/sparkle/reference/contracts.md#clauses), [`rescue unreachable`, or a default](unreachable-or-a-default.md)
