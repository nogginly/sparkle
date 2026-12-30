# No rule says that it finishes

**Group:** [Contracts](../README.md#contracts)

A producer sends five jobs, at most two at a time. To keep this short, it does the jobs itself.

```crystal
actor Producer
  maintains @next == @acknowledged + @in_flight + 1
  maintains @next <= 6, @in_flight <= 2

  @env : Env
  @next : USize = 1
  @acknowledged : USize = 0
  @in_flight : USize = 0

  def self.new(env : Env)
    @env = env
    _send
    _send
  end

  on done
    expects @in_flight > 0
    @in_flight -= 1
    @acknowledged += 1
    if @next < 5
      _send
    elsif @in_flight == 0
      @env.out <~ print("all #{@acknowledged} done")
    end
  end

  def ref _send
    expects @next <= 5, @in_flight < 2
    guarantees @next == old(@next) + 1, @in_flight == old(@in_flight) + 1
    guarantees @acknowledged == old(@acknowledged)
    @next += 1
    @in_flight += 1
    self <~ done
  end
end

actor Main
  def self.new(env : Env)
    Producer.new(env)
  end
end
```

```text
all 4 done
```

**Question.** The rule ties the counters together, and every line is proved. One job of the five was never sent. Which clause did that break? What would catch it?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Put the numbers at the end into the rule: `@next` is 5, `@acknowledged` is 4 and `@in_flight` is 0.

</details>

<details>
<summary>Answer</summary>

It broke none. `5 == 4 + 0 + 1` is true, and so was the rule at every step:

```prove
main.spk:2:13: maintains @next == @acknowledged + @in_flight + 1 after Producer.done: proved
```

`maintains` says that no **wrong state** is ever reached. Stopping early is not a wrong state. A producer that never sent anything keeps the rule too: `1 == 0 + 0 + 1`.

What can be stated is what must be true **where the program says it has finished**. Give that place a method of its own, and an `expects`:

```crystal
actor Producer
  maintains @next == @acknowledged + @in_flight + 1
  maintains @next <= 6, @in_flight <= 2

  @env : Env
  @next : USize = 1
  @acknowledged : USize = 0
  @in_flight : USize = 0

  def self.new(env : Env)
    @env = env
    _send
    _send
  end

  on done
    expects @in_flight > 0
    @in_flight -= 1
    @acknowledged += 1
    if @next <= 5
      _send
    elsif @in_flight == 0
      _finish
    end
  end

  def _finish
    expects @acknowledged == 5
    @env.out <~ print("all #{@acknowledged} done")
  end

  def ref _send
    expects @next <= 5, @in_flight < 2
    guarantees @next == old(@next) + 1, @in_flight == old(@in_flight) + 1
    guarantees @acknowledged == old(@acknowledged)
    @next += 1
    @in_flight += 1
    self <~ done
  end
end

actor Main
  def self.new(env : Env)
    Producer.new(env)
  end
end
```

```prove
main.spk:23:7: expects @acknowledged == 5 of Producer._finish: proved
```

Here `@next <= 5` has replaced the faulty `@next < 5`. With the fault back in, the prover sees it:

```console
$ perl -pi -e 's/if \@next <= 5/if \@next < 5/' main.spk
$ sparkle prove .
main.spk:23:7: expects @acknowledged == 5 of Producer._finish: counterexample, when @acknowledged = 3
```

That leaves one gap no clause closes. If `_finish` is never called, nothing is claimed and nothing fails. “It never does wrong” and “it gets there in the end” are different promises, and Sparkle's clauses make only the first. For the second, write a spec that waits for the last message.

</details>

**Read more:** [Contracts: clauses](../../skills/sparkle/reference/contracts.md#clauses), [Specs](../../skills/sparkle/reference/specs.md)
