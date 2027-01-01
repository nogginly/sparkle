# Types

## Built-in types

```crystal
small : UInt8 = 200
wide = small.u32 + 100
env.out <~ print("#{wide} #{small.f64}")
```

```text
300 200.0
```

| Type | Notes |
|---|---|
| `Int8` `Int16` `Int32` `Int64` `Int128` | signed |
| `UInt8` … `UInt128` | unsigned |
| `Float32` `Float64` | |
| `Bool` | `true`, `false` |
| `String` | immutable text |
| `Nil` | the type of `nil` |
| `Array(T)` | growable array |

`ILong`, `ULong`, `ISize` and `USize` also exist. `USize` is what `size` returns and what an index is.

Every integer type has its bounds, as `Int32.max_value` and `Int32.min_value`:

```crystal
env.out <~ print("#{Int32.max_value} #{Int32.min_value} #{UInt8.min_value}")
```

```text
2147483647 -2147483648 0
```

Pony's short names (`U8`, `I32`, `F64`) are accepted too. Every other Pony standard library type is usable by its own name, with Crystal's `(…)` for type arguments.

## Converting numbers

Numbers never convert on their own. Convert with Crystal's names, `to_i8` … `to_i128`, `to_u8` … `to_u128`, `to_i` (`Int32`), `to_u` (`UInt32`), `to_f32`, `to_f64`, `to_f`, and Sparkle's `to_isize` and `to_usize`. A conversion to an integer stops the program when the value does not fit, as arithmetic does; from a float it truncates toward zero. A literal that does not fit its type, `300` or `-1` as a `UInt8`, does not compile.

```crystal
n = 300_u32
env.out <~ print("#{n.to_u16} #{n.to_f64 / 8} #{-3.7.to_i32}")
```

```text
300 37.5 -3
```

Pony's names, `u8 u16 … usize i8 … isize f32 f64`, are the wrapping form, as `&+` is for `+`: `300_u32.u8` is `44`.

## Checked arithmetic

Integer `+ - *`, `/`, `%`, unary `-` and `+= -= *= /= %=` stop the program when the result does not fit the type, or when the divisor is zero, as in Crystal. The message names the operation's place and exits with status 1:

```text
main.spk:4:9: arithmetic overflow
main.spk:7:9: division by zero
```

`&+`, `&-`, `&*` and `&+= &-= &*=` wrap instead. Use them where wrapping is the point, such as a hash:

```crystal
h : UInt32 = 2166136261
h = (h ^ 97) &* 16777619
big : UInt32 = 4294967295
env.out <~ print("#{h} #{big &+ 2}")
```

```text
3826002220 1
```

Overflow cannot be rescued. Where the numbers come from outside, and too large a result is an error to report, use `addc`, `subc`, `mulc` or `divc`: each gives the wrapped result and whether it overflowed. Test a divisor for zero first.

```crystal
a : Int64 = 9223372036854775807
sum, over = a.addc(1)
env.out <~ print(over ? "too large" : "#{sum}")
```

```text
too large
```

Floats and strings keep their usual `+`. `<<` and `>>` are not checked, nor are Pony's conversions such as `n.u8`; `n.to_u8` is. The checks stay in `--release` builds. `--prove` leaves out the ones `sparkle prove` shows cannot fail, as when `i += 1` runs only while `i < n`.

`sparkle check --wrapping PATH` lists every operation that wraps, for review. For the hash above:

```
main.spk:2:5: wraps: &*
main.spk:4:26: wraps: &+
2 wrapping
```

## Math

`Math` has `sqrt`, `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `atan2(y, x)`, `exp`, `log`, `log2`, `log10`, `cbrt` and `hypot(x, y)`, all on `Float64`, and the constants `Math::PI` and `Math::E`. They need no `require`. A `Float64` prints as Pony does, so `4.0` is `4`.

```crystal
env.out <~ print("#{Math.sqrt(16.0)} #{Math.hypot(3.0, 4.0)} #{Math::PI}")
env.out <~ print("#{Math.sin(Math::PI / 2.0)} #{Math.exp(1.0)} #{Math.atan2(1.0, 1.0)}")
```

```text
4.0 5.0 3.141592653589793
1.0 2.718281828459045 0.7853981633974483
```

## Unions and `?`

```crystal
alias Id = UInt32 | String

class Show
  def describe(x : Id) : String
    case x
    when n : UInt32 then "number #{n}"
    when s : String then "text #{s}"
    end
  end
end

actor Main
  def self.new(env : Env)
    show = Show.new
    env.out <~ print(show.describe(5))
    env.out <~ print(show.describe("hi"))
  end
end
```

```text
number 5
text hi
```

- `A | B` takes either. Take it apart with `case` and `when name : Type`, see [control-flow](control-flow.md).
- `T?` is `T | Nil`. `x.nil?` tests it, and narrows it, see *Optionals* below. Write the capability first: `val String?` is `(val String) | Nil`.
- A `case` that covers every member of a union has no `else`; adding one is an error.

```crystal
primitive Names
  def first(xs : Array(String)) : String?
    begin
      xs[0]!
    rescue
      nil
    end
  end
end

actor Main
  def self.new(env : Env)
    missing = Names.first([] of String)
    present = Names.first(["ada"])
    env.out <~ print("#{missing.nil?} #{present.nil?}")
  end
end
```

```text
true false
```

`x.as!(T)` narrows to `T`, and can fail, so the method that calls it is partial (see [errors](errors.md)).

## Optionals

An `if` on an optional tests for `nil` and narrows it: inside the branch the name is a `T`, not a `T?`.

```crystal
class Queue
  @n : Int64 = 3

  def ref pop? : Int64?
    if @n > 0
      @n -= 1
      @n
    else
      nil
    end
  end
end

actor Main
  def self.new(env : Env)
    a : Int64? = 4
    c : Int64? = nil
    if a
      env.out <~ print("a+1=#{a + 1}")
    end
    if c.nil?
      env.out <~ print("c is nil")
    else
      env.out <~ print("c=#{c + 1}")
    end
    q = Queue.new
    while v = q.pop?
      env.out <~ print("popped #{v + 0}")
    end
    n = c || 7
    env.out <~ print("#{n + 1} #{a.try { |x| x + 100 }} [#{c}]")
    env.out <~ print("#{label(a)} #{label(c)}")
  end

  def label(x : Int64?) : String
    return "none" unless x
    "#{x + 1}"
  end
end
```

```text
a+1=5
c is nil
popped 2
popped 1
popped 0
8 104 [nil]
5 none
```

A guard may test several, and may assign what it tests:

```crystal
class Pair
  def gap(xs : Array(Int64)) : String
    return "too short" unless (low = xs[0]?) && (high = xs[1]?)
    "#{high - low}"
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Pair.new.gap([2, 9])} #{Pair.new.gap([2])}")
  end
end
```

```text
7 too short
```

`if low.nil? || high.nil?` with a body that returns does the same.

A `while` narrows each turn, and an `&&` chain too: `x` is a `T` in the rest of the condition and in the body, up to the assignment that moves it on.

```crystal
class Node
  @value : Int64
  @following : Node?

  def self.new(value : Int64, following : Node? = nil)
    @value = value
    @following = following
  end

  def value : Int64
    @value
  end

  def following : this->Node?
    @following
  end
end

actor Main
  def self.new(env : Env)
    current : Node? = Node.new(1, Node.new(2, Node.new(7)))
    while current && current.value < 5
      env.out <~ print("at #{current.value}")
      current = current.following
    end
  end
end
```

```text
at 1
at 2
```

- `getter following : Node?` declares the field and a `def following : this->Node?` for you; see [classes](classes.md).
- Narrowing works for `if`, `unless` (in its `else` branch, for an `&&` chain), `while`, `&&`, `||`, `x || default`, `x.try { }` and the rest of a block after a guard clause such as `return unless x`.
- `x || default` takes any optional on the left, a call or field included, and evaluates it once. The default may be a jump, to leave when the value is missing: `job = queue.shift? || return`, `y = h[k]? || next`. On an array or a hash of numbers it is as fast as `xs[i]! rescue 0`.
- In a generic class, `@items[i]? || d` on elements of the type parameter `A` is an error, since `A` may itself be optional: write `@items[i]! rescue d`.
- In a condition, `||` tests each side: `if error || n > 5` runs when `error` is not `nil`, or when `n > 5`.
- A condition is a `Bool` or an optional. Any other type is an error, and so is a `Bool?`: write `x == true`.
- Only locals and parameters narrow. For a field, copy it: `if v = @v`.
- In an `&&` chain, an assignment comes first and in parentheses, as in Crystal: `if (v = queue.shift?) && v > 0`, and `while (line = lines.shift?) && line != ""`. Put it after another term, `if ready && (v = queue.shift?) && v > 0`, and it is an error: `queue.shift?` would run before `ready` is tested. Nest the `if`s instead.
- `nil` prints as `nil` in `"#{x}"`.

`==` and `!=` work on any optional. A `nil` optional is not equal to a value, as in Crystal, so `x == "hi"` is `false` and `x != "hi"` is `true`; `x == nil` tests for `nil`, and narrows as `x.nil?` does: `x == nil || x.size > 0`. A literal on the left is fine, and a `Bool?` compares with `== true` or `== false`:

```crystal
x : String? = nil
flag : Bool? = false
n : Int64? = 3
env.out <~ print("#{x == "hi"} #{x != "hi"} #{x == nil} #{flag == false} #{3 == n}")
```

```text
false true true true true
```

`==` also compares two arrays, two hashes or two tuples by value; see [collections](collections.md#equality).

`x.try { … } || default` narrows the block's value like any optional. A `return`, `next` or `break` with no value is a jump that ends at a closing bracket or a comma, so it can sit inside parentheses:

```crystal
class Table
  @h : Hash(String, Int64)

  def self.new
    @h = {"a" => 1_i64}
  end

  def find(k : String) : Int64
    v = (@h[k]? || return -1)
    v + 10
  end

  def score(rows : Array(Array(Float64)), i : USize, j : USize) : Float64
    rows[i]?.try { |row| row[j]? } || 0.5
  end
end

actor Main
  def self.new(env : Env)
    t = Table.new
    rows = [[1.5, 2.5] of Float64, [3.5] of Float64] of Array(Float64)
    env.out <~ print("#{t.find("a")} #{t.find("z")} #{t.score(rows, 0, 1)} #{t.score(rows, 1, 1)}")
  end
end
```

```text
11 -1 2.5 0.5
```

## Tuples

```crystal
t = {1_u8, "a"}
env.out <~ print("#{t[0]} #{t[1]}")
```

```text
1 a
```

A tuple is read with a literal index, `t[0]`, `t[1]`, and its type is written `{UInt8, String}`. A tuple pattern in `case` is in [control-flow](control-flow.md).

## Other type forms

| Form | Means |
|---|---|
| `A & B` | both: an object that is an `A` and a `B` |
| `Proc(A, B)` | a function from `A` to `B`; the last type is the result, `Nil` for none |
| `this->A`, `box->A` | `A` as seen through the receiver, or through a `box` |

A lambda is passed where an `interface` with an `apply` method is expected; see [blocks](blocks.md).

## Aliases

`alias Names = Array(String)` gives a type another name. `Id` above is one.

## Generics

```crystal
class Box(A : val)
  @value : A

  def self.new(value : A)
    @value = value
  end

  def get : A
    @value
  end
end

actor Main
  def self.new(env : Env)
    box = Box(String).new("boxed")
    env.out <~ print(box.get)
  end
end
```

```text
boxed
```

- `class Box(A)` has an unconstrained parameter. `Box(A : val)` demands a `val` argument; `Box(A : val Stringable)` also a type bound. See [capabilities](capabilities.md).
- To compare elements with `==`, demand it: `class Bag(T : val Equatable(T))`. Without it, `==` on a `T` is an error. Numbers, strings and classes that `include Equatable(Foo)` satisfy it.
- Type arguments are always written out at a constructor: `Box(String).new(…)`.
- Generic methods are not supported; only types are generic.

## Type inference

Locals take the type of their first value. A number with nothing else to give it a type is an `Int32`, or a `Float64` if it has a point, as in Crystal: `n = 5`, `[1, 2]`, `7.string`, `"#{1 + 2}"`. Where the context has a type, the number takes it: `small : UInt8 = 1`, `f(1)`. A method's parameters and return type are written out; a return type may be left off when the method returns nothing.

```crystal
n = 5
half = n / 2
ratio = 2.5
evens = [2, 4, 6]
env.out <~ print("#{half} #{ratio} #{evens.size} #{1 + 2}")
```

```text
2 2.5 3 3
```
