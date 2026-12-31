# Blocks

A block follows a call as `do |x| … end` or `{ |x| … }`. Three method names make it a loop, the prelude's methods (`map`, `select`, … see [collections](collections.md)) are inlined, and any other name makes it a lambda.

## `each`

```crystal
names = ["ada", "grace"]
names.each do |name|
  env.out <~ print("hello, #{name}")
end
```

```text
hello, ada
hello, grace
```

`each` runs the block once per element. It works on anything with a `values()` method: `Array`, `String`, and the collections in Pony's `collections` package, and on a range written in place, as `(1..n).each`.

## `each_with_index`

```crystal
names = ["ada", "grace"]
names.each_with_index do |name, i|
  env.out <~ print("#{i}: #{name}")
end
```

```text
0: ada
1: grace
```

The element comes first, then its index, a `USize`.

- A block that names two or more parameters, given one yielded value, takes it apart as a tuple: `|k, v|` binds `_1` and `_2`. This is how `h.each { |k, v| … }` reads a hash's pairs.

## `times` and ranges

```crystal
total : USize = 0
4.times do |i|
  total += i
end
(1..3).each do |n|
  total += n
end
env.out <~ print("#{total}")
```

```text
12
```

- `n.times` counts from 0 to `n - 1`. `n` must be a `USize`, so write `count : USize = 4`, or call `n.to_usize`.
- `(a..b).each` includes `b`; `(a...b).each` stops before it. The elements are `USize`. When `b` is below `a`, neither runs.

## Loop bodies

The block is a real loop body, so `break` and `next` work, and the block may assign to variables declared outside it.

```crystal
found = ""
["ada", "grace", "edsger"].each do |name|
  next if name.size < 4
  found = name
  break
end
env.out <~ print(found)
```

```text
grace
```

A variable first assigned inside the block exists only there, as in any block. Declare it before the loop.

## Lambdas

Any other block, on a method that is not in the prelude, is a lambda, passed as the call's last argument. The callee takes an object with an `apply` method, usually an `interface`:

```crystal
interface Op
  abstract def apply(x : UInt32) : UInt32
end

primitive Run
  def twice(x : UInt32, f : val Op) : UInt32
    f(f(x))
  end
end

actor Main
  def self.new(env : Env)
    five : UInt32 = 5
    doubled = Run.twice(five) { |x| x * 2 }
    env.out <~ print("#{doubled}")
  end
end
```

```text
20
```

- The parameter types come from the interface, so the block names them only.
- `do |x| … end` and `{ |x| … }` are the same.
- `&.name` is short for `{ |x| x.name }`: `Run.measure("text", &.size)`.
- A lambda can read the locals and parameters of the method around it: `{ |x| x + step }`.

## `yield`

A method of yours whose body has `yield` takes a block, as in Crystal. Each call is replaced by a copy of the method's body, so the block runs in the caller and can change its locals:

```crystal
class Bag
  @items : Array(UInt32)

  def self.new
    @items = [1_u32, 2_u32, 3_u32]
  end

  def each_item
    @items.each do |x|
      yield x
    end
  end
end

actor Main
  def self.new(env : Env)
    total : UInt32 = 0
    Bag.new.each_item do |v|
      total += v
    end
    env.out <~ print("#{total}")
  end
end
```

```text
6
```

- `yield a, b` passes two values; the block may name fewer.
- A method that yields may call another with a block, and may not reach itself.
- The method is picked by the receiver's type, so `each` on your type is yours, and `each` on an `Array` is a loop.
- `yield x` has a value, the block's last expression: `total += yield x`.
- In the block, `next` ends this run, `break` leaves the whole call, and `return` returns from your method, as in Crystal. In the yielding method, `return` ends the call.
- They take values as in Crystal: `next v` gives this `yield` the value `v`; `break v` and `return v` (in the yielding method) give the call the value `v`:

  ```crystal
  def find_item : UInt32?
    @items.each do |x|
      return x if yield x
    end
    nil
  end

  labels = xs.map do |x|
    next "small" if x < 10
    "big"
  end
  ```

- A value from a jump needs a declared type, because Pony needs it written out. `next v`, where the `yield` value is used, needs the block's type, as in `def map(&block : A -> B)`. `break v` and `return v`, where the call's value is used, need the method's return type. Without one, the error says which to add.
- Where the block's value is used, `next` must carry a value.
- Not yet: `break` in a block whose `yield` value is used, as in `map { |x| break … }`.
