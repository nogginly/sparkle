# Errors

There are no exceptions with values. An error has no message and no type: a partial method either returns or fails, and `rescue` handles the failure. The compiler makes you handle every one.

```crystal
primitive Parse
  def digit!(c : String) : UInt32
    if c == "7"
      7
    else
      raise
    end
  end
end

actor Main
  def self.new(env : Env)
    begin
      env.out <~ print("got #{Parse.digit!("7")}")
      env.out <~ print("got #{Parse.digit!("x")}")
      env.out <~ print("not reached")
    rescue
      env.out <~ print("rescued")
    end
  end
end
```

```text
got 7
rescued
```

## Partial methods

A method that can fail ends in `!`, and so does every call to it: `digit!(c)`, `stack.pop!`.

| You write | Meaning |
|---|---|
| `def digit!(c : String) : UInt32` | may fail; callers must handle it |
| `raise` | fail here |
| `x.digit!(c)` | a call that may fail |
| `a[i]!` | an index that may fail, such as `Array` past its end |
| `a[i]! = v` | a write that may fail |
| `x.as!(T)` | a cast that fails when `x` is not a `T` |

`raise` takes no value. A method that calls a partial one is itself partial, unless it handles the failure with `rescue`.

```crystal
primitive Names
  def at_or(names : Array(String), i : USize) : String
    begin
      names[i]!
    rescue
      "none"
    end
  end
end

actor Main
  def self.new(env : Env)
    names = ["ada", "grace"]
    env.out <~ print(Names.at_or(names, 1))
    env.out <~ print(Names.at_or(names, 7))
  end
end
```

```text
grace
none
```

`begin … rescue … end` is an expression: its value is the body's, or the `rescue` branch's if the body failed. On one line, `names[i]! rescue "none"` is the same, and `x = names[i]! rescue "none"` assigns either value.

An assignment to an index or through a setter is a call, so `rescue` covers all of it, as in Crystal, and says what to do when nothing was stored:

```crystal
actor Main
  def self.new(env : Env)
    xs = [1, 2]
    xs[0]! = 5 rescue unreachable
    xs[9]! = 5 rescue env.out <~ print("no 9")
    counts = {} of String => Int32
    counts["x"] = ("x".i32! rescue 0)
    env.out <~ print("#{xs} #{counts["x"]?}")
  end
end
```

```text
no 9
[5, 2] 0
```

The parentheses rescue the value alone.

## `unreachable`

`unreachable` says that control never gets here. Use it for a failure your own reasoning rules out:

```crystal
class Stack
  @items : Array(Int32) = [] of Int32

  def ref push(x : Int32)
    @items.push(x)
  end

  def ref pop : Int32
    expects @items.size > 0
    @items.pop! rescue unreachable
  end
end

actor Main
  def self.new(env : Env)
    stack = Stack.new
    stack.push(5)
    env.out <~ print("#{stack.pop}")
  end
end
```

```text
5
```

`pop` needs no `!`, so its callers need no `rescue`.

- If it is reached, the program stops with `main.spk:10:24: unreachable code was reached`. No `rescue` catches that.
- It fits any type, and goes wherever an expression does: `else unreachable` in a `case`, `x || unreachable`, `unreachable if n > 9`.
- `sparkle prove` checks that it cannot be reached.
- Not for failures the world can cause, such as a missing file: handle those.
- Not in a block passed as a value whose result is used: call a method that has it.

| The failure is | Use |
|---|---|
| possible in a correct program | `!`, `rescue` or `T?` |
| the caller's mistake | `expects` |
| impossible, or this code is wrong | `unreachable` |

## `ensure`

```crystal
begin
  env.out <~ print("body")
ensure
  env.out <~ print("ensure")
end
```

```text
body
ensure
```

`ensure` runs after the body whether or not it failed, and after `rescue`. With no `rescue`, a failure goes on to the caller once `ensure` has run, so the method's name ends in `!`. All three parts may be present, in the order `begin`, `rescue`, `ensure`.

A method needs no `begin` when they cover its whole body:

```crystal
primitive Read
  def number(s : String) : Int32
    s.i32!
  rescue
    0
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Read.number("7")} #{Read.number("x")}")
  end
end
```

```text
7 0
```

## Where the compiler insists

An actor's constructor and a message handler cannot be partial. A failing call in one needs a `begin … rescue`. A plain method that calls a partial one without handling it fails with:

```text
this method can fail, so its name must end in `!`; or handle the failure with `rescue`, or, where a contract rules it out, with `rescue unreachable`
    an error can be raised here
```

An actor's constructor cannot add `!`, so its error asks for the `rescue`.

A message handler (`on`) cannot add `!`, so its error says how to handle the failure:

```text
a message handler must handle any possible error: wrap the call in `begin … rescue`, or use a form that gives nil, such as `x[i]?`
```

## Choosing

```mermaid
flowchart TD
    A{{"Can the caller do something useful with the reason?"}} -- no --> B{{"Is failure rare or a bug?"}}
    B -- yes --> C["def name! and raise"]
    B -- no --> D["Return T? and nil"]
    A -- yes --> E["Return a union with a type that says why"]
```

A program's input is never a bug: check it and report it. Do not write an `expects` that only some input meets, even if it lets `sparkle prove` drop a check, since it stops the program on the rest.

Use `T?` where a missing value is ordinary, and `!` where it is a failure. See [types](types.md).
