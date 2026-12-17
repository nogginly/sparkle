# A call that a `break` can end

**Group:** [Blocks, control flow and narrowing](../README.md#blocks-control-flow-and-narrowing)

```crystal
primitive Keep
  def upto(xs : Array(Int32)) : Array(Int32)
    ys = Array(Int32).new
    xs.each do |x|
      yield x
      ys << x
    end
    ys
  end
end

actor Main
  def self.new(env : Env)
    ys = Keep.upto([1, 2, -3, 4]) do |x|
      break if x < 0
    end
    if ys
      env.out <~ print("kept #{ys.size}")
    else
      env.out <~ print("stopped early")
    end
  end
end
```

```text
stopped early
```

**Question.** `upto` returns an `Array(Int32)`, yet the program must test `if ys` before it can read `ys.size`. What is the type of `ys`? What would it be, in Crystal and in Sparkle, if the block said `break 0`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`break` in a block leaves the whole call, not just this run of the block. What does `upto` get to return when its block breaks?

</details>

<details>
<summary>Answer</summary>

`ys` is an `Array(Int32)?`. `break` leaves the whole call: the rest of `upto` is skipped, including the `ys` it ends with. The call ends with no array to give, so a bare `break` gives `nil`. `if ys` narrows it back to the array.

`break 0` gives the call the value `0`. Crystal would make the call's type the union of both ways out, `Array(Int32) | Int32`. Sparkle keeps the value a `break` gives in a local of the method's declared return type or `nil`, here `Array(Int32)?`, because the translator has no types of its own to build the union from. `break 0` is therefore an error. The note after it says what a `break` here may give:

```console
$ perl -pi -e 's/break if x < 0/break 0 if x < 0/; s/^    if ys$/    if true/' main.spk
$ sparkle check .
main.spk:15:13: could not infer literal type, no valid types found
`break` gives `upto` its value, which must be its return type, `Array(Int32)`, or nothing
```

The command also replaces `if ys` with `if true`. With a valued `break`, the call can no longer give `nil`, so `ys` is a plain `Array(Int32)` and `if ys` would be an error of its own.

</details>

**Read more:** [Blocks](../../skills/sparkle/reference/blocks.md), [Optionals and narrowing](../../skills/sparkle/reference/types.md)
