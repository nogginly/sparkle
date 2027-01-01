# From Crystal

Sparkle reads like Crystal, but it has no type inference across methods and no macros. This page lists what to unlearn.

| Crystal | Sparkle |
|---|---|
| `x = 0` is `Int32`, and mixes with other integers | `x = 0` is `Int32`, and mixes with nothing. Convert with `.to_u64`, `.to_usize`; or write `x : USize = 0`, or `0_usize` |
| `s.to_i64` reads decimal digits, and raises for `"0x10"` and `"1_000"` | `s.i64!` reads both, as 16 and 1000; see [library](library.md) |
| `+ - *` on integers raise `OverflowError`; `&+ &- &*` wrap | The same operators and the same rule, but the program stops with `main.spk:L:C: arithmetic overflow` and status 1: `rescue OverflowError` is not possible. To report it and go on, `sum, over = a.addc(b)`; also `subc`, `mulc`, `divc`. Division by zero stops likewise |
| `x.to_u8` raises when out of range; `x.to_u8!` wraps | `x.to_u8` stops the program likewise; the wrapping form is Pony's `x.u8`, since a trailing `!` means a call can fail |
| `def foo(x)` infers its types | Every parameter has a type: `def foo(x : String)` |
| `def initialize(x)` and `Foo.new(x)` | `def self.new(x : T)` and `Foo.new(x)` |
| `getter name : T`, `setter`, `property`, and the `?` forms | Supported inside a type's body; the type is required unless the field is declared above. `getter!` and `property!` are not: write the method. `record` and other macros are not supported |
| `def x = expr`, Ruby's endless method | Not accepted: the body goes on its own lines, then `end` |
| `yield` and `&block` | `yield` works in your own methods, which are inlined at each call; `&block` does not exist. On Pony's types, `each`, `each_with_index` and `times` are loops, and other blocks are lambdas |
| `puts x`, `foo 1, 2` | Parentheses are required when there are arguments. Print with `env.out <~ print(s)`: `print` is a message to the output actor |
| `:sym` | Not supported: no symbols. Use strings or an `enum` |
| `xs.sort!`, `xs.reverse!`, and `sort_by!`, `select!`, `reject!`, `map!` | `xs.sort_in_place`, `xs.reverse_in_place`, and so on: a `!` says that a call can fail |
| `Hash` keeps insertion order | Hash is unordered: iteration follows Pony's `Map`, so sort first when output depends on order |
| `h[k]` raises `KeyError` for a missing key | `h[k]!` fails, `h[k]?` gives `nil`, and a bare `h[k]` is an error; see [collections](collections.md) |
| Reopening a class | Not supported |
| `Foo(T)` generic methods | Only types are generic, not methods |
| `[1, 2]` is `Array(Int32)` | The same, unless the context asks for another type: `xs : Array(UInt8) = [1, 2]` |
| `raise "message"` | `raise` takes no value |
| `raise "BUG: unreachable"`, `x.not_nil!` | `unreachable`: stops the program and cannot be rescued, as in `xs.pop! rescue unreachable`; see [errors](errors.md) |
| `-1 % 2` is 1: `%` takes the divisor's sign | `-1 % 2` is -1: `%` takes the dividend's sign |
| `begin … rescue ex : Foo` | `begin … rescue … end`; no exception types or values. `rescue` and `ensure` may close a `def` or a `begin`, not a `do` block |
| `case … when Foo` | Also `when n : Foo` to bind the value |
| Every object may be shared | Every reference has a capability, see below |
| Fibers and channels | Actors: `on` declares a message handler, `<~` posts the message |

## Numbers

```crystal
ticks : USize = 0
limit = 3
limit_size = limit.to_usize
env.out <~ print("#{ticks < limit_size}")
```

```text
true
```

`ticks = 0` followed by `ticks < size` with a `USize` `size` fails: `val USize is not a subtype of val^ Int32`. `Array#size` and indexes are `USize`, so declare counters as `USize`.

## `x.name`

```crystal
class Person
  @name : String

  def self.new(name : String)
    @name = name
  end

  def name : String
    @name
  end
end

actor Main
  def self.new(env : Env)
    p = Person.new("ada")
    env.out <~ print("#{p.name} #{env.args.size}")
  end
end
```

```text
ada 1
```

`p.name` is a method; `env.args` is a field of `Env`. Sparkle uses whichever the type has, so you can write both the same way. `p.@name` always reads a field.

## `!` and `?`

`def first!` is a method that can fail, and the compiler forces the caller to handle it, see [errors](errors.md). In Crystal, `!` is only a naming habit. `def empty?` is an ordinary predicate, as in Crystal.

## `nil`

| Crystal | Sparkle |
|---|---|
| `if x` on any value | A condition is a `Bool` or an optional (`T?`); any other type is an error, and so is a `Bool?`: write `x == true` |
| `"#{nil}"` prints nothing | `nil` prints `nil` |
| `x.as(Int64)` | `x.as!(Int64)`, which can fail; or `case x`, then `when n : Int64` |
| `Array(Int64).new(5, 0)` | `Array(Int64).init(0, 5)`; `new(5)` is empty, with room for five |
| `x && c` is `nil` when `x` is `nil` | The same, unless `c` is a `Bool`: then it is `false`, so that `x && x > 3` is a `Bool` |
| `if @v` narrows the field | It does not: write `if v = @v`, which narrows `v` |
| Assigning a narrowed `x` retypes it | Not supported: write a new name |
| `x.not_nil!` | None: narrow with `if x`, `x || default` or `x.try { }` |

See [types](types.md) for examples.

## Capabilities

```crystal
class Counter
  @n : UInt32 = 0

  def ref incr : UInt32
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
    env.out <~ print("#{c.count}")
  end
end
```

```text
1
```

A method changes its object only if it is `def ref`. Passing data to another actor needs `iso`, `val` or `tag`. See [capabilities](capabilities.md).

## Blocks

`yield` works in your own methods; see [blocks](blocks.md). On Pony's types, `each`, `each_with_index` and `times` are real loops, and `break` and `next` work in them:

```crystal
3.times do |i|
  next if i == 1
  env.out <~ print("#{i}")
end
```

```text
0
2
```

The count of `times` is a `USize`. Any other block is a lambda, see [blocks](blocks.md).

## Strings and printing

`"#{x}"` works as in Crystal and calls `string` on the value: where Crystal has `def to_s`, give your type `def string : String`. `print` takes a `String`, not any value, and adds the newline. A float prints as in Crystal: `1.0`, `0.1`, `502579.5`.

## Types that differ

| Crystal | Sparkle |
|---|---|
| `Int32`, `UInt8`, `Float64` | the same; `Int8` … `Int128` and `UInt8` … `UInt128` |
| `Nil` | `Nil`; `T?` is `T \| Nil` |
| `Tuple`, `{1, "a"}` | `{1, "a"}`, read with `t[0]` and `t[1]` |
| `Proc` | not supported yet |
| `Char` | none: `'a'` is an integer literal |
