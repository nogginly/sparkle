# A rule broken for a line

**Group:** [Contracts](../README.md#contracts)

A shelf has room for three books, there or promised. `check` stands for any public method that `deliver` might call halfway.

```crystal
class Shelf
  maintains @items.size + @promised <= 3

  @items : Array(String) = [] of String
  @promised : USize = 0
  @checked : Bool = false

  def ref promise
    expects @items.size + @promised < 3
    @promised += 1
  end

  def ref deliver(item : String)
    expects @promised > 0
    @items << item
    check
    @promised -= 1
  end

  def ref check
    modifies @checked
    @checked = true
  end
end

actor Main
  def self.new(env : Env)
    shelf = Shelf.new
    3.times { shelf.promise }
    shelf.deliver("atlas")
    env.out <~ print("delivered")
  end
end
```

**Question.** When `deliver` returns, one more book is there and one fewer is promised, so the rule holds. Yet the program stops. Where, and would it help to swap `@items << item` and `@promised -= 1`?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Work out `@items.size + @promised` at each line of `deliver`, starting from an empty shelf with 3 promised.

</details>

<details>
<summary>Answer</summary>

It stops after `check`. At that point the book is on the shelf and still promised, which makes 4:

```console
$ sparkle run .
main.spk:2:13: contract failed after Shelf.check: maintains @items.size + @promised <= 3
$ sparkle prove .
main.spk:16:5: maintains @items.size + @promised <= 3 before Shelf.check: counterexample, when @items.size = 0, @promised = 3
```

`maintains` is a rule for when nobody is halfway through a change. `deliver` may break it between two lines, as long as it holds at the end. Calling a public method in the middle opens the door while the room is untidy.

Swapping helps, here:

```crystal
class Shelf
  maintains @items.size + @promised <= 3

  @items : Array(String) = [] of String
  @promised : USize = 0
  @checked : Bool = false

  def ref promise
    expects @items.size + @promised < 3
    @promised += 1
  end

  def ref deliver(item : String)
    expects @promised > 0
    @promised -= 1
    check
    @items << item
  end

  def ref check
    modifies @checked
    @checked = true
  end
end

actor Main
  def self.new(env : Env)
    shelf = Shelf.new
    3.times { shelf.promise }
    shelf.deliver("atlas")
    env.out <~ print("delivered")
  end
end
```

```prove
main.spk:16:5: maintains @items.size + @promised <= 3 before Shelf.check: proved
main.spk:2:13: maintains @items.size + @promised <= 3 after Shelf.deliver: proved
```

The sum now dips to 2 and comes back to 3, and the rule is `<=`. That is luck as much as design: had it said `== 3`, either order would break it halfway. No order of two assignments can keep a rule about both fields at every line, which is why it is checked after methods, not after assignments.

</details>

**Read more:** [Contracts: clauses](../../skills/sparkle/reference/contracts.md#clauses), [One rule across three fields](three-fields-one-rule.md)
