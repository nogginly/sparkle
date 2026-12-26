# Classes

## `class`

```crystal
class Point
  @x : Int32
  @y : Int32

  def self.new(x : Int32, y : Int32)
    @x = x
    @y = y
  end

  def x : Int32
    @x
  end

  def y : Int32
    @y
  end
end

actor Main
  def self.new(env : Env)
    p = Point.new(3, 4)
    env.out <~ print("(#{p.x}, #{p.y})")
  end
end
```

```text
(3, 4)
```

| Declaration | Is |
|---|---|
| `class Foo` | objects with fields and methods; default capability `ref` |
| `struct Foo` | a class for passing to C code |
| `primitive Foo` | one value, no fields; call its methods on the name: `Foo.twice(21)` |
| `actor Foo` | see [actors](actors.md) |
| `trait Foo` | a named interface that types opt into with `include` |
| `interface Foo` | a trait that any type with the right methods satisfies |
| `enum Foo` | see [enums](enums.md) |

A declaration may carry a capability: `class val Point`. See [capabilities](capabilities.md).

## Fields

```crystal
class Counter
  @n : UInt64 = 0
  @name : String = "counter"

  def ref incr : UInt64
    @n += 1
  end

  def count : UInt64
    @n
  end
end
```

- A field is `@name : Type`, with an optional default. The type is required.
- Fields are private to the type. Reach one from outside through a method, or declare it with `getter` or `property` (see below); `def count` may share a name with `@count`.
- A constructor must set every field that has no default.
- `o.@x` reads field `x` of another object of the same type, and never calls a method.

## Accessors

`getter`, `setter` and `property` declare a field and the methods that read or write it.

```crystal
class Node
  getter name : String
  property count : Int32 = 0
  property? open : Bool = false

  def self.new(name : String)
    @name = name
  end
end

actor Main
  def self.new(env : Env)
    n = Node.new("root")
    n.count += 2
    n.open = true
    env.out <~ print("#{n.name} #{n.count} #{n.open?}")
  end
end
```

```text
root 2 true
```

| Write | You get |
|---|---|
| `getter name : String` | `@name : String` and `def name : this->String` |
| `getter? done : Bool` | `@done : Bool` and `def done? : this->Bool` |
| `setter name : String` | `@name : String` and `def name=(value : String)` |
| `property name : String` | both of the above |
| `property? done : Bool` | `done?` and `done=` |
| `getter x : Int32, y : Int32` | one of each per name |
| `getter name` | the accessor alone, for a field `@name : T` declared above it |

- A default works as for a field: `property count : Int32 = 0`.
- A getter returns `this->T`, so it also works for a field that holds a `ref` object, in a `def` without `ref`.
- `setter` and `property` are an error in a `class val`.
- `getter!` and `property!` are not supported. Write the method.
- Outside a type's body, `getter` is an ordinary name.

## Constants

```crystal
class Circle
  SIDES = 0
  LIMIT : USize = 100
  NAME = "circle"
  @r : Float64

  def self.new(r : Float64)
    @r = r
  end

  def area : Float64
    Math::PI * @r * @r
  end

  def label : String
    "#{NAME} with #{SIDES} sides"
  end
end

actor Main
  def self.new(env : Env)
    c = Circle.new(1.0)
    env.out <~ print("#{c.label} #{Circle::NAME} #{c.area}")
  end
end
```

```text
circle with 0 sides circle 3.141592653589793
```

- `NAME = value` in a type's body is a constant, its name in capitals, as in Crystal: `Circle::NAME` from anywhere, `NAME` inside the type.
- The value must be a literal for now: a number, a string or `true`/`false`. Its type is the literal's, `Int32` for `0` and `Float64` for `2.5`, unless a suffix, `BIG = 100_u64`, or a declared type says otherwise.
- Declare a constant's type when it is not `Int32`: `LIMIT : USize = 100` compares with an array's `size` as it is, where `LIMIT = 100` needs `LIMIT.to_usize`.
- `Foo::Red` is still an enum member when `Foo` is an enum.

## Constructors

```crystal
class Pair
  @a : UInt32
  @b : UInt32

  def self.new(a : UInt32, b : UInt32)
    @a = a
    @b = b
  end

  def self.twin(n : UInt32) : Pair
    new(n, n)
  end
end
```

- `def self.new` is `Foo.new(…)`, and the only constructor. Its body assigns fields; it returns the new object, so it declares no return type.
- Another way to make one is a class method that calls `new`: `Pair.twin(3)`.
- A class with no constructor and every field defaulted gets `Foo.new` with no arguments.
- `def iso self.new` or `def val self.new` makes the object `iso` or `val`.

## Class methods

`def self.name` is a method of the type, called on it: `Celsius.boiling`.

```crystal
class Celsius
  BOILING = 100
  getter degrees : Int32

  def self.new(degrees : Int32)
    @degrees = degrees
  end

  def self.boiling : Celsius
    new(BOILING)
  end

  def self.show(c : Celsius) : String
    "#{c.degrees} C"
  end
end

actor Main
  def self.new(env : Env)
    Main.say(env, Celsius.show(Celsius.boiling))
  end

  def self.say(env : Env, text : String)
    env.out <~ print(text)
  end
end
```

```text
100 C
```

- Inside one, `new(…)` is the constructor, and another class method or a constant of the type is called by its bare name.
- There is no object, so it cannot read `@degrees` or `c.@degrees`: give the class a `getter`.
- An instance method calls one through the type: `Celsius.show(self)`.
- A `module` can hold them, `Fmt.line(s)`, as in Crystal. In a `primitive`, `def self.name` and `def name` mean the same.

## Methods

```crystal
class Stack
  @items : Array(String) = Array(String).new

  def ref push(item : String)
    @items << item
  end

  def size : USize
    @items.size
  end

  def empty? : Bool
    @items.size == 0
  end
end

actor Main
  def self.new(env : Env)
    s = Stack.new
    s.push("a")
    env.out <~ print("#{s.size} #{s.empty?}")
  end
end
```

```text
1 false
```

- `def name(args) : Type`, then the body on its own lines, then `end`.
- A method with no return type returns nothing.
- The last expression is the value; `return x` leaves early.
- A method may only read its fields. To change one, write `def ref`.
- `def name=(v)` is a setter, used as `x.name = v`. It is `ref` by default.
- `def first!` can fail; `def empty?` answers a question. See [errors](errors.md).
- Default argument values: `def greet(name : String = "you")`.
- A parameter may share a name with a method of its type; Sparkle renames it underneath.

## Operators

```crystal
class Score
  @points : UInt32

  def self.new(points : UInt32)
    @points = points
  end

  def points : UInt32
    @points
  end

  def +(o : Score) : Score
    Score.new(@points + o.points)
  end

  def <(o : Score) : Bool
    @points < o.points
  end
end

actor Main
  def self.new(env : Env)
    total = Score.new(2) + Score.new(3)
    env.out <~ print("#{total.points} #{Score.new(1) < total}")
  end
end
```

```text
5 true
```

Definable: `+ - * / %`, `== != < <= > >=`, `& | ^`, `<<`, `>>`, `[]`, `[]!`, `[]=`. `def <<` and `def []=` are `ref` by default. `a[i]!` calls `[]!`.

## `trait` and `interface`

```crystal
trait Shape
  abstract def area : UInt32

  def big? : Bool
    area > 10
  end
end

class Square
  include Shape
  @side : UInt32

  def self.new(side : UInt32)
    @side = side
  end

  def area : UInt32
    @side * @side
  end
end

interface Named
  abstract def name : String
end
```

- `abstract def` has no body and no `end`.
- `abstract on name(args)` does the same for a message: every actor that satisfies the interface has that `on`. See [actors](actors.md).
- The lines after an `abstract def` or `abstract on` may state its contract, which the types that `include` it take over. See [contracts](contracts.md#on-an-interface-or-a-trait).
- A trait's other methods are defaults. `include Shape` gives them to `Square`; several `include`s are allowed.
- A type satisfies an `interface` by having the methods, with no `include`.
- Write the trait or interface as the type of a parameter or array element: `[Square.new(2)] of Shape`.
