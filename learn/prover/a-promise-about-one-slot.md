# A promise about one slot

**Group:** [The prover](../README.md#the-prover)

```crystal
class Ring
  maintains @slots.size == 3, @count <= 3, @head < 3
  maintains @tail == (@head + @count) % 3

  @slots : Array(Int32) = [0, 0, 0]
  @head : USize = 0
  @tail : USize = 0
  @count : USize = 0

  def ref push(item : Int32)
    expects @count < 3
    guarantees @slots[old(@tail)]? == item, @count == old(@count) + 1

    @slots[(@tail + 1) % 3]! = item rescue unreachable
    @slots[@tail]! = item rescue unreachable
    @tail = (@tail + 1) % 3
    @count += 1
  end

  def ref shift : Int32
    expects @count > 0
    guarantees result == old(@slots[@head]?), @count == old(@count) - 1

    item = @slots[@head]! rescue unreachable
    @head = (@head + 1) % 3
    @count -= 1
    item
  end
end

actor Main
  def self.new(env : Env)
    ring = Ring.new
    ring.push(1)
    ring.push(2)
    ring.push(3)
    env.out <~ print("#{ring.shift} #{ring.shift} #{ring.shift}")
  end
end
```

```text
3 2 3
```

```prove
main.spk:12:16: guarantees @slots[old(@tail)]? == item: proved
main.spk:22:16: guarantees result == old(@slots[@head]?): proved
```

**Question.** 1, 2 and 3 went in; 3, 2 and 3 came out. Yet every clause is proved, and every clause is true. Which `push` lost the 1, and what does no clause say?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Draw the three slots after each `push`. For each one, mark the slot that the `guarantees` speaks of, and look at the ones it does not.

</details>

<details>
<summary>Answer</summary>

The third. Its `@tail` is 2, so `(@tail + 1) % 3` is 0, where the 1 was waiting:

| After | Slot 0 | Slot 1 | Slot 2 | The clause speaks of |
|---|---|---|---|---|
| `push(1)` | 1 | 1 | 0 | slot 0 |
| `push(2)` | 1 | 2 | 2 | slot 1 |
| `push(3)` | **3** | 2 | 3 | slot 2 |

`push` promised that the item is in its slot, and it is. It never promised to leave the other slots alone, so the prover has nothing to complain of. It is a removal firm that delivers your sofa to the right address, and drives over the neighbour's fence.

What is missing is a *frame*: a clause that says what did not change. `modifies` is one. It lists what `push` may change, and promises that the rest is as it was. Add `modifies @slots[old(@tail)], @tail, @count` after the `guarantees`, and both the prover and the running program find the fence:

| | Says |
|---|---|
| `sparkle prove` | `modifies @slots[old(@tail)], @tail, @count: counterexample, @slots may change elsewhere` |
| `sparkle run` | `contract failed in Ring.push: modifies @slots[old(@tail)], @tail, @count: @slots[1] changed` |

It stops at the *first* `push`, which spoils an empty slot. No one would have noticed that until the ring was full.

A proof answers the question the clauses ask. Whether they ask enough is for you to judge, and a spec that fills the ring and reads it back is how you find out.

</details>

**Read more:** [The prover](../../skills/sparkle/reference/prover.md), [What a method leaves alone](../../docs/modifies-design.md)
