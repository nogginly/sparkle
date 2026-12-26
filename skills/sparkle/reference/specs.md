# Specs

`sparkle spec` runs a project's tests. They are written as in Crystal, with `describe`, `it` and `should`, in files named `*_spec.spk`.

```crystal
class Stack
  @items : Array(Int64) = [] of Int64

  def ref push(n : Int64)
    @items.push(n)
  end

  def ref pop : Int64?
    @items.pop?
  end

  def ref take(n : USize) : Array(Int64)
    expects n > 0
    [@items.pop? || 0]
  end

  def first! : Int64
    @items[0]!
  end
end

describe Stack do
  it "gives back what was pushed" do
    s = Stack.new
    s.push(3)
    s.pop.should eq(3)
    s.pop.should be_nil
  end

  describe "take" do
    it "refuses to take nothing" do
      expect_stop("expects n > 0") { Stack.new.take(0) }
    end
  end

  it "has no first element when empty" do
    expect_raises { Stack.new.first! }
  end

  it "adds up" do
    s = Stack.new
    s.push(4)
    s.take(1).should eq([5])
  end
end
```

```text
...F
  1) Stack adds up
     main_spec.spk:43:5: expected [5], got [4]
4 examples, 1 failure
```

## Where specs live

In `spec/`, apart from the code:

```text
stack/
  src/
    main.spk
    stack.spk
  spec/
    spec_helper.spk    require "../src/stack"
    stack_spec.spk     require "./spec_helper"
```

| Command | Runs |
|---|---|
| `sparkle spec` | every `*_spec.spk` under `spec/` |
| `sparkle spec spec/stack_spec.spk` | one file; a directory works too |
| `sparkle spec spec/stack_spec.spk:33` | the example on that line |
| `sparkle spec -e "take"` | the examples whose full name contains `take` |
| `sparkle spec --timeout 30` | as above, giving each example 30 seconds, not 10 |

The exit code is 1 when an example fails or a file does not compile. An `actor Main` in the code under test is left out, so `require "../src/main"` works.

## Matchers

The argument goes in parentheses: `x.should eq(3)`. `should_not` is the opposite of `should`.

| Matcher | Holds when |
|---|---|
| `eq(value)` | `x == value`, [by value](collections.md#equality) for arrays, hashes and tuples |
| `be_nil` | `x` is `nil`; `x` must be an optional |
| `be_true`, `be_false` | `x` is that `Bool` |
| `be_close(value, distance)` | `x` is within `distance` of `value`, for floats |

For anything else, test a `Bool`: `xs.includes?(3).should be_true`.

`should` stops its example when it fails. It also works in a class or an actor of the spec file.

## Failures

- **A broken contract, an overflow or `unreachable`** stops the program, and `rescue` cannot catch it. Test for it with `expect_stop("text") { … }`: the block must stop the program with a message that contains the text. It is the last statement of its `it`, as nothing runs after it.
- **`raise` and a failed `!` call** are tested with `expect_raises { … }`. It takes no type, as `raise` carries no value.
- **A `!` call in an `it`** needs no `rescue`: if it fails, so does the example.

Each example runs in a program of its own, so one that stops does not end the others, and nothing is shared between them.

## Actors

An example ends when no message is left, so there is no need to wait. An actor of the spec file can receive the reply and check it. A reply that never comes would pass unnoticed: to insist on it, take `|done|`, of type `Done`, and post `ready` to it.

```crystal
actor Doubler
  on double(n : Int64, to : Check)
    to <~ got(n * 2)
  end
end

actor Check
  @done : Done
  @wanted : Int64

  def self.new(done : Done, wanted : Int64)
    @done = done
    @wanted = wanted
  end

  on got(n : Int64)
    n.should eq(@wanted)
    @done <~ ready
  end
end

describe Doubler do
  it "doubles, by message" do |done|
    Doubler.new <~ double(4, Check.new(done, 8))
  end
end
```

```text
1 example, 0 failures
```

Without the `ready`, this fails with "it ended before `done <~ ready` was posted".

## Good to know

- `env` can be used in an `it`. What an example prints is shown only when it fails. Its last lines may be missing: printing posts a message, and a failure stops the program at once.
- `pending "sorts"` marks an example to write later.
- A `describe` holds only `it` and `describe`. There is no `before_each`: write a class method that builds what the examples share, and call it from each.
- `sparkle check`, `run` and `prove` do not read specs.
