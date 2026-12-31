# Collections

`Array` has Crystal's collection methods. They come from the library's prelude, so there is no `require`.

| Method | Means |
|---|---|
| `map { }` | a new array of the block's values |
| `select { }`, `reject { }` | the elements the block accepts, or rejects |
| `find { }` | the first element the block accepts, or `nil` |
| `any? { }`, `all? { }`, `none? { }` | whether some, every, or no element is accepted |
| `sorted? { \|a, b\| a < b }` | whether each two neighbours are in the order the block gives: `a < b` is rising with no repeats, `a >= b` is falling |
| `count { }` | how many elements the block accepts, a `USize` |
| `sum` | the elements added up |
| `reduce(initial) { \|acc, x\| … }` | folds the elements into one value, starting at `initial` |
| `includes?(value)` | whether an element `==` the value |
| `index(value)` | the position of the first equal element, a `USize`, or `nil` |
| `first?`, `last?` | the first or last element, or `nil` when empty |
| `min?`, `max?` | the smallest or largest element, or `nil` when empty |
| `join(separator)` | each element's `string`, separated |
| `empty?` | whether the array has no elements |
| `sort` | the elements in order, smallest first, as a new array |
| `sort_by { \|x\| key }` | the elements ordered by the block's key; elements with equal keys keep their order |
| `sort_in_place`, `sort_by_in_place { \|x\| key }` | the same, in this array, giving no new one |
| `shift?`, `pop?` | removes and returns the first or last element, or `nil` when empty |
| `delete_at!(i)` | removes and returns the element at `i`; partial, fails past the end |

`Array(Int64).init(0, 5)` is an array of five zeros: the value first, then the size. Every element is the same object, so give it a number or a `val`. `Array(T).new(5)` is an **empty** array with room for five.

`sort`, `map`, `each` and the others need an array that can be read freely. On an `iso` array, freeze it first: `sealed : val Array(Int64) = consume data`, then `sealed.sort`. To keep it `iso`, as when an actor sends it on, use what works [in place](#in-place).

`shift!` and `pop!` are the partial forms: they fail when the array is empty. `a[i] = v` can fail too, so write `a[i]! = v`.

```crystal
queue = [1, 2, 3]
while job = queue.shift?
  env.out <~ print("job #{job}")
end
empty = [] of Int64
env.out <~ print("#{empty.pop?}")
```

```text
job 1
job 2
job 3
nil
```

```crystal
xs = [3, 1, 4, 1, 5]
doubled = xs.map { |x| x * 2 }
big = xs.select { |x| x > 2 }
env.out <~ print(doubled.join(","))
env.out <~ print(big.join(","))
env.out <~ print("#{xs.sum} #{xs.count { |x| x == 1 }} #{xs.any? { |x| x > 4 }}")
```

```text
6,2,8,2,10
3,4,5
14 2 true
```

`sort` and `sort_by` leave the array as it was and give a new one. The keys are compared with `<`. For ties, give a tuple as the key, which compares its first items, then the next: `words.sort_by { |w| {-(counts[w]? || 0), w} }` puts the most frequent first and equal counts in alphabetical order. A stable sort lets one `sort_by` follow another:

```crystal
xs = [5, 1, 4, 2, 3, 6] of Int64
env.out <~ print("#{xs.sort} #{xs.empty?} #{([] of Int64).empty?}")
env.out <~ print("#{xs.sort_by { |x| x % 3 }}")
```

```text
[1, 2, 3, 4, 5, 6] false true
[3, 6, 1, 4, 5, 2]
```

### In place

These change the array itself. They work on an `iso` array too, so an actor can sort one it was sent and send it on:

| Call | Does |
|---|---|
| `sort_in_place`, `sort_by_in_place { \|x\| key }` | puts the elements in order; equal ones keep their order |
| `select_in_place { }`, `reject_in_place { }` | keeps, or drops, the elements the block accepts |
| `map_in_place { }` | puts what the block gives, of the element's own type, in the element's place |
| `reverse_in_place` | turns the order round |
| `swap_elements!(i, j)` | exchanges two elements; partial, fails past the end |
| `truncate(n)` | drops what comes after the first `n` elements |
| `clear` | drops every element |

```crystal
numbers = recover iso do
  [30, 10, 20] of Int64
end
numbers.sort_in_place
smallest = numbers[0]? || 0
numbers.reverse_in_place
sealed : val Array(Int64) = consume numbers
env.out <~ print("#{smallest} #{sealed}")
```

```text
10 [30, 20, 10]
```

Use `select_in_place` to drop elements, not a loop that deletes them, in which every later index moves:

```crystal
jobs = [4, 0, 7, 0]
jobs.reject_in_place { |job| job == 0 }
jobs.map_in_place { |job| job - 1 }
env.out <~ print("#{jobs}")
```

```text
[3, 6]
```

When the block fails, so does the call. The array is then as it was, except after `map_in_place`, which has replaced the elements before that one.

Crystal writes `sort!` and `reverse!`. In Sparkle a `!` says that a call can fail, and these cannot.

In `map`'s block, `next v` gives the element's value, as in Crystal:

```crystal
xs = [3, 1, 4]
labels = xs.map do |x|
  next "small" if x < 3
  "big"
end
env.out <~ print(labels.join(","))
```

```text
big,small,big
```

`reduce` passes the accumulator first, then the element:

```crystal
xs = [1, 2, 3]
env.out <~ print("#{xs.reduce(10) { |acc, x| acc + x }}")
```

```text
16
```

## Equality

`==` and `!=` compare two arrays, two hashes or two tuples by value, and what they hold by the same rules. The order of an array's elements matters; a hash's does not. A literal takes the other side's type.

```crystal
xs = [3, 1, 2]
h = {"a" => [1, 2]}
pair = {1, "one"}
env.out <~ print("#{xs.sort == [1, 2, 3]} #{xs == [1, 2, 3]} #{h == {"a" => [1, 2]}} #{pair != {1, "two"}}")
env.out <~ print("#{xs is xs} #{xs.map { |x| x } is xs}")
```

```text
true false true true
true false
```

- `is` asks whether both are the same object.
- A class needs a `==` of its own to be compared, alone or in an array: `def ==(other : box Point) : Bool`. That also gives it `!=`.
- Comparing two kinds, such as an array with a number, is an error.
- `when [1, 2]` in a `case` is an error: use `if xs == [1, 2]`.
- `[1] == [1]`, with a literal on both sides, has no type to compare in: put one side in a local.
- `sparkle prove` does not cover a clause that compares arrays, such as `guarantees result == ys`. It is still checked when the program runs.

## Hash

`{k => v}` is a `Hash`, Pony's `Map`. It is **unordered**: iteration follows the map's slots, not insertion, so do not rely on the order. `{} of String => Int32` is an empty one.

```crystal
ages = {"ada" => 36, "alan" => 41}
ages["grace"] = 85
if age = ages["alan"]?
  env.out <~ print("alan #{age}")
end
total : Int32 = 0
ages.each do |name, age|
  total += age
end
env.out <~ print("#{ages.size} #{total} #{ages.fetch("bob", 0)} #{ages.has_key?("ada")}")
```

```text
alan 41
3 162 0 true
```

- `h[k]!` is the value, or a failure the caller handles; `h[k]?` is the value or `nil`. A bare `h[k]` is an error.
- `h[k] = v` sets a key; `size` and `empty?` count.
- `fetch(k, default)` and `has_key?(k)` look up without failing.
- `delete(k)` removes a key and returns its value, or `nil`.
- `keys` and `values` are arrays.
- `each { |k, v| }`, `select { |k, v| }` and `reject { |k, v| }`; the last two return a hash.
- `map`, `count`, `any?` and the rest of the table above work on the `{k, v}` pairs.

## Printing

`"#{x}"` and `x.string` print an `Array`, a `Hash` and a tuple as Crystal does: `String` elements are quoted, `nil` prints `nil`, and collections nest.

```crystal
xs = [1, 2]
names = ["a", "b"]
maybe : Array(Int32?) = [1, nil]
ages = {"ada" => 36}
pair = {1, "x"}
env.out <~ print("#{xs} #{names} #{maybe} #{ages} #{pair}")
```

```text
[1, 2] ["a", "b"] [1, nil] {"ada" => 36} {1, "x"}
```

## Empty arrays

`min?`, `max?`, `first?`, `find` and `index` return `nil` when there is nothing to return. Test with `nil?`:

```crystal
empty = [] of Int32
env.out <~ print("#{empty.min?.nil?} #{[2, 1].min?.nil?}")
```

```text
true false
```

Crystal's raising `min` and `max` are not provided: a method that can fail ends in `!` in Sparkle.

## Pony's names

Pony's `Array` already has `find` and `delete`, with other meanings. Here `find { }` is Crystal's. For Pony's `find(value)`, which gives an index, call `index(value)`; for Pony's `delete(i)`, which removes at an index, call `delete_at!(i)`:

```crystal
xs = [10, 20, 30]
begin
  removed = xs.delete_at!(1)
  env.out <~ print("#{removed} #{xs.join(",")}")
  xs.delete_at!(5)
rescue
  env.out <~ print("past the end")
end
```

```text
20 10,30
past the end
```

## How they work

Every method is inlined: each call is replaced by a copy of the method's body, as for a method of yours that `yield`s (see [blocks](blocks.md)). Nothing is added to Pony's `Array`, and a method that is never called costs nothing.

The prelude declares them in Sparkle. `module Enumerable(A)` holds the methods, written with `each` and `yield`, and a type opts in with `include`:

```text
module Enumerable(A)
  def select(&block : A -> Bool) : Array(A)
    result = [] of A
    each do |x|
      result << x if yield x
    end
    result
  end
end

class Array(A)
  include Enumerable(A)
end
```

`A` is the receiver's element type. A method whose block makes a new type, as `map` does, names it with `forall B`.
