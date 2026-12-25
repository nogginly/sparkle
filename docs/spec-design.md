# `sparkle spec`: a test framework

A design to agree on. Nothing here is built; the trials below were run by hand on today's compiler.

## What a test looks like

```crystal
describe Stack do
  it "gives back what was pushed" do
    s = Stack.new
    s.push(3)
    s.pop.should eq(3)
  end

  it "refuses to take nothing" do
    expect_stop("expects n > 0") { Stack.new.take(0) }
  end

  it "doubles, by message" do |done|
    Doubler.new <~ double(4, Sink.new(done, 8))
  end
end
```

```text
$ sparkle spec
..F

  1) Stack doubles, by message
     spec/stack_spec.spk:22:7: expected 9, got 8

3 examples, 1 failure
```

The words are Crystal's: `describe`, `it`, `should`, `should_not`, `eq`, `be_nil`, `be_true`, `expect_raises`. The argument of `eq` is in parentheses, as any call's is in Sparkle.

## Where specs live

In `spec/`, apart from the code, as in Crystal:

```text
stack/
  src/
    main.spk
    stack.spk
  spec/
    spec_helper.spk    require "../src"
    stack_spec.spk
```

`sparkle spec` in the project's directory runs every `spec/**/*_spec.spk`, and `sparkle spec spec/stack_spec.spk` one file. `require "../src"` works from another directory today, also when `src` has an `actor Main` of its own.

## The central choice: one process per test

A broken contract, an overflow and `unreachable` stop a Sparkle program, and nothing can rescue them. In one process, the first such test would end the run and take the others with it. So the specs are compiled once, into one program that runs the test whose number it is given, and `sparkle spec` runs it once per test.

```mermaid
flowchart TD
    A["The spec files and<br/>what they require"] --> B["Compile once:<br/>one program, each test numbered"]
    B --> C["Run it once per test,<br/>several at a time"]
    C --> D{{"How did the process end?"}}
    D -- "exit 0" --> P["Pass"]
    D -- "exit 1, with a position" --> F["Fail: show the message<br/>and the test's output"]
    D -- "still running at the limit" --> T["Fail: timed out"]
    style B stroke:#1565c0,stroke-width:3px
    style C stroke:#1565c0,stroke-width:3px
```

What the trials showed, with a five-test program written by hand:

| Test | How it ended |
|---|---|
| An expectation that holds | exit 0 |
| `take(0)`, which breaks `expects n > 0` | exit 1, `main.spk:13:13: contract failed in Stack.take: expects n > 0` |
| A reply from an actor, as expected | exit 0, by itself, once no message was left |
| A reply from an actor, not as expected | exit 1, with the position |
| An actor that posts to itself for ever | stopped by the time limit |

A process takes about 75 ms, nearly all of it Pony waiting to be sure that no message is left, so processes run side by side cheaply: 200 took 3.6 s at four at a time.

Pony's own `pony_test` runs its tests in one process. It would not survive a broken contract, so it is not used.

## Rules

- **An expectation that fails stops its test,** as in Crystal. It prints its position and exits, as a contract does, so `should` works anywhere: in a test, in a helper method, or in the handler of an actor the spec file declares.
- **`should` is rewritten, not called.** `a.should eq(b)` becomes `a == b` and a message, so `b` takes the type of `a`, and narrowing applies. In the trials, `eq(4)` was right against an `Int64` and an `Int64?`.
- **A test ends when its messages run out.** There is nothing to wait for by hand. But a reply that never comes would then pass, so a test that expects one takes `|done|`, passes it on, and fails with "ended before `done`" unless some actor posts `done <~ ready`.
- **`expect_stop("text") { … }`** passes when the block stops the program with a message that contains the text, and fails when the block ends. It is Sparkle's own word: Crystal can rescue these failures and Sparkle cannot. It also covers a contract broken in another actor that the block sets off.
- **`expect_raises { … }`** passes when the block fails in the way `rescue` can catch. It takes no type, as `raise` carries no value.
- **`env` can be used in a test,** as in `Main`. What a test prints is shown only when it fails.
- **The `actor Main` of the code under test is not run.** The spec program has its own.
- **Exit status** is 1 when any test fails, so a script or an agent can rely on it.

## What must come first

`should eq([1, 2])` is what people will write first, and arrays cannot be compared today:

| Value | `==` | Shown in a failure |
|---|---|---|
| Numbers, `String`, `Bool`, enums, and optionals of them | yes | yes |
| `Array`, `Hash`, tuples | no | yes, when the type is known |
| A class of the program | when it defines `==` | when it defines `string` |

So `==` on `Array`, and then on tuples and `Hash`, is part of this work, and useful without it. A class that does not define `string` is shown by its type's name.

## Stages

1. `==` and `!=` on `Array`, tuples and `Hash`, by value, as in Crystal.
2. `describe`, `it`, `should eq`, the runner and its report.
3. `expect_stop`, `expect_raises`, `|done|` and the time limit.
4. `should_not`, `be_nil`, `be_true`, `be_close`, a filter by name (`-e`) and by line (`spec/stack_spec.spk:12`).
5. The skill's page, and an exercise that asks a model to test its own program.

Left out until needed: `before_each`, shared locals in a `describe`, tags, and mocks.

## Open questions

1. **How a spec file names its helper and the code.** Today `require` takes a directory, never a file, so `require "./spec_helper"` is an error. Whether `require` should name files, as Crystal's does, is to be decided first: it changes how every program of several files is written.
2. **Should `sparkle prove` read specs?** Proposed: no. A test shows one case and a proof all of them, so a clause proved by leaning on a test would mislead.
