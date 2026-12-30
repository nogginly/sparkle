# Capabilities

Every reference has a capability. It says what you may do through it, and what others may do to the same object. The compiler checks it, so data races cannot happen.

```crystal
class Counter
  @n : UInt32 = 0

  def ref incr
    @n += 1
  end

  def count : UInt32
    @n
  end
end

actor Main
  def self.new(env : Env)
    c = Counter.new
    c.incr
    c.incr
    env.out <~ print("#{c.count}")
  end
end
```

```text
2
```

A method that changes a field is `def ref`. Without it `incr` fails with `cannot write to a field in a box function. If you are trying to change state in a function use fun ref`.

## The six

| Capability | Read | Write | Others may | Send to an actor |
|---|---|---|---|---|
| `iso` | yes | yes | nothing: it is the only reference | yes |
| `trn` | yes | yes | read it (`box`) | no |
| `ref` | yes | yes | read and write it | no |
| `val` | yes | no | read it, from any actor | yes |
| `box` | yes | no | read or write it, as `ref` or `val` | no |
| `tag` | no | no | anything | yes |

A `tag` reference only identifies the object. It is how you hold an actor: you can send it messages, not look inside.

Write the capability before the type: `val String`, `iso Array(String)`, `box Counter`. `def ref incr` puts one on `self`.

```mermaid
flowchart TD
    A{{"Pass it to another actor?"}} -- no --> B["ref"]
    A -- yes --> C{{"Does the receiver change it?"}}
    C -- yes --> D["iso: give it away with consume"]
    C -- no --> E{{"Does the receiver read it?"}}
    E -- yes --> F["val: share freely"]
    E -- no --> G["tag: send messages only"]
```

## Defaults

Leave the capability off and Sparkle uses the default:

| Where | Default |
|---|---|
| `class`, `struct` | `ref` |
| `actor` | `tag` |
| `primitive` | `val` |
| `def` | `box` |
| `def self.new` | `ref` |
| `on` | `tag` |

A type declaration may set its own default, `class val Point`, so that every `Point` is a `val Point`. A constructor of such a class says so too, `def val self.new`.

```crystal
class val Point
  @x : UInt32

  def val self.new(x : UInt32)
    @x = x
  end

  def x : UInt32
    @x
  end
end

actor Printer
  on show(p : Point, out : OutStream)
    out <~ print("x = #{p.x}")
  end
end

actor Main
  def self.new(env : Env)
    p = Point.new(4)
    Printer.new <~ show(p, env.out)
    Printer.new <~ show(p, env.out)
  end
end
```

A `val` object can be sent to any number of actors. Sending a `ref` one is an error:

```text
argument not assignable to parameter
    argument type is ref Point
    parameter type requires val^ Point
```

## `iso`: one owner

An `iso` value has a single reference. `consume x` moves it: `x` cannot be used afterwards, and the result may be passed on or stored in a new variable. `consume` takes a variable or field; a call's result needs none, as in `key : val String = s.lower`.

Many of Pony's methods return a fresh `iso` value: `split`, `lower`, `clone`, `+` on strings. A local without a type, set from a call or `+`, holds it with its type's own capability, as Crystal would: `ref` for an `Array`, `val` for a `String`. So `words = s.split(" ")` can be read and changed, and `low = s.lower` can be printed or used as a key. To keep the value `iso`, to send it later, say so: `copy : iso Array(Int64) = xs.clone`. A value from `recover` or `consume` keeps its capability.

```crystal
actor Worker
  on process(names : iso Array(String), out : OutStream)
    sealed : val Array(String) = consume names
    out <~ print("got #{sealed.size} names")
  end
end

actor Main
  def self.new(env : Env)
    names = recover iso do Array(String).new end
    names << "ada"
    names << "grace"
    Worker.new <~ process(consume names, env.out)
  end
end
```

```text
got 2 names
```

- Consuming an `iso` into a `val` freezes it. Nobody can write to it again, so it can be shared.
- A parameter of a message handler must be `iso`, `val` or `tag`.

## `recover`

`recover iso do … end` builds an object in isolation and gives it the capability. Inside, a `ref` or `box` variable from outside is seen as `tag`: the block cannot read or change it.

```crystal
shared = recover val do
  list = Array(String).new
  list << "x"
  list
end
env.out <~ print("#{shared.size}")
```

```text
1
```

Two errors from `recover` name the fix. Reading a `ref` field of the enclosing object inside the block is refused. To build a value to send from it, make an empty `iso` value outside, fill it, and send it with `consume`:

```text
inside `recover`, this object's `ref` field cannot be read. To build a value to send from it, start with an empty `iso` value outside the block, as in `list = recover iso do [] of Int64 end`, fill it, then send `consume list`
```

A block whose last expression is a local declared `iso`, such as `copy : iso Array(USize) = b.clone` and then `copy`, would make a second reference to it. The error has a note:

```text
the block's value is a local holding an `iso` value: end the block with `consume` and its name, as in `consume copy`
```

```crystal
b = recover val do [1, 2] of USize end
c = recover val do
  copy : iso Array(USize) = b.clone
  copy << 3
  consume copy
end
env.out <~ print("#{c}")
```

```text
[1, 2, 3]
```

## Generic constraints

`class Stack(A : val)` accepts only `val` types for `A`. A capability alone constrains to any type with it: `A : val`, or `A : send` for anything sendable. `A : val Stringable` adds a type bound.

| Set | Contains |
|---|---|
| `send` | `iso`, `val`, `tag` |
| `share` | `val`, `tag` |
| `read` | `ref`, `val`, `box` |
| `alias` | `ref`, `val`, `box`, `tag` |
| `any` | all six |

## Reading the errors

Two errors name the fix. A method that changes its object, directly or through a `ref` method it calls, needs `def ref`; the error is at its `def` line:

```text
this method changes the object, so it must be declared `def ref add_one`
```

Writing a field in a `box` method says:

```text
this writes a field, so the method must be declared `def ref`
```

An accessor returns a field as `box`, since a `def` without `ref` sees its fields read-only. If the field holds a `ref` object, as in `def following : Node?` returning `@following`, a note follows the "function return type" line:

```text
a `def` without `ref` sees its fields as `box`, read-only: to return one, give the caller the same access as it has to the object, `def following : this->Node?`
```

A copy, as in `@items.clone`, is a new array, but its elements are still seen as `box`: write `def items : Array(this->Item)`.

`getter following : Node?` declares the field and writes this accessor for you; see [classes](classes.md).

| Message says | Usually means |
|---|---|
| `ref Foo is not a subtype of val^ Foo` | A `ref` object is going where a `val` is needed. Build it in `recover val`, or give the class `val`. |
| `this writes a field, so the method must be declared ...` | Add `ref` to the `def`. |
| ``this call changes its receiver, which is `box` here`` | The object is held read-only, through a `box` parameter or a getter on one. Take it as `ref`. |
| ``this call changes its receiver, which is `val` here`` | A `val` never changes. Change a copy, `copy = xs.clone`. |
| `iso is not a subcap of val^` | Consume it: `consume x`. |
| `can't recover to this capability`, `expression type is tag …` | The `recover` block returns something from outside it. Build the value inside. |
| `can't recover to this capability`, `expression type is iso …` | The block ends with an `iso` local. End it with `consume` and its name. |
