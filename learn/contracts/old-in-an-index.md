# `old` in an index

**Group:** [Contracts](../README.md#contracts)

A method may change only the slots that its `modifies` lists.

```crystal
class Stack
  @items : Array(Int64) = [1, 2]

  def ref push(n : Int64)
    guarantees @items.size == old(@items.size) + 1
    modifies @items[old(@items.size)]
    @items << n
  end

  def ref pop! : Int64
    modifies @items[@items.size]
    @items.pop!
  end
end

class Ring
  maintains @slots.size == 3, @tail < 3

  @slots : Array(Int64) = [0, 0, 0]
  @tail : USize = 0

  def ref push(n : Int64)
    modifies @slots[@tail], @tail
    @slots[@tail]! = n rescue unreachable
    @tail = (@tail + 1) % 3
  end
end

actor Main
  def self.new(env : Env)
    stack = Stack.new
    stack.push(3)
    top = stack.pop! rescue 0
    env.out <~ print("#{top}")
    Ring.new.push(4)
  end
end
```

**Question.** `push` on the stack writes `old` in its index, and `pop!` does not. Both are right. Why does only one need it? And the ring's `push` has no `old`: what has it promised by mistake?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Every index in `modifies` is read when the method returns. For each method, what is `@items.size`, or `@tail`, by then?

</details>

<details>
<summary>Answer</summary>

Take a stack of two:

| Method | Size before | Size after | The slot it touched | Written after the body as |
|---|---|---|---|---|
| `push` | 2 | 3 | 2 | `old(@items.size)` |
| `pop!` | 3 | 2 | 2 | `@items.size` |

`push` moves the size **past** the slot it filled, so the slot is found with the size as it was. `pop!` moves the size **onto** the slot it emptied.

The ring's `push` writes slot `@tail`, then moves `@tail` on. By the time its index is read, `@slots[@tail]` is the **next** slot. So it promises that it changed only a slot it never touched, and is caught writing the one it did:

```console
$ sparkle prove .
main.spk:6:14: modifies @items[old(@items.size)]: proved
main.spk:11:14: modifies @items[@items.size]: proved
main.spk:23:14: modifies @slots[@tail], @tail: counterexample, @slots may change elsewhere (the index reads `@tail` at the end: `old(…)` reads it at the start), when @slots.size = 3, @tail = 0, n = 0, slot = 0
```

`modifies @slots[old(@tail)], @tail` is what it meant. The rule is the same as in `guarantees`: a bare name is its value at the end.

</details>

**Read more:** [Contracts: what a method leaves alone](../../skills/sparkle/reference/contracts.md#what-a-method-leaves-alone)
