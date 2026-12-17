# A `next` that gives a value

**Group:** [Blocks, control flow and narrowing](../README.md#blocks-control-flow-and-narrowing)

```crystal
class Bag
  @items : Array(Int32)

  def self.new(items : Array(Int32))
    @items = items
  end

  def total(&block : Int32 -> Int32) : Int32
    sum = 0
    @items.each do |x|
      sum += yield x
    end
    sum
  end
end

actor Main
  def self.new(env : Env)
    bag = Bag.new([3, -5, 4])
    t = bag.total do |x|
      next 0 if x < 0
      x
    end
    env.out <~ print("#{t}")
  end
end
```

```text
7
```

**Question.** Take the block's type off `total`, leaving `def total : Int32`, and `next 0` becomes an error. A `next` in a `while` loop never needs a type declared. Why does a `next` that gives a value need one?

```console
$ perl -pi -e 's/def total\(&block : Int32 -> Int32\)/def total/' main.spk
$ sparkle check .
main.spk:21:7: `next` with a value needs `total` to declare its block's type, as `&block : A -> T`
```

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Each run of the block becomes a Pony loop that runs once, and `next 0` leaves it with `break 0`. A Pony loop is an expression. What is its value when it ends without a `break`?

</details>

<details>
<summary>Answer</summary>

`total` is copied into `Main`, and each run of the block becomes `repeat … until true`, a loop that runs once. `next 0` becomes `break 0`, which leaves the loop with the value `0`. When the block runs to its end, the loop gives the block's last value, `x`.

A Pony loop also has an `else`, the value it gives when it ends without a `break`. Every branch of the loop must have the block's type, `Int32`, the `else` included. Here the `else` is never reached, so Sparkle fills it with a call that never returns, `absurd[Int32]()`. Pony does not infer that `Int32`: it must be written out. The translator has no types of its own, so it takes the type from the method's declaration.

A `next` in a `while` gives no value. The loop's value goes unused, so there is no type to write.

</details>

**Read more:** [Blocks](../../skills/sparkle/reference/blocks.md), the `yield` rules in [the translation spec](../../docs/step1-spec.md#yield-step-2)
