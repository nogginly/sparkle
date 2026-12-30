# Limits

What Sparkle does not do, and what to write instead.

## Not supported

| Not supported | Instead |
|---|---|
| `break` in a block whose `yield` value is used, as in `map { \|x\| break … }` | Use `each` with a local, or `find`/`any?`; see [blocks](blocks.md) |
| Macros: `record`, `getter!`, `property!`, and any macro of your own. (`getter`, `setter`, `property` and the `?` forms are built in.) | Write the methods |
| Symbol literals | Use strings or an `enum` |
| `puts "x"`: a call with arguments and no parentheses | `env.out <~ print("x")` |
| FFI | none |
| In a generic type, a `def ref` with a contract that returns `this->T` | `def ref pop : T` when `T : val` or `T : share`; `def ref pop : box->T`, which the caller can only read, when `T : read` |
| Qualified names: `Geometry::Point`, `use g = "geometry"` | Keep type names distinct across your files and the libraries you require |
| `let` and `embed` fields | `@name : Type` |
| Generic methods | Make the type generic, or write one method per type |
| Reopening a type | Declare it once |
| Methods, flags or a base type inside an `enum` | Put the methods on a `primitive` |
| `unreachable` in a block passed as a value whose result is used | Call a method that has the `unreachable` |
| `<` on two tuples (a tuple as a `sort_by` key is fine) | Compare the items: `a[0] < b[0]` |
| Destructuring: `(a, b) = pair` | Read `pair[0]` and `pair[1]` |
| Contract clauses on a method that yields or a `tag` method; `maintains` in a trait, interface or primitive | Check in the callers, or in a method that does not yield |

## Arithmetic

| Gap | Instead |
|---|---|
| Overflow and division by zero stop the program; there is no `OverflowError` to `rescue` | To report it, use `addc`, `subc`, `mulc` or `divc`, which say whether the result fitted (see [checked arithmetic](types.md#checked-arithmetic)). `&+ &- &*` wrap, which gives a wrong number and no error |
| A float within rounding of the largest `Int64` or `UInt64` converts without failing | Compare against the range before converting |

## Typeless translation

Sparkle translates before it knows types. These follow, each with its way out.

| Gap | Instead |
|---|---|
| `x = 0` is an `Int32`, so it will not compare with a `USize` | `x : USize = 0` |
| `'a'` has no type of its own | `c : UInt8 = 'a'` |
| `a << b` is a shift when the left side is an integer literal or has an integer type, and a push otherwise; a left side whose type cannot be found is pushed to | Write `a.shl(b)` for a shift |
| Ranges and `times` count in `USize` | Convert: `i.u32` |
| `x.name` is a field read unless the type has a method `name`; a chain `a.b.c` costs one type-check round per bare link | Parentheses force a call: `x.name()` |
| A bare `x.name` is decided once per place in the code, so generic code used with two types cannot read a field for one and call a method for the other | Write `x.name()` or `x.@name` |
| A named argument is matched to a renamed parameter by method name only: if two types define `f` and only one renames its parameter `x`, `f(x: 1)` is wrong for the other | Use distinct parameter names |
| `x.@name` reads the enclosing type's own field when it has an `@name`, so a type with `@out` cannot read `env.@out` | Write `env.out` |

## Assignment

| Gap | Instead |
|---|---|
| An index, setter or field write cannot be used as a value: `y = (a[0] = 1)` | Assign on one line, read on the next |
| `x = (y = consume z)` fails for an `iso` `z`: reading the assignment aliases it | `y = consume z`, then `consume y` |
| A parameter cannot be assigned: `n += 1` in `def f(n : Int32)` | A local of another name: `left = n` |
| A variable first assigned inside an `if` or a loop exists only there | Assign it before the block |

## Nil and printing

| Gap | Instead |
|---|---|
| A quote or backslash inside a `String` element is not escaped when printed: `["a\"b"]` prints as `["a"b"]` | none |
| Assigning a narrowed local ends its narrowing: after `if x` and `x = 10`, `x` is still optional | Write a new name: `y = 10` |
| `if @field` does not narrow: a call could change the field | `if v = @field`, then use `v` |
| An `iso` or `trn` optional does not narrow | `consume` it into a `val` or `ref` first |

## Order of evaluation

Sparkle evaluates left to right, as Crystal does: the receiver, then the arguments in order. One exception:

| Gap | Instead |
|---|---|
| A field receiver is read after the arguments: in `@items.push(swap_items)`, if `swap_items` reassigns `@items`, the new array gets the push | Read the field into a local first: `items = @items` |

## Syntax

| Gap | Instead |
|---|---|
| In a `case`, a name in a tuple pattern `{a, b}` compares against existing values | Bind with types: `{a : String, b : UInt32}` |
| A continuation line inside `(…)` may not start with an operator | End the line before with the operator |
| A keyword cannot name a method: `def next`, `on end` (Crystal allows it) | Choose another name: `def following` |
| `def pop` and `def pop!` both become `pop`; `def empty?` and `def is_empty` both become `is_empty` | Do not define both |
