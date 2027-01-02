# What the prover knows of each core type

A catalogue: for each core type, what `sparkle prove` can say of it today, what it cannot, and what it would take. The verdicts were read from reports, one small method a claim, such as `guarantees result == a.min(9)` on a body of `a.min(9)`.

A type the prover cannot model costs proofs, not truth. Its clauses are `not covered` and run as checks. These gaps are missing features, not false proofs.

## Do others model every type first?

No, but both give each core type a mathematical twin early, and prove about the twin.

| | Dafny | SPARK | Sparkle today |
|---|---|---|---|
| Integers | `int` has no limit; bounded ones are subsets | bounded, each operation proved to fit | as SPARK |
| Floats | `real` is exact; [`fp32` and `fp64`](https://github.com/dafny-lang/dafny/blob/master/docs/DafnyRef/Types.md) follow IEEE 754 | modelled, though its guide says provers handle many or non-linear operations [imprecisely](https://github.com/AdaCore/spark2014/blob/master/docs/ug/en/source/how_to_investigate_unproved_checks.rst) | unknown |
| Maps | `map` is a value in the language | Ada's own containers are refused; the [SPARK library](https://github.com/AdaCore/spark2014/blob/master/docs/ug/en/source/spark_libraries.rst) has others, with contracts, written for proof | unknown |
| What has no model | not expressible, or taken on trust by an axiom | refused, or unproved | `not covered`, and checked when it runs |

SPARK met your question exactly. It could not prove programs that use Ada's standard containers, so it wrote new ones with an interface that can be proved about, backed by mathematical sequences, sets and maps.

## Two ways to make a type provable

```mermaid
flowchart TD
  A[A type of the standard library] --> B{{Does its behaviour fit in a few exact rules?}}
  B -- yes --> C[Model it: the prover takes the rules as given]
  B -- no --> D{{Can it be built from types already modelled?}}
  D -- yes --> E[Implement it in Sparkle, with contracts we prove]
  D -- no --> F[Leave it checked at run time, or wrap it in a trusted method]
  C --> G[The hunt for false proofs tests the rules against the real type]
  style C stroke:#2a7,stroke-width:3px
  style E stroke:#27a,stroke-width:3px
```

- **Modelling** rests on trust: that Pony's class does what our rules say. `Array` works this way today. It costs nothing when the program runs.
- **Implementing** removes that trust and adds work. Proving a hash table is a research-sized task: the [verification of Scala's `LongMap`](https://arxiv.org/abs/2107.08824) was a paper of its own, and found a bug that shows only in large tables.

Modelling first is the better bargain. The same rules then become the contract that an implementation of our own would have to meet.

## The catalogue

Size: **S** is a rule or two in the prover, **M** a part of its own, **L** a design note first.

### Values

| Type | Known | Missing | How | Size |
|---|---|---|---|---|
| Integers, all widths | `+ - * / %` and comparisons, overflow, the wrapping forms, checked conversions | `min`, `max`, `abs` | model: each is a choice, `a < b ? a : b` | S |
| Integer bits | `a & 255` in code, as a remainder | `&` in a clause, `\|`, `^`, `~`, `<<`, `>>` | model: shifts and masks by a constant as `*`, `/`, `%`; the rest as z3's bit-vectors | S, then M |
| `Bool` | `&&`, `\|\|`, `!`, `==`, `!=` | `^` | model: it is `!=` | S |
| Characters | their numbers | nothing | | |
| Enums | members, `==`, `.red?`, `case` | nothing common | | |
| `Float64`, `Float32` | nothing | comparison, arithmetic, `NaN`, conversions | model: z3's IEEE 754 theory | M |
| Optionals | `nil` or not, and the value | nothing common | | |
| Tuples | each part | a part that is an array or an object | model: as a field of an object | M |
| Unions, `Int32 \| String` | which value, by `is` | which type, after a `case` | model: a tag beside the value | M |

### Collections and text

| Type | Known | Missing | How | Size |
|---|---|---|---|---|
| `String` | `size`, bytes, letters, `==`, the size of `s + t` | `<`, `contains`, `starts_with`, `upper` | model: `<` should say `not covered`, not show a counterexample; the searches by z3's strings | S, then M |
| `ref String` | `is` | everything else | model: a history, as an array has | M |
| `Array` of plain values | size, elements, writes, `all?`, `sorted?`, `includes?` | `any?`, `==`, `max?`, `min?` | model: `any?` is `!all?` of the opposite; `max?` is an element that none exceeds | S, S, M |
| `Array`, totals | | `count`, `sum` | a count that each `push` and write adjusts | L |
| `Array` of arrays | the outer one's size | the inner ones | model: an array reached through another | L |
| `Hash` | nothing | `size`, `h[k]?`, `h[k] = v`, `has_key?`, `delete`, `fetch`, `each` | model: see below | M |
| `Set` | nothing | the same, without values | model: a `Hash` whose values do not matter | S after `Hash` |
| Ranges | a loop over one written in place | a range in a variable | model: two integers | S |

### Objects and the outside

| Type | Known | Missing | How | Size |
|---|---|---|---|---|
| An object of the program | its identity, its fields while followed | its own `==`; a getter of a field that can change; a method with an argument | read the method in place, as a one-line method without arguments is | M |
| A type parameter | its identity | `==`, `<` | the contract of its interface | L |
| Time, files, the network | nothing | everything | neither: wrap it in a `trusted def` | |

## `Hash`

The prover keeps an array as a history: after `a[k]! = v`, index `i` holds `v` if `i == k`, else what it held. A hash is the same story told of keys, and simpler, as nothing shifts.

| After | Key `j` holds | `size` |
|---|---|---|
| `{} of K => V`, `clear` | `nil` | 0 |
| `h[k] = v` | `v` if `j == k`, else what it held | one more if `k` was absent |
| `h.delete(k)` | `nil` if `j == k`, else what it held | one less if `k` was there |
| a loop or a call that may change `h` | an unknown value | unknown |

- **Keys** must compare as the prover compares: integers, `Bool`, enums and `String`. A class as a key runs its own `hash` and `==`, so it stays `not covered`.
- **Order** is the map's own. A clause about what `each` visits needs a `maintains` that holds in any order.
- **An ordered `Hash` of our own**, left open in [hash-design.md](hash-design.md) as 4(b), would keep an `Array` of entries beside a `Map` from key to index. Its `each` is then a loop over an array, which the prover follows. It is worth doing for Crystal's order; provability alone does not need it.

## Floats

Five claims put to z3 4.8.12, over every `Float64`:

| Claim | Answer | Time |
|---|---|---|
| `x >= 0 && y >= 0` gives `x + y >= 0` | proved | 0.1 s |
| `x >= 0` gives `x / 2 <= x` | proved | 0.1 s |
| `x <= y` gives `x <= (x + y) / 2` | false: the sum overflows | 0.4 s |
| `x.max(0) <= x` | false: `x` may be negative | 0.02 s |
| `0 <= x <= 1` and `y >= 0` gives `x * y <= y` | no answer | over 15 s |

So comparisons, sums and division by a constant are within reach, and a product of two unknowns is not. That is SPARK's experience too. An `unknown` stays a check that runs.

`NaN` will surprise people: `guarantees result == a` on a method that returns `a` is false when `a` is `NaN`. The counterexample must say so.

## Order of work

1. `min`, `max`, `abs`, `Bool`'s `^`, `String`'s `<`, and shifts and masks by a constant. All S, all common.
2. `Hash`, then `Set`.
3. Floats: comparison and arithmetic, then conversions.
4. `any?`, `max?`, `min?` and ranges in variables.
5. Objects' own `==`, and methods with arguments.
6. Totals over arrays, arrays of arrays, type parameters. Each needs a design note.

Each step adds its type to the random programs of the hunt, which tests the rules against the real thing. A model is not finished until the hunt has used it.

## Exercises that would use them

The exercises so far use neither floats nor, in a clause, hashes, so they could not show these gaps. Three that would:

- **Inventory**: a `Hash(String, Int32)` of stock. `take` never leaves a count below zero, and leaves the other items alone.
- **Running average**: readings as `Float64`. The average lies between the smallest and the largest.
- **Word index**: a `Hash(String, Array(USize))`. Each word maps to lines that exist.
