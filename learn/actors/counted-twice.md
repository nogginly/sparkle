# A count that reaches zero twice

**Group:** [Actors and messages](../README.md#actors-and-messages)

```crystal
actor Master
  @out : OutStream
  @pending : USize = 1

  def self.new(out : OutStream)
    @out = out
  end

  on expanded(children : USize)
    @pending += children
  end

  on done
    @pending -= 1
    @out <~ print("finished") if @pending == 0
  end
end

actor Worker
  @master : Master

  def self.new(master : Master)
    @master = master
  end

  on work(depth : USize)
    if depth > 0
      Worker.new(@master) <~ work(depth - 1)
      Worker.new(@master) <~ work(depth - 1)
      @master <~ expanded(2)
    end
    @master <~ done
  end
end

actor Main
  def self.new(env : Env)
    Worker.new(Master.new(env.out)) <~ work(3)
  end
end
```

**Question.** The master counts the workers still running: one at the start, plus two each time a worker expands. It should print `finished` once. Run on one thread, with `-- --ponymaxthreads=1`, it does. On four threads it sometimes prints `finished` twice. How can that happen? Why does the number of threads matter? Which one line, moved, fixes it?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

[Two senders, one order](causal-order.md) has the rule. A child's `done` comes after the parent's `work` message in a chain. Is it after the parent's `expanded`?

</details>

<details>
<summary>Answer</summary>

A child's `done` is causally after the `work` message that started it, but not after its parent's `expanded`, which the parent posts later. So the master can count a child's `done` before it has counted the `expanded` that announced that child. The count then falls a step too far and reaches zero while work remains, and the master prints `finished`. The late `expanded` raises the count again, and it reaches zero a second time.

On one thread, the parent's handler runs to its end, every post included, before any other actor runs. `expanded` is in the master's queue before any child starts. With more threads, another thread can pick up a child and finish it while the parent is still posting. More threads, more chances.

On a four-core Linux machine, 1,000 runs each printed `finished` twice 0 times on one thread, once on two threads and 7 times on four. A test that passes on one machine has only tried that machine's schedules. This is how the N-Queens benchmark passed locally and failed in CI.

The fix is to post `expanded` before starting the children. Every child's `done` is then causally after it:

```crystal
actor Master
  @out : OutStream
  @pending : USize = 1

  def self.new(out : OutStream)
    @out = out
  end

  on expanded(children : USize)
    @pending += children
  end

  on done
    @pending -= 1
    @out <~ print("finished") if @pending == 0
  end
end

actor Worker
  @master : Master

  def self.new(master : Master)
    @master = master
  end

  on work(depth : USize)
    if depth > 0
      @master <~ expanded(2)
      Worker.new(@master) <~ work(depth - 1)
      Worker.new(@master) <~ work(depth - 1)
    end
    @master <~ done
  end
end

actor Main
  def self.new(env : Env)
    Worker.new(Master.new(env.out)) <~ work(3)
  end
end
```

```text
finished
```

</details>

**Read more:** [Actors](../../skills/sparkle/reference/actors.md), [Threads](../../skills/sparkle/reference/actors.md#threads), the N-Queens benchmark in `bench/savina/nqueens/main.spk`
