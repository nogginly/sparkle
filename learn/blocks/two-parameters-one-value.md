# Two block parameters, one value

**Group:** [Blocks, control flow and narrowing](../README.md#blocks-control-flow-and-narrowing)

```crystal
primitive Numbered
  def each(names : Array(String))
    names.each_with_index do |name, i|
      yield({i + 1, name})
    end
  end
end

actor Main
  def self.new(env : Env)
    Numbered.each(["ada", "grace"]) do |n, name|
      env.out <~ print("#{n}. #{name}")
    end
  end
end
```

```text
1. ada
2. grace
```

**Question.** The block names two parameters, `|n, name|`, and `each` yields one value, a tuple, which the block takes apart. Change the `yield` to give just `name`, a `String`. Which error will you see, and where? Does it lead you to the fix?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

The block's parameters are read from the yielded value as `value._1` and `value._2`, Pony's names for a tuple's parts. The method is copied into the caller, so where does ponyc see that code?

</details>

<details>
<summary>Answer</summary>

```console
$ perl -pi -e 's/yield\(\{i \+ 1, name\}\)/yield name/' main.spk
$ sparkle check .
main.spk:11:5: couldn't find '_1' in 'String'
the block names 2 parameters, which take a tuple apart, and is given a `String`: name one parameter, or yield a tuple
```

The error is at the call, line 11, because that is where the copied method and its block are checked. ponyc's own message names `_1`, which you never wrote, and doesn't say which side is wrong. So Sparkle adds the note on the next line, naming both fixes: a block that wants one value names one parameter, and a method that wants to give two yields a tuple. More errors follow, for `_2` and for the types of `n` and `name`. They all have the same cause, so read the first.

</details>

**Read more:** [Blocks](../../skills/sparkle/reference/blocks.md)
