# Hash: a design proposal

How Crystal's `Hash` comes to Sparkle: its literals, its lookups and its methods, over Pony's `Map`. The decisions are settled; they are listed below. Three facts were checked against Pony 0.78.2 first:

- Each lowering in this note compiles and runs.
- Pony's `Map` iterates in the order of its hash slots, not insertion order. `b, a, c` inserted came back as `c, a, b`.
- `Map` is an alias of `HashMap[K, V, HashEq[K]]`, so a receiver's type prints as `HashMap[…]`. That is the type the prelude reopens.

## What it looks like

```crystal
ages = {"ada" => 36, "alan" => 41}
ages["grace"] = 85
env.out <~ print("#{ages["ada"]!}")            # 36, or an error the caller handles
if age = ages["linus"]?                         # Int32?, narrowed
  env.out <~ print("#{age}")
end
env.out <~ print("#{ages.fetch("bob", 0)} #{ages.has_key?("alan")} #{ages.size}")
ages.each do |name, age|
  env.out <~ print("#{name} #{age}")
end
old = ages.map { |name, age| age > 40 }         # Enumerable over {K, V} pairs
empty = {} of String => Int32
```

## The rules

| Sparkle | Pony | Notes |
|---|---|---|
| `{"a" => 1, "b" => 2}` | `Map[String, I32].>update("a", 1).>update("b", 2)` | `K` and `V` from the entries' types, read from a round, as narrowing reads a subject's |
| `{} of K => V` | `Map[K, V]` | an empty literal needs its types, as `[] of T` does |
| `h[k]!` | `h(k)?` | the value, or an error the caller handles; Crystal's `h[k]` |
| `h[k]?` | `try h(k)? else None end` | `V?`, which narrows; also `a[i]?` on an `Array` |
| `h[k]` | an error: write `h[k]!` or `h[k]?` | also for `a[i]` on an `Array`, in place of `ponyc`'s message |
| `h[k] = v` | `h(k) = v` | Pony's `update` |
| `h.fetch(k, d)` | `h.get_or_else(k, d)` | |
| `h.has_key?(k)` | `h.contains(k)` | |
| `h.delete(k)` | `try h.remove(k)?._2 else None end` | `V?`: the removed value, or `nil` |
| `h.each { \|k, v\| … }` | `for (k, v) in h.pairs() do … end` | inline-only, from the prelude |
| `h.keys`, `h.values` | an `Array` filled from `keys()`, `values()` | Crystal returns arrays; Pony returns iterators |
| `h.size`, `h.empty?` | `size()`, `size() == 0` | |
| `map`, `select`, `count`, `any?` … | Enumerable's, over `{K, V}` | see decision 5 |

The methods live in the prelude, as for `Array`: `class HashMap(K, V, H)` reopened with inline-only methods, and `include Enumerable({K, V})`. `Hash(K, V)` in a type is `Map[K, V]`, as `Int32` is `I32`. A user type used as a key needs `hash` and `==`, which is Pony's rule (`Hashable` and `Equatable`).

## Decisions

1. **The first set** of methods is as in the table. Agreed.
2. **Literals now.** Agreed.
3. **`h[k]!` fails, `h[k]?` is `nil`, and a bare `h[k]` is an error** that names both. Agreed. It is the same rule as `Array`'s `a[i]!`. `Array` gains `a[i]?` and the same error for a bare `a[i]`.
4. **Order: (a), Pony's `Map`, unordered.** Crystal's `Hash` keeps insertion order; Pony's `Map` does not.
   - **(a)** Use Pony's `Map` and document that the order is the map's own. It costs nothing and is ready now. The order is the same on every run, since Pony hashes with a fixed key, though a 32-bit build may order differently from a 64-bit one. But `{"b" => 2, "a" => 1}` prints and iterates as the map arranges it.
   - **(b)** Make `Hash` an ordered class in the prelude, keeping a `Map` from key to index beside an `Array` of entries. That gives Crystal's behaviour, at some cost in memory and on `delete`. It also needs a constraint Sparkle cannot write yet: a key type must be `Hashable #read & Equatable[K] #read`.

   Chosen: (a). (b) stays possible if the benchmarks or real code want it; output that depends on the order sorts first.
5. **Blocks over pairs**, agreed. `Enumerable` yields one value per element. For a hash that value is the tuple `{k, v}`, and a block written `|k, v|` takes it apart, as Crystal does. The rule: when `yield` passes one value and the block names two or more parameters, they bind to the value's `_1`, `_2` and so on. It applies to any yielding method, so `pairs.each { |a, b| … }` works too. Today such a block is an error. Crystal's `Hash#select` and `reject` return a `Hash`, but Enumerable's return an `Array` of pairs. The prelude's `HashMap` defines its own `select` and `reject`, returning a `Map`, as in Crystal.

## Not covered

- **Printing a hash** (`"#{h}"`). It comes with the next step, printing arrays: Crystal shows `{"a" => 1}`.
- **Default values** (`Hash.new(0)`, `Hash.new { |h, k| … }`). Write `h.fetch(k, 0)`.
- **Symbol keys** (`{a: 1}`). Sparkle has no symbols.

## Building it

Proposed order, one change:

1. The spec section.
2. `{k => v}` and `{} of K => V` in the parser.
3. The literal's lowering, with its types from a round.
4. `[]?`, and the error for a bare `[]` that can fail.
5. Tuple parameters for one yielded value.
6. The prelude's `HashMap` methods.
7. An example, the skill page, and `limits.md`.

Built as proposed; the rules as built are in [step1-spec.md](step1-spec.md), *Hash*. Two changes from the plan: a bare `h[k]` keeps `ponyc`'s error, reworded, since the translator cannot tell which lookups can fail; and building it found and fixed four bugs in `yield` inlining and narrowing (block parameters overwrote caller locals of the same name; sites inside a value's statements were missed; a probe's loop was stubbed; narrowing inside a branch did not wait for its condition). The `implementer` wrote the specs, the example and the skill pages.
