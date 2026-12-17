# Posting a message, or holding a lambda

**Group:** [Actors and messages](../README.md#actors-and-messages)

```crystal
interface Job
  abstract def apply : None
end

actor Counter
  @out : OutStream
  @total : USize = 0

  def self.new(out : OutStream)
    @out = out
  end

  on add(n : USize)
    @total += n
  end

  on report
    @out <~ print("total = #{@total}")
  end
end

primitive Hold
  def job(f : val Job) : val Job
    f
  end
end

actor Main
  def self.new(env : Env)
    counter = Counter.new(env.out)
    counter <~ add(3)
    later = Hold.job do
      counter <~ add(4)
    end
    later()
    later()
    counter <~ report
  end
end
```

```text
total = 11
```

**Question.** `counter <~ add(3)` and `later` both leave an `add` unrun when the line ends. What does each leave in your hands? Why is the total 11?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Count how many times `add(4)` is posted, and who decides when. Once the line has run, can anything you do change whether `add(3)` happens?

</details>

<details>
<summary>Answer</summary>

`counter <~ add(3)` leaves you nothing. The message is already in the counter's queue. It will run once, after the messages `Main` posted to the counter before it. You cannot cancel it, run it again or wait for it. To learn that it ran, the counter must post a reply.

`later` leaves you a value: work that has not started. It runs when you call it, as many times as you call it. Here that is twice, so `add(4)` is posted twice and the total is 3 + 4 + 4. If you never call it, nothing is posted.

The order is fixed because all four messages come from one sender, `Main`. Messages from one actor to another arrive in the order they were sent, so `report` comes after the three `add`s.

In Pony, `counter~add(3)` is the lambda, not the post. It is partial application: a function holding `counter` and `3`, which you call later. Pony's post is `counter.add(3)`.

</details>

**Read more:** [Actors](../../skills/sparkle/reference/actors.md), [Lambdas](../../skills/sparkle/reference/blocks.md#lambdas), [Sparkle from Pony](../../skills/sparkle/reference/from-pony.md)
