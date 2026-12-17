# A loop count from a negative number

**Group:** [Integers and conversions](../README.md#integers-and-conversions)

```crystal
primitive Tree
  def visit(children : Int32, out : OutStream)
    children.usize.times do |i|
      out <~ print("child #{i}")
    end
  end
end

actor Main
  def self.new(env : Env)
    Tree.visit(2, env.out)
  end
end
```

```text
child 0
child 1
```

```prove
main.spk:3:5: wraps: .usize
```

**Question.** `times` counts in `USize`, so `children` is converted with `.usize`. If `children` were -1, what would the loop do? Would `to_usize` be better, and what would `sparkle prove` say about it?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`.usize` is Pony's conversion, which wraps. Which `USize` has the same bits as -1?

</details>

<details>
<summary>Answer</summary>

`.usize` turns -1 into 18,446,744,073,709,551,615, the largest `USize`. The loop would run that many times. At a million lines a second, it would finish in about 585,000 years. The prover lists the conversion as `wraps: .usize`, a place where a value can change without a check.

`to_usize` is better. It stops the program at once, with `arithmetic overflow` at line 3, instead of running a loop that never ends. The prover then turns the conversion into an obligation and finds the value that breaks it. Say what callers must pass, and the obligation is proved, so the check is dropped from a `--prove` build and costs nothing:

```console
$ perl -pi -e 's/children\.usize/children.to_usize/' main.spk
$ sparkle prove .
main.spk:3:5: overflow: counterexample, when children = -1
$ perl -pi -e 's/^(  def visit.*)$/$1\n    expects children >= 0/' main.spk
$ sparkle prove .
main.spk:4:5: overflow: proved
```

Use the wrapping form where wrapping is what you mean, as in a hash. For a count, a size or an index, use the checked form.

</details>

**Read more:** [Checked arithmetic and conversions](../../skills/sparkle/reference/types.md), [Contracts](../../skills/sparkle/reference/contracts.md)
