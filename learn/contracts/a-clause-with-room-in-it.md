# A clause with room in it

**Group:** [Contracts](../README.md#contracts)

`larger` replaces the top two numbers with the larger of them.

```crystal
class Calc
  maintains @stack.size <= 10, @stack.all? { |n| n <= 1_000 }

  @stack : Array(UInt64) = [] of UInt64

  def ref push(n : UInt64)
    expects @stack.size < 10, n <= 1_000
    guarantees @stack.size == old(@stack.size) + 1
    @stack << n
  end

  def ref larger
    expects @stack.size >= 2
    guarantees @stack.size <= old(@stack.size)

    b = @stack.pop! rescue unreachable
    a = @stack[@stack.size - 1]! rescue unreachable
    @stack << (a > b ? a : b)
  end

  def show : String
    "#{@stack}"
  end
end

actor Main
  def self.new(env : Env)
    calc = Calc.new
    calc.push(3)
    calc.push(5)
    calc.larger
    env.out <~ print(calc.show)
  end
end
```

```text
[3, 5]
```

**Question.** It should have left `[5]`. The guarantee says that the stack does not grow, it is proved, and the program is wrong. How can all three be so, and how would you tighten the clause?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Which stack sizes does the clause allow after `larger`, starting from 2?

</details>

<details>
<summary>Answer</summary>

It allows 0, 1 and 2. The right answer is 1, and the body leaves 2: it reads the second number where it should pop it. A promise that allows the right answer and a wrong one cannot tell them apart.

```prove
main.spk:14:16: guarantees @stack.size <= old(@stack.size): proved
```

Two numbers go and one comes, whatever they are, so the size can be said exactly:

```console
$ perl -pi -e 's/size <= old\(\@stack.size\)$/size == old(\@stack.size) - 1/' main.spk
$ sparkle prove .
main.spk:14:16: guarantees @stack.size == old(@stack.size) - 1: counterexample, when @stack.size = 2
```

An inequality is a sign to look again. Sometimes the room is honest: a method that removes duplicates cannot say how many it will find. When you know the number, write the number.

The tighter clause still has room of another kind. It says how many are left, not that the last is the larger of the two.

</details>

**Read more:** [Contracts: clauses](../../skills/sparkle/reference/contracts.md#clauses), [What a `drop` promises](what-a-drop-promises.md)
