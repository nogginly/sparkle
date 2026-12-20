# Children read through a `box`

**Group:** [Capabilities and classes](../README.md#capabilities-and-classes)

```crystal
class Node
  getter children : Array(Node) = [] of Node
  getter name : String

  def self.new(name : String)
    @name = name
  end

  def ref adopt(child : Node)
    @children << child
  end
end

primitive Tree
  def count(node : box Node) : USize
    total : USize = 1
    node.children.each do |child|
      total += count(child)
    end
    total
  end
end

actor Main
  def self.new(env : Env)
    root = Node.new("root")
    root.adopt(Node.new("a"))
    root.adopt(Node.new("b"))
    env.out <~ print("#{Tree.count(root)}")
  end
end
```

```text
3
```

**Question.** `getter children` returns `this->Array(Node)`: the array as seen through the reference the caller holds. `count` holds a `box Node`. What can it do with `node.children` and with each `child`, and why is that the safe answer?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`count` accepts any `Node` it can read. Which capabilities can be passed where `box` is expected, and could any of them be shared between actors?

</details>

<details>
<summary>Answer</summary>

It can read, and nothing more. Through a `box`, `this->Array(Node)` is a `box Array(Node)`, and each element read from it is a `box Node`. So `count` can take the size, iterate, read `child.name` and pass `child` to itself, since `count` asks for `box`. It cannot push onto the array or call `child.adopt`:

```console
$ perl -pi -e 's/^      total \+= count\(child\)$/      child.adopt(Node.new("x"))\n      total += count(child)/' main.spk
$ sparkle check .
main.spk:18:13: receiver type is not a subtype of target type
this call changes its receiver, which is `box` here: read-only, as is anything read through a `box`, such as a getter's result. To change it, hold the object as `ref`
main.spk:18:7: receiver type: box Node
```

`box` means "I may read this; someone else may hold it as `ref`, or it may be `val`." A `val` tree can go to `count` as well:

```crystal
class Node
  getter children : Array(Node) = [] of Node
  getter name : String

  def self.new(name : String)
    @name = name
  end

  def ref adopt(child : Node)
    @children << child
  end
end

primitive Tree
  def count(node : box Node) : USize
    total : USize = 1
    node.children.each do |child|
      total += count(child)
    end
    total
  end
end

actor Main
  def self.new(env : Env)
    shared = recover val do
      root = Node.new("root")
      root.adopt(Node.new("a"))
      root
    end
    env.out <~ print("#{Tree.count(shared)}")
  end
end
```

```text
2
```

A `val` may be read by many actors at once, because nothing can change it. If the getter handed back a `ref Array(Node)` whatever the caller held, `count` could push into a `val` tree while another actor iterated over it: a data race. `this->` makes the caller's access carry down through every field it reads. A `ref Node` gives a `ref` array, a `box Node` a `box` array, and a `val Node` a `val` array. Read-only stays read-only all the way down.

</details>

**Read more:** [Capabilities](../../skills/sparkle/reference/capabilities.md), [Classes](../../skills/sparkle/reference/classes.md)
