# Step 1 specification: the Sparkle → Pony translator

Step 1 is a front end for an unmodified `ponyc`. It parses Sparkle (`.spk`), lowers it to the AST `ponyc`'s parser would build from the equivalent Pony, and compiles that in-process. Each rule below is written as Sparkle beside that equivalent Pony; the rule specs (`spec/rules_spec.cr`) check that the lowered tree equals `ponyc`'s parse of it. The translator has **no type information**: every rule is decided from syntax alone, except whether a bare `x.name` is a field or a method, which the compiler settles. Where that forces a compromise, the rule is marked *(typeless)*.

```mermaid
flowchart LR
    A[".spk source"] --> B["Lexer"] --> C["Parser<br/>(AST with line + column)"] --> D["Lowerer"]
    D --> E["ponyc AST<br/>(nodes at .spk positions)"]
    E --> G["libponyc (unmodified, linked in)"]
    G --> H["Diagnostics rewriter"]
    H --> I["Errors in Sparkle terms"]
```

## 1. Lexical rules

- Comments run from `#` to end of line and are dropped; `sparkle format` reads them from a list of their own. A line that starts with `//` is an error that says comments start with `#`.
- Declarations from other languages are errors that name Sparkle's form: `var x = 1` and `let x = 1` (a first assignment declares a local), `const X = 1` or `X = 1` outside a type (a constant belongs to a type), `private def` (a name starting with `_`), and `State.Idle` (`State::Idle`). `var`, `let` and `const` stay ordinary names. So are `for x in xs` (`xs.each do |x| … end`), a tuple type `(A, B)` (`{A, B}`) and a tuple `(a, b)` (`{a, b}`); `for` stays an ordinary name too.
- A newline ends a statement, except: after a binary operator (a ternary's `?` too, which has a space before it, as the one in `Int32?` does not), a comma, `.`, or an opening `(`/`[`/`{`; inside `(`…`)` and `[`…`]`; and when the next non-blank line starts with `.` (a method chain).
- Identifiers: `[a-z_][A-Za-z0-9_]*`, optionally ending in `?` or `!` when that character follows immediately and is not itself followed by `=` (so `a != b` still lexes as `!=`). Constants: `[A-Z][A-Za-z0-9_]*` (never take a `?`/`!` suffix into the name).
- Instance variables: `@name`.
- Numbers: decimal, `0x`, `0b`, `_` separators, floats. A Crystal suffix (`1_u64`, `2.5_f32`, `7u8`) becomes a Pony conversion (`U64(1)`, `F32(2.5)`). `_usize` and `_isize` are suffixes too, which Crystal has not, as sizes and indexes are `USize`.
- Strings: `"…"` with Pony-compatible escapes and `#{expr}` interpolation (nested braces and strings allowed inside). Chars: `'a'`.
- Capability words (`iso trn ref val box tag`, and the generic capability sets `read send share alias any`) are **contextual**: keywords only in type position, right after `def`, right after a type-declaration keyword, and right after `recover`. Everywhere else they are ordinary identifiers. Pony still reserves them, so a variable or parameter named `val` becomes `val'`.
- Every other keyword is reserved: `on = 1` or a parameter named `actor` is an error, "`on` is a keyword and cannot be a name".

## 2. Declarations

| Sparkle | Pony |
|---|---|
| `require "collections"` | `use "collections"` |
| `class Foo … end` (also `actor`, `struct`, `primitive`, `trait`, `interface`) | same keyword |
| `class val Point` | `class val Point` |
| `class Box(A)` / `class Box(A : val)` / `class Box(A : val Stringable)` | `class Box[A]` / `class Box[A: Any val]` / `class Box[A: Stringable val]` |
| `include Comparable(Foo)` inside a body (repeatable) | `is Comparable[Foo]` (several: `is (A & B)`) |
| `alias Name = Type` | `type Name is Type` |
| `@n : UInt64 = 0` in a body | `var _n: U64 = 0` |
| `def name(a : A, b : B = 1) : R … end` | `fun name(a: A, b: B = 1): R => …` |
| `def ref push(x : A)` | `fun ref push(x: A)` |
| `def self.new(env : Env)` | `new create(env: Env)`; Crystal's `def initialize(…)` is an error that names `def self.new(…)` |
| `def iso self.new` | `new iso create()` |
| `def self.make(a : A) : R`, a class method | `fun make(a: A): R` in a primitive of its own; see *Class methods* |
| `on name(a : A) … end` (actors) | `be name(a: A) => …` |
| `abstract def name : R` (no body, no `end`) | `fun name(): R` |
| `NAME = value` in a type's body, a constant, its name in capitals | `fun const_name(): T => value` in a primitive of its own, `SpkConstFoo`, so that classes and actors can have constants too. `T` is the literal's type, as a first assignment's would be: `Int32`, `Float64`, `String`, `Bool`, or a suffix's. A value that is not a literal is an error for now |
| `NAME : T = value` | as above, with `T` as declared, as in Crystal 1.22: the literal takes that type, so `LIMIT : USize = 5` is a `USize`. A literal that does not fit `T` is an error |
| `Foo::NAME`, and `NAME` inside `Foo` | `SpkConstFoo.const_name()`. `Foo::Red`, not in capitals, is an enum member, as is any member an enum lists; another name in capitals is a constant |
| `abstract on name(args)` in an interface or trait | `be name(args)` with no body: a message handler that every actor of the type has |
| `def first! : A` | `fun first(): A ?` |
| `def empty? : Bool` | `fun is_empty(): Bool` |
| `def name=(v : A)` | `fun ref set_name(v: A)` |
| `def +(o : T) : T` | `fun add(o: T): T` |

A method's body goes on its own lines, ending with `end`, as in Crystal; `def area : Float64 = expr` is an error. `def self.new` is the only constructor, and returns the new object, so it cannot declare a return type.

### Class methods

A `def self.name` other than `new` is a class method, as in Crystal: `Foo.name(…)` calls it, and no object is involved. Pony has no such methods, so `ClassMethods`, a pass over the parsed package, moves those of `Foo` into a primitive that follows it.

```crystal
class Stack(T : val)
  def self.single(x : T) : Stack(T)
    s = new
    s.push(x)
    s
  end
end
```

```pony
primitive SpkSelfStack[T: Any val]
  fun single(x: T): Stack[T] =>
    var s = Stack[T].create()
    s.push(x)
    s
```

- **Calls.** `Stack(Int32).single(7)` is `SpkSelfStack[I32].single(7)`. Only a name the type declares as a class method is redirected, so a Pony type's named constructor, `String.from_utf32(c)`, is called as before. Class methods of a required package are found too. Messages, reports and contract failures show the type's own name.
- **Inside one**, `new(…)` is the type's constructor, `other(…)` another class method, and `NAME` the type's constant. Clauses and blocks work as in any method.
- **There is no object**, so these are errors that say so: `@x`, a capability (`def iso self.make`), `on self.name` and `abstract def self.name`. So is `p.@x` for a field of the type, which Pony lets only the object's own methods read.
- **An instance method** calls one through the type, `Foo.name(…)`; a bare `name(…)` is an error that says so.
- **On any type.** A `module`, a reopened Pony type, a trait and an actor can have them. In a `primitive`, whose methods are called on the type already, `def self.name` is `def name`.

### Accessors

`getter`, `setter` and `property` in a type's body declare a field and the methods that read or write it, as Crystal's macros do. They are built in, not macros, and the words are names everywhere else.

| Sparkle | Same as |
|---|---|
| `getter name : String` | `@name : String` and `def name : this->String`, whose body is `@name` |
| `getter count : Int32 = 0` | `@count : Int32 = 0` and `def count : this->Int32` |
| `getter? done : Bool` | `@done : Bool` and `def done? : this->Bool` |
| `setter name : String` | `@name : String` and `def name=(value : String)`, whose body is `@name = value` |
| `property name : String` | a `getter` and a `setter` |
| `property? done : Bool` | a `getter?` and a `setter` |
| `getter name`, `setter name` | the accessor alone, for a field `@name : T` declared above it |
| `getter x : Int32, y : Int32` | one declaration per name |

- The getter returns `this->T`: the caller gets the field with the access it has to the object, so a getter on a field holding a `ref` object compiles in a `def` without `ref`.
- `setter` and `property` in a `class val` are an error: its fields cannot change.
- An accessor with no type, `getter name`, needs the field to be declared above it, and is an error otherwise. A field may be declared again with the same type, as `@a : T` and `getter a : T`, in either order, and is one field, as in Crystal; a second declaration with another type, or with a second value, is an error.
- `getter!` and `property!` are not supported: in Sparkle a `!` means a method can fail.

### Enums

```crystal
enum Colour
  Red
  Green = 5
  Blue
end
```

becomes one `primitive` per member, named after the enum, and a union type:

```pony
primitive ColourRed
  fun value(): I32 => 0
  fun string(): String iso^ => "Red".clone()
  fun eq(that: Colour): Bool => that is this
  fun ne(that: Colour): Bool => not (that is this)
  fun is_red(): Bool => true
  fun is_green(): Bool => false
  fun is_blue(): Bool => false

primitive ColourGreen
  …                                  // value 5

primitive ColourBlue
  …                                  // value 6

type Colour is (ColourRed | ColourGreen | ColourBlue)
```

- A member is a constant on its own line, optionally `= n` with an integer literal (which may be negative). Values start at 0 and each unvalued member is one more than the previous. `value` is always `Int32`.
- `string` gives the member's name, so `"#{c}"` prints `Green` and a member is `Stringable`. `eq` and `ne` make `==` and `!=` work.
- Each member has a **predicate per member of its enum**, as in Crystal: `c.green?` is true only for `Colour::Green`. The predicate's name is the member's in snake case (`DarkGreen` gives `dark_green?`), and like every `?` method it becomes `is_…` in Pony.
- An enum needs at least one member, and member names must be distinct. Methods, flags (`@[Flags]`) and a base type (`enum Colour : UInt8`) are not supported: anything but a member in the body is a parse error.

Operator method names: `+ add`, `- sub`, `* mul`, `/ div`, `% rem`, `== eq`, `!= ne`, `< lt`, `<= le`, `> gt`, `>= ge`, `<< push`, `>> shr`, `[] apply`, `[]! apply … ?`, `[]= update`.

A field needs a type (`@n = 0` alone is a parse error). `def []=`, `def <<` and `def name=` default to `fun ref` when no capability is written.

Pony requires fields before methods, so a type's fields come first, then its methods in source order. An empty body is `None`.

A `class` or `struct` with no `def self.new` and every field initialised gets an explicit `new create() => None`. Without it Pony infers an `iso` constructor, and `x = Foo.new` could not be passed as a `ref`.

Instance variables map to **private** Pony fields (`@n` → `_n`). This gives Crystal's rule that fields are private, and lets a field and a method share a name (`@count` and `def count`), which Pony otherwise forbids. A field whose Pony name is a method's, as `@listener` beside the `_listener` that Pony's `TCPListenerActor` requires, is primed: `_listener'`.

### Files and libraries

A program is the file it is built from and every file that one reaches by `require`, as in Crystal. No file joins it for being in the same directory.

| Sparkle | Meaning |
|---|---|
| `require "./stack"`, `require "../src/stack"` | the file `stack.spk`, relative to the file's own directory, else `stack/stack.spk` |
| `require "./shapes/*"` | every `.spk` file in `shapes/`, sorted |
| `require "./shapes/**"` | the same, and those in directories below it |
| `require "json"` | the Sparkle library's package `json` if it has one, else Pony's; an error if neither has one |
| `use "collections"` | an error: "`use` is written `require` in Sparkle" |

- **One namespace.** A program's own files share their names, `_` methods included, wherever they are. A file is read once however often it is required, so files may require each other, and a wildcard may match its own file. They are lowered into one Pony package.
- **A library is required for the whole program.** `require "random"` in one file brings `Rand` into every file, as in Crystal; Pony's `use` is per file, so each file is lowered with the `use`s of all.
- **A directory given to the CLI** means its `main.spk`: `sparkle run app` is `sparkle run app/main.spk`. With no such file it is an error.
- **Library packages.** A package of the library is a directory, with every `.spk` file directly in it. Each becomes an in-memory Pony package of its own, registered under a key, `spk_<directory name>` (numbered if two share a name), and the lowered `use` names that key. Its public names come into scope unqualified; a name starting with `_` is private to it. Packages are type-checked with the program, in one compiler session, and compiled into one binary. Library packages that require each other are an error, which names the cycle.
- **Reopening a Pony type** in several files is allowed, as each adds inline-only methods. Class methods go to a primitive per file, `SpkSelfString`, then `Spk2SelfString`; defining one twice in the program is an error.
- **Errors** are at the `require`, when a path matches no file: "can't find file "./stack"", with the wildcard to write when it names a directory. Errors inside a required file are reported at that file. A type that is not found, and that a file nearby declares, gets a note with the `require` that is missing; nearby is the directory of any of the program's files, and the directories in it.
- **The library** is the directory named by `$SPARKLE_LIB`, else `share/sparkle/stdlib` beside an installed `bin/sparkle`, else `stdlib/` found upward from the executable or the working directory. Its package `prelude`, if present, is required by every package outside the prelude's own requirements, without a `require`.
- **Reserved names.** An identifier starting with `spk_`, a local, method, field or parameter, is an error: Sparkle generates such names (`spk_view`, `spk_r1`, `spk_yf_items`).

## 3. Types

| Sparkle | Pony |
|---|---|
| `Int8 … Int128`, `UInt8 … UInt128` | `I8 … I128`, `U8 … U128` |
| `Float32`, `Float64` | `F32`, `F64` |
| `Nil` | `None` |
| `Array(String)` | `Array[String]` |
| `val String` | `String val` |
| `iso^ String` (ephemeral), `A!` (alias) | `String iso^`, `A!` |
| `String?` / `val String?` | `(String \| None)` / `(String val \| None)` |
| `A \| B`, `A & B` | `(A \| B)`, `(A & B)` |
| `{A, B}` | `(A, B)` |
| `this->A`, `box->A` | `this->A`, `box->A` |
| `Proc(A, B)` (last is the return type) / `val Proc(A, B)` | `{(A): B}` / `{(A): B} val` |
| a capability alone, e.g. `(A : val)` or `(A : send)` | `Any val`, `Any #send` |

All other type names pass through unchanged, so every Pony stdlib type is usable.

Type arguments are in parentheses, as in Crystal. Pony's brackets, `Array[Int32]` in a type or `Array[Int32].new` in code, are an error: "type arguments go in parentheses, as in Crystal: `Array(…)`, not `Array[…]`". In code, a constant indexed by type names is read as that mistake.

## 4. Expressions and statements

### Names, fields and calls

| Sparkle | Pony | Note |
|---|---|---|
| `x = 1` (first assignment in scope) | `var x = 1` | later assignments become `x = 2` |
| `x : UInt8 = 1` | `var x: U8 = 1` | |
| `x = (y = 5)`, `x = y = 5` | `var x = (var y: I32 = 5; y)` | an assignment used as a value gives the **new** value, as in Crystal; see below |
| `x = 0` / `x = 1.5` (first assignment, bare literal) | `var x: I32 = 0` / `var x: F64 = 1.5` | Crystal's literal defaults; Pony cannot infer them. See *Literal defaults* below |
| `state = State::Idle` / `all = [State::Idle]` (first assignment, from an enum's member) | `var state: State = StateIdle` / `var all: Array[State] = [StateIdle]` | the enum, as in Crystal; Pony would infer the one member's type, and refuse any other member later. A ternary of one enum's members counts too |
| `words = s.split(" ")` / `low = s.lower` (first assignment, from a call or `+`, whose value is `iso` or `trn`) | `var words: Array[String val] = …` / `var low: String = …` | the value is held with its type's own capability, as Crystal hands it over: Pony would infer `iso`, which cannot be read in place. The type comes from a type-check round, as narrowing's does. `x : iso T = …` keeps it `iso`; a value from `recover` or `consume` is not changed |
| `line = "n = #{n}"` / `lines = ["n = #{n}"]` (first assignment of text made when it runs, on every branch of an `if` or `?:`) | `var line: String = …` / `var lines = [as String: …]` | as above, and known without a round. `x : iso String = "…#{n}"` keeps it `iso` |
| a parameter or local named like a method of its type | given a prime: `payload'` | Pony forbids the clash; Crystal's `def self.new(payload)` beside `def payload` is idiomatic |
| `@n` | `_n` | |
| `self` | `this` | |
| `Colour::Green` | `ColourGreen` | an enum member; not checked against the enum *(typeless)*, so `ponyc` reports an unknown one |
| `x.size` (no arguments, parentheses or block) | `x.size` or `x.size()` | a **field read unless the type checker says `size` is a method**; `sparkle build` decides, see *Fields and methods* below |
| `x.@name` | `x._name` if `name` is an ivar of the enclosing type, otherwise `x.name` | explicit field read, never a call |
| `foo` (not a local or parameter) | `foo()` | call on `this` |
| `Foo.new(a)` / `Array(String).new` | `Foo.create(a)` / `Array[String].create()` | |
| `f(x: 1)` | `f(where x = 1)` | named arguments |
| `Message.new(payload: s)`, where some `def self.new(payload …)` in the package has its `payload` primed | `Message.create(where payload' = s)` | a named argument is primed when a Sparkle method of the same Pony name, anywhere in the package, primes that parameter *(typeless: matched by method name, not by receiver type)* |
| `a[i]` / `a[i]!` | `a(i)` / `a(i)?` | |
| `a[i] = v` / `a[i]! = v` | `a(i) = v` / `a(i)? = v` | `Array`'s update can fail, so it needs `a[i]! = v`; the error points at the line |
| `a.empty?`, `a.sort`, `a.sort_by { \|x\| key }` | from the prelude: `size == 0`; the elements in order, a stable merge sort comparing with `<`; a key that is a tuple is compared by the first item in which two differ, `{-count, word}` |
| `a.sort_in_place`, `a.sort_by_in_place { \|x\| key }` | from the prelude: the same order, written into `a`, with room for half the elements beside it, and for the keys. Both read `a` only by index, so `a` may be `iso`. Named as Pony's `reverse_in_place`, since `!` says that a call can fail |
| `a.select_in_place { \|x\| … }`, `a.reject_in_place { … }`, `a.map_in_place { … }` | from the prelude, by index too, so `a` may be `iso`. The first two ask the block about every element, noting a `Bool` for each, before they move any, so a block that fails leaves `a` as it was; `map_in_place` writes as it goes |
| `Math.sqrt(x)`, `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `atan2`, `exp`, `log`, `log2`, `log10`, `cbrt`, `hypot`; `Math::PI`, `Math::E` | from the prelude, on `Float64`: Pony's methods, `x.sqrt()` and so on; the constants as above |
| `a.shift?`, `a.pop?` | `try a.shift()? else None end` | from the prelude: the first or last element, removed, or `nil` when empty; `shift!` and `pop!` are Pony's partial `shift` and `pop` |
| `a.last?` | the prelude's `last?` | the last element, or `nil` when empty |
| `s.empty?`, on a `String` | `s.size() == 0` | from the prelude |
| `x.name = v` | `x.set_name(v)` | |
| `x.first!` / `x.parse!(s)` | `x.first()?` / `x.parse(s)?` | `!` is Pony's partial-call `?` |
| `t[0]`, `t[1]`, `t` a tuple | `t._1`, `t._2` | a literal index; the tuple type comes from a round, or, in a copied block, from the method's block signature. A tuple pattern that narrows, as in `q = qs.first? \|\| {0, ""}`, captures the parts and puts them back together |
| `x.empty?` | `x.is_empty()` | a name ending in `?` is `is_` and the name; errors print it back as `empty?` |
| `x.as!(T)` | `(x as T)` | |
| `x.nil?` | `(x is None)` | narrows `x` in the branches it decides; see *Nil* below |
| `counter <~ add(3)` / `self <~ tick` | `counter.add(3)` / `this.tick()` | posts a message; see *Messages* below | |

### Nil

An optional, `T?`, is `(T | None)`. Pony narrows only in a `match`, so each narrowing below becomes a `match` whose pattern binds the value as a new local, `spk_n<k>_x`, and the reads of `x` in the narrowed region read that local instead (see [nil-design.md](nil-design.md)). The pattern needs `T` written out; a type-check round gives it, as it gives a receiver's type for `yield`.

| Sparkle | Pony | Narrowed |
|---|---|---|
| `if x … else … end` | `match x \| let x1: T => … else … end` | `x` in the first branch |
| `if a && b && a > b` | `match (a, b) \| (let a1: Ta, let b1: Tb) if a1 > b1 => …` | `a` and `b`, guard included |
| `if x.nil? … else … end`, `unless x` with `else` | the branches swapped | `x` in the `else` branch |
| `unless x.nil? … end` | as `if x`; only the test when `x` is not a local, as `unless t[0].nil?` | `x` in the branch |
| `if v = expr` | `match expr \| let v: T => …` | `v`, which exists only in the branch, as any local first assigned in one |
| `while v = expr`, `while x` | `while true do match expr \| let v: T => … else break end end` | `v` or `x` in the body, each turn |
| `while x && c` | `while true do match x \| let x1: T if c1 => … else break end end` | `x` in `c` and in the body, each turn; as `if`, any `v = expr` terms first |
| `return unless x`, then more statements | `match x \| let x1: T => <the rest> else return end` | `x` in the rest of the block; also for `next`, `break` and `raise`, and for `if x.nil?` with a body that ends in one |
| `x && c`, as a value | `match x \| let x1: T => c else None end`, or `else false` when `c` is a `Bool` | `x` in `c` |
| `x.nil? \|\| c`, as a value | `match x \| let x1: T => c else true end` | `x` in `c` |
| `!x.nil? \|\| c`, as a value | `(x isnt None) or c`, a `Bool` and never the value of `x` | |
| `x \|\| d`, `x` optional | `match x \| let x1: T => x1 else d end` | the value is `T` when `d` is a `T`, or when `d` is `return`, `next`, `break` or `raise`, as in `job = queue.shift? \|\| return`. `x` may be any optional: a local, a call (an inlined one included), a field or `h[k]?`; it is evaluated once |
| `x.try { \|v\| e }`, `x.try(&.name)` | `match x \| let v: T => e else None end` | `v` in the block |
| `"#{x}"`, `x.string`, `x` optional | `match x \| let s: T => s else "nil" end` | `nil` prints `nil` |
| `x ? a : b` | as `if` | as `if` |

- **Conditions** take a `Bool` or an optional: an optional is true when it is not `nil`. Anything else is an error, `a condition needs a Bool or an optional, and n is Int64`, and so is a `Bool?`, whose `false` would read as present: compare it, `x == true`.
- **`||` in a condition** tests each side: `if x || n > 5` holds when `x` is not `nil` or `n > 5` does, as in Crystal. This is so for each `||` that only decides whether a condition holds: of an `if`, `unless`, `while`, `until`, ternary or clause, and inside its `!`, `&&` and `||`. Elsewhere, as in `(x || 0) > 5`, `x || d` is the value of `x`, or else `d`.
- **Only locals and parameters narrow.** `if @v` tests the field and leaves it optional, as in Crystal, since a call in the branch could change it: write `if v = @v`. A call or a field read in a condition is tested for `nil`, not narrowed.
- **Guards with several tests.** `return unless a && b` narrows `a` and `b` in the statements after it, as `match (a, b)` with those statements in its branch; other terms, as in `return unless a && a > 0`, become the pattern's guard. `if a.nil? || b.nil?`, and any `||` chain with a `nil?` or a `!` term, is read as `unless !a.nil? && !b.nil?`: the same tests in the same order. In a guard, each `v = expr` that leads the chain becomes a statement before it, so that `return unless v = expr` leaves `v` narrowed. A local already narrowed may be tested again, and is true. While a condition's types are unknown, a local assigned in its branch from one of its subjects waits with them, so that `top = v` inside `if v` takes the narrowed type.
- **Assigning a narrowed local** ends its narrowing: reads after the assignment read the local itself, still optional. A loop, block or lambda inside the region that assigns it is not narrowed at all, since it may run again after the assignment. Crystal re-types the local; here an error from `ponyc` points at the read. Write a new name instead. A `while` whose own condition narrows the local is different: the condition matches it afresh each turn, so `while current && current.value < v` … `current = current.following` narrows `current` in the body up to the assignment, including in its value.
- **Order.** A `v = expr` term in an `&&` chain must come before the other terms, so that matching the subjects first keeps left-to-right order. Pony cannot read `v` in the rest of the chain, where it may not be assigned, so the leading terms of an `if` become statements before it: `if (v = a) && v > 0` is `v = a`, then `if v && v > 0`. A `while` whose chain starts with one becomes `while true` around that `if`, whose `else` is `break`; its `maintains` is checked at each test of `true`, as for a narrowed `while`. A `v = expr` term after another term, when a later term reads `v`, is an error: "to narrow `v`, put `v = …` first in the `&&` chain, or test the terms before it in an `if` around this one". One that no later term reads is tested, not narrowed.
- **`unless` with an `&&` chain** narrows as `if` does, in its `else` branch, where the chain holds. With no `else`, the chain is tested the same way and nothing runs where it holds, so `unless x && x > 6` reads `x` narrowed in `x > 6`.
- **`x && c` as a value** is `c`, or `nil` when `x` is `nil`, as in Crystal; but when `c` is a `Bool`, the value is a `Bool` too, `false` when `x` is `nil`. A round gives the type of `c`. A condition on a union that has `Bool` and other types besides `Nil`, as `(Bool | Int64)?`, is an error, as its `false` would read as present.
- **`(v = b) && c` as a value** assigns `v`, then is `v && c`: `(v; …)` in parentheses, with the `match` above inside. After other parts, as in `a && (v = b) && c`, the assignment is made only when they hold, `a && (v = b; v && c)`, as in Crystal. The `v = expr` terms that lead an `if` are handled as in *Order*. `(v = b) || d` and `!(v = b)` assign `v` too, to a local declared before or a field.
- **Jumps as values.** `return`, `next` and `break` with no value end at a closing bracket or a comma, so `(h[k]? || return)` is a jump inside parentheses. `x.try { … } || d` narrows the `try`'s value as any optional.
- **A default for a number.** `a[i]? || d` and `h[k]? || d`, on an `Array` or a `Hash` whose elements are numbers or tuples, are lowered as `a[i]! rescue d`, `try a(i)? else d end`: the same value, without making a `T?`, for which Pony allocates. The receiver's type comes from a round. Elements that may be `nil` themselves keep the `match`, as a stored `nil` also gives `d`.
- **Chains.** `a[i]? || b || c` is grouped from the right, `a[i]? || (b || c)`, which is the same value.
- **Type parameters.** An optional of a type parameter that may stand for an optional, `A | Nil` with `A` unconstrained, is not narrowed or printed, as a stored `nil` would pass for a value. It is an error that says to use the form that fails, `a[i]! rescue d`.
- **Rounds.** A narrowing waits for its subject's type. Until it is known, the subject is lowered inside a sequence at a position of its own, column 900000 up, whose type the round reports; the condition is left as written meanwhile. A subject that is itself narrowed, or copied out of a yielding method, waits one more round. A local assigned from a call to a yielding method waits until the call is copied: until then a round types the call by the method's declared return type, but a `break` in its block can also make it `nil`. A subject never typed is left as written, and `ponyc` reports it.
- **Printing floats.** `"#{x}"`, `x.string` and a collection's elements print a `Float64` or `Float32` as Crystal does: the shortest decimal that reads back as the same number, with a point (`0.1`, `1.0`, `502579.5`), and with an exponent from 1e15 up and below 0.0001 (`1.0e+16`). Pony's own `string` keeps six digits. The value goes to the prelude's `SpkFloat.f64` or `.f32`, once a round has given its type. At a few powers of two one more digit is printed than Crystal prints. Not covered: a float printed where its type is a type parameter or a union with other numbers, which prints as Pony's.
- **Comparing optionals.** `==` and `!=` work with an optional on either side or both: two `nil`s are equal, and a `nil` and a value are not.
- **Comparing collections.** `==` and `!=` compare two `Array`s, two `Hash`es or two tuples by value, as Crystal does; Pony has no `eq` on them. Arrays are equal when they have one size and equal elements in order; hashes when they have one size and each key of one has an equal value in the other; tuples when their members are equal. Elements are compared by these same rules, so `[[1], nil] == [[1], nil]` is `true`, and a class of the program needs a `==` of its own. The comparison becomes a sequence that binds each side once and stops at the first difference; `is` still compares identity. A class of the program that defines `==` and not `!=` gets `x != y` as `!(x == y)`. `prove` reports a clause that compares two arrays, objects or other values with contents as `not covered`: the contents may change after they were equal.
  - A literal on one side takes the other's type: `xs == [1, 2]` and `h == {"a" => 1}` work for an `Array(Int64)` and a `Hash(String, Int64)`, and so does an empty `[]`.
  - Two kinds that can never be equal are an error, as `==` between two number types is: "`Array(Int64)` and `Int32` are never equal".
  - `case xs when [1, 2]` still matches with Pony's `eq`, and is an error.
- **Printing collections.** `"#{x}"` and `x.string` show an `Array`, a `Hash` and a tuple as Crystal does: `[1, 2]`, `["a", "b"]`, `[1, nil]`, `[[1], [2, 3]]`, `{"a" => 1}`, `{1, "x"}`, `[]`, `{}`. Each element is shown the same way, a `String` element in quotes. The part becomes a sequence that binds the value once and builds the text with `each_with_index`; its type comes from the round, as for nil. Not yet: escaping a quote or backslash inside a quoted element (Crystal shows `["q\"t"]`).
- **Not narrowed:** an `iso` or `trn` optional (matching aliases it; `consume` it first), and narrowing by type (`is_a?`): use `case x when s : String`.

### Messages

A caller **calls a method** and waits for its reply, or **posts a message** and goes on at once, trusting the actor's handler to process it and expecting nothing back. `on` declares a message handler; `<~` posts the message. Both lower to Pony's behaviour (`be`) and an ordinary call.

```crystal
actor Counter
  @count : Int32 = 0

  on add(n : Int32)
    @count += n
    self <~ report
  end

  on report
  end
end

counter <~ add(3)
env.out <~ print("added")
```

- **Required both ways.** A message, the standard library's included (`env.out <~ print(s)`), must be posted with `<~`, and `<~` must reach a message handler. Either mistake is an error at the call: "`add` is a message: post it with `<~`", or "`<~` posts a message, and `size` is a method: call it with `.`".
- **A target is required.** A message to the actor itself is posted with `self <~ name`; there is no bare form. It is handled after the current message, not in place.
- **The right side** is a method name with its arguments, in parentheses or none; a block is not allowed. `<~` binds like `.`, so `a.b <~ c(1)` posts `c` to `a.b`.
- **How it is checked** *(typeless)*: after ponyc's expression pass, a call whose callee is a behaviour reference (`beref`) reaches a message handler. The type-checking rounds that tell fields from methods record them; after the last round, each is compared with the calls written with `<~`.
- **Lexing.** `<~` is one token, so Crystal's `a <~b`, meaning `a < ~b`, must be written with a space.
- `be` is not Sparkle: it is an error that says to write `on`.

### Order of evaluation

Sparkle evaluates left to right, as Crystal does: a receiver, then its arguments in order. Pony evaluates a method call's arguments first and its receiver last (only operators on numbers, which it compiles inline, go left to right), so the lowering binds the receiver first when the order could show:

| Sparkle | Pony |
|---|---|
| `log.add("a").add(log.word("b"))` | `(let spk_r1 = log.add("a"); (consume spk_r1).add(log.word("b")))` |
| `make() + make()` | `(let spk_r2 = make(); (consume spk_r2) + make())` |
| `log.add(log.word("b"))` | unchanged: a local receiver cannot change |

- **When.** The receiver is bound when it may change, and some argument may have an effect. It may change unless it is a literal, `self`, a type, an enum member, a local, a field (see *Known semantic gaps*) or a bare `x.name` that the type checker found to be a field. An argument may have an effect if it holds a call, an index, an assignment, a `yield` or a `raise`; a block's body runs later, so a block has none.
- **Which calls.** Method calls, indexing, operators (`+`, `==`, … on any type; `&&` and `||` are always left to right), `<<`, setters and index assignment. String interpolation has its own lowering (see *Literals*).
- **Types.** `consume` gives the bound value back with the type the receiver had, so an `iso` result stays `iso^`. The `let` costs nothing after optimisation. In a `while` condition, where Pony forbids `consume`, the value is read without it; an `iso` receiver there is an error from `ponyc`.

### Fields and methods

In Crystal `x.name` with no parentheses is a method call, but Pony types also have public fields, such as `env.out`. A bare `x.name` is therefore a field read when `x`'s type has a field `name`, and a call otherwise. The translator has no types, so `sparkle build` asks the compiler:

```mermaid
flowchart TD
    E["Lower every bare x.name<br/>as a field read"] --> C["Type-check only"]
    C --> Q{{"New 'can't reference a method<br/>without calling it' at a bare x.name?"}}
    Q -- yes --> M["Lower those as calls"]
    M --> C
    Q -- no --> B["Compile"]
```

An index on one, `x.name[i]`, is lowered as `(x.name)(i)`, since `x.name(i)` would pass `i` to a method `name`.

| Sparkle | Pony that is compiled | Rounds of type checking |
|---|---|---|
| `env.out <~ print("hi")` | `env.out.print("hi")` | 1 |
| `xs.size` | `xs.size()` | 2 |
| `env.args.size.string` | `env.args.size().string()` | 3 |

- **Bare** means a call with a receiver, no arguments, no parentheses and no block, whose name does not end in `!` or `?`, and which is not an assignment target. A receiver that is a type (`Foo.new`, `Array(String).new`, `Foo.bar`) is always a call, because Pony types have no fields.
- A position is reported against the Sparkle name after the dot, so one round settles every bare name whose receiver's type is known; a chain settles one link per round.
- The default is a field because the reverse cannot work: calling a field means calling `apply()` on its value, which either fails with an unrelated error or compiles with a different meaning.
- `x.@name` still reads a field and is never a call. `env.@out` keeps working; `env.out` is the ordinary spelling.
- `sparkle translate` prints the lowered tree, after the type checker settled which bare `x.name`s are calls. The examples' `expected.ast` files hold that tree.

### Assignment as a value

Pony's assignment evaluates to the old value; Sparkle's, like Crystal's, to the new one. An assignment is a **statement** when its value is discarded: a statement that is not the last of its block, the last of a block whose value is unused (a loop body, a block passed as a lambda, a `be`, a constructor, a method with no return type or `Nil`, an `if` used as a statement), or the body of a modifier `if`/`unless` used as a statement. A statement is lowered as written. Anywhere else the assignment is a **value**, and the target is read back:

| Sparkle | Pony |
|---|---|
| `y = 5` (statement) | `y = 5` |
| `x = (y = 5)` | `var x = (y = 5; y)` |
| `@n += 1` as the body of `def ref incr : UInt64` | `fun ref incr(): U64 => (_n = _n + 1; _n)` |
| `while (n -= 1) > 0` | `while (n = n - 1; n) > 0 do` |

Only a local or `@field` target can be used as a value. An index (`a[i] = v`), setter (`x.name = v`) or field write (`x.@name = v`) used as a value is a translation error.

### Multiple assignment

As in Crystal, a statement may assign several targets at once. Every value on the right is evaluated, left to right, before any target is assigned, so `a, b = b, a` swaps. A single value on the right is taken apart by index, `[0]`, `[1]` and so on, as Crystal does for a tuple or an array.

| Sparkle | Pony |
|---|---|
| `a, b = 1, 2` | `var spk_d1_1 = 1; var spk_d1_2 = 2; var a = consume spk_d1_1; var b = consume spk_d1_2` |
| `a, b = b, a` | `var spk_d2_1 = b; var spk_d2_2 = a; a = consume spk_d2_1; b = consume spk_d2_2` |
| `q, r = divmod(7, 2)` | `var spk_d3 = divmod(7, 2); var q = spk_d3._1; var r = spk_d3._2` |
| `@x, @y = x, y` | `var spk_d4_1 = x; var spk_d4_2 = y; _x = consume spk_d4_1; _y = consume spk_d4_2` |

- A target is anything a single assignment takes: a local, `@field`, `a[i]`, `x.name` or `x.@name`. A new local is declared as by `=`; there is no type annotation on a target.
- With several values, their count must match the targets'. A splat (`a, *b = …`) is not supported.
- With one value, each target reads `value[k]`, so a tuple gives `_1`, `_2` (see *Names, fields and calls*), and an `Array` its elements, raising if one is missing.
- A multiple assignment is a statement. Its value cannot be used; Crystal's, the right-hand side, is a translation error to use.

### Operators

Pony has no operator precedence, so every nested binary expression is grouped, as if parenthesised, using Crystal's precedence.

| Sparkle | Pony |
|---|---|
| `&&`, `\|\|`, `!x` | `and`, `or`, `not x` |
| `+ - * / % == != < <= > >=`, `>>`, `is`, `isnt` | unchanged |
| `a & b`, `a \| b`, `a ^ b` | `a and b`, `a or b`, `a xor b`: bitwise on integers. Crystal's precedence: `<< >>`, then `&`, then `\| ^`, all above comparisons, so `a & b == 0` is `(a & b) == 0` |
| `x == v`, `x != v`, `x` optional | a `match`: `v` compared with the value, `false` for `==` (`true` for `!=`) when `x` is nil; `3 == x` is turned around. See *Nil*, also for `Array`, `Hash` and tuples |
| `x == nil`, `x != nil`, `nil` on either side | read as `x.nil?` and `!x.nil?`, `x is None` and `not (x is None)`, and so they narrow `x` as those do, which Crystal leaves to `nil?` |
| `a << b` | `a.shl(b)` when `a` is an integer, by its type from a round, as narrowing reads a subject's, or a bare integer literal; otherwise `a.push(b)` |
| `a += b` (also `-= *= /= %=`) | `a = a + b`, checked on integers (see *Checked arithmetic*) |
| `a[k]! += b`, `x.n += b`, `k` or `x` with an effect | `(var spk_r1 = k(); a(spk_r1)? = a(spk_r1)? + b)`: each part of the place is computed once, before `b`. When `b` may have an effect, an index that reads a field is bound too |
| `c ? a : b` | `if c then a else b end` |
| `a...b` / `a..b` | `Range[USize].till(a, b)` / `Range[USize].through(a, b)`, adding `use "collections"` if missing *(typeless: the element type is fixed at `USize`)*. As in Crystal, a range whose end is below its start is empty, where Pony's counts down: unless `a` is 0, or both are literals in order, it is `(let spk_r1: USize = a; let spk_r2: USize = b; Range[USize].till(spk_r1, spk_r2, if spk_r2 < spk_r1 then 0 else 1 end))`, as a step of 0 is an empty range |

### Checked arithmetic

Integer arithmetic stops the program on overflow, as Crystal's does; Pony's own operators wrap. The `&` forms wrap, for hashes, checksums and random number generators that mean it.

| Sparkle, on integers | Pony | On failure |
|---|---|---|
| `a + b`, `a - b`, `a * b` | `_SpkContract.add[T](a, b, "main.spk:4:9")`, and `sub`, `mul` | `main.spk:4:9: arithmetic overflow` |
| `a / b`, `a % b` | `_SpkContract.div[T](…)`, `rem` | `…: division by zero`, or overflow for `T.min_value() / -1` |
| `-a` | `_SpkContract.neg[T](a, …)` | overflow for the minimum of a signed type, and for any non-zero unsigned |
| `a += b` (also `-= *= /= %=`) | `a = _SpkContract.add[T](a, b, …)` | as above |
| `a &+ b`, `a &- b`, `a &* b` | `a + b`, `a - b`, `a * b`: wrapping | none |
| `a &+= b` (also `&-= &*=`) | `a = a + b` | none |

- **Which operators.** `T` is the type of the whole expression, read from a type-check round, as narrowing reads a subject's. An integer type, `Int8` to `UInt128`, `ISize`, `USize`, `ILong`, `ULong`, gets the check; anything else, a `Float64`, a `String`, a type with its own `def +`, keeps the plain operator. A negative literal, `-1`, is a literal, not a negation, and one whose type is unsigned, as in `x : UInt8 = -1`, is an error, where Pony would wrap it to 255. The last round's types decide.
- **The helpers** are generic functions of `_SpkContract`, which a package that needs them gains as it gains `fail`. Each calls Pony's `addc`, `subc`, `mulc`, `divc` or `remc`, which return the result and an overflow flag, and calls `fail` when the flag is set. Division checks for zero first, so the message says which. Their type parameters are `_SpkT`, `_SpkS` and `_SpkD`, which Sparkle code cannot write, so a program's own types may be named `T`, `S` or `D`.
- **Stopping** prints the position and the cause to standard error and exits with status 1, as a broken contract does. It is not an error a `rescue` can catch, as Crystal's `OverflowError` is.
- **Builds.** The checks stay in every build, `--release` too: a wrapped integer is a wrong answer, not a slow one.
- **Not checked:** `<<` and `>>`, which drop bits as Crystal's do.

Conversions follow Crystal's names and are checked the same way; Pony's names are the wrapping form, as `&+` is for `+`.

| Sparkle, on a number `x` | Pony | On failure |
|---|---|---|
| `x.to_u8` (also `to_i8` … `to_i128`, `to_u16` … `to_u128`, `to_isize`, `to_usize`) | `_SpkContract.convert[S, U8](x, "main.spk:4:9")` | `main.spk:4:9: arithmetic overflow`, when the value does not fit |
| `x.to_i`, `x.to_u` | as `to_i32`, `to_u32` | as above |
| `f.to_i32`, `f` a float | `_SpkContract.convert_float[S, I32](f, …)`: truncates toward zero | overflow when out of range, infinite or NaN |
| `x.to_f64`, `x.to_f`, `x.to_f32` | `x.f64()`, `x.f32()` | none |
| `x.u8`, `x.i32`, … | `x.u8()`, …: Pony's, which wrap, and saturate from a float | none |

- `S` is the type of `x`, from a round as for operators; a literal is its own type, `Int32` unless a suffix says otherwise. On any other receiver, `to_u8` is an ordinary call.
- `convert` turns `x` into the target with Pony's `from`, and fails unless turning the result back gives `x` and the sign is kept. `convert_float` fails unless the result, turned back, equals `x` truncated.
- `to_isize` and `to_usize` are Sparkle's, for Pony's `ISize` and `USize`; Crystal has no such types.

### Literals

| Sparkle | Pony |
|---|---|
| `nil`, `true`, `false` | `None`, `true`, `false` |
| `"n = #{n}!"` / `"#{n}"` | `"n = " + n.string() + "!"` / `"" + n.string()` |
| `"#{a.f} and #{b}"` | `(let spk_s1_4: String val = a.f().string(); spk_s1_4 + " and " + b.string())` |
| `[1, 2, 3]` / `[1, 2] of UInt8` / `[] of String` | `[1; 2; 3]` / `[as U8: 1; 2]` / `Array[String].create()` |
| `{a, b}` in expression position | `(a, b)` |

Parts of an interpolated string run left to right, as in Crystal. Pony evaluates a method call's argument before its receiver, and `String`'s `+` is a method, so a plain chain of `+` would run them from the right. With two or more expression parts, each but the last is first bound to a `let`, named for its line and column.

#### Literal defaults

Pony gives a numeric literal its type from where it is used, and fails with "could not infer literal type" where nothing does. Sparkle gives it Crystal's type there instead: `Float64` if it has a float literal, `Int32` otherwise. *(typeless: decided by position, not by types)*

A **literal expression** is an unsuffixed number, or one built from such numbers with `+ - * / %`, unary `-`, parentheses and `c ? a : b`, or an array literal of them without `of` (not of arrays).

| Position | Sparkle | Pony |
|---|---|---|
| first untyped assignment | `x = c ? 1 : -2` / `a = [1, 2]` / `f = [1, 2.5]` | `var x: I32 = if c then 1 else -2 end` / `var a: Array[I32] = [1; 2]` / `var f: Array[F64] = [1; 2.5]` |
| first untyped assignment of an `if`, `case` or `begin` whose every branch ends in a literal expression, or never gets to its end | `x = if c … 1 … else … 2 … end` | `var x: I32 = if c then 1 else 2 end` |
| first untyped assignment of a tuple of literal expressions, strings and booleans | `t = {1, "a", true}` | `var t: (I32, String, Bool) = (1, "a", true)` |
| first untyped assignment of a tuple with some literal expressions | `t = {x, 1}` | `var t = (x, I32(1))` |
| first untyped assignment of an array, tuple or hash of literals that holds another | `m = [[1, 2.5], [3, 4]]` / `t = {[1], "a"}` | `var m: Array[Array[F64]] = …` / `var t: (Array[I32], String) = …` |
| first untyped assignment of a `recover` block that ends in an array of literals | `xs = recover iso do` / `[1, 2]` / `end` | `var xs = recover iso [as I32: 1; 2] end` |
| a hash literal's value that is a collection of literals | `{"a" => [1]}` | a `Map[String, Array[I32]]` |
| receiver of a call, field read or index | `7.string` / `-1.abs` / `[1, 2].size` | `I32(7).string()` / `I32(-1).abs()` / `[as I32: 1; 2].size()` |
| interpolated | `"#{1 + 2}"` | `(I32(1) + I32(2)).string()` |

Everywhere else (arguments, typed assignments, return values, operands) Pony infers the type from context, so `f(1)` passes a `UInt8` to `f(x : UInt8)`, and `n + 1` has `n`'s type. A ternary's condition keeps its own types. A char literal (`'a'`) gets no default: write `c : UInt8 = 'a'`.

### Control flow

| Sparkle | Pony |
|---|---|
| `if c … elsif d … else … end` | `if c then … elseif d then … else … end` |
| `unless c … end` | `if not (c) then … end` |
| `stmt if c` / `stmt unless c` | `if c then stmt end` / `if not (c) then stmt end` |
| `while c … end` / `until c … end` | `while c do … end` / `while not (c) do … end` |
| `loop do … end` | `while true do … end` |
| `break`, `next`, `return x` | `break`, `continue`, `return x` |
| `case x when 1, 2 … when s : String … when {a, b} … else … end` | `match x \| 1 \| 2 => … \| let s: String => … \| (a, b) => … else … end` |
| `case` / `when cond` / `when c, d` … `else` … `end` | `if cond … elseif c or d … else … end` | no subject: each `when` holds conditions, which narrow as an `if`'s do |
| `case x` / `in A` / `in B, C` … `end` | `match \exhaustive\ x …` | Crystal's exhaustive form: `in` on every branch instead of `when`, and no `else`. Mixing `in` and `when` is an error, as is the old `case x in` with `when` branches, which says to write `in` on each branch |
| `when Colour::Red` / `in Colour::Red` | `\| let _: ColourRed =>` | matched by type, because Pony does not count a primitive with its own `eq` towards exhaustiveness |
| `when .red?` | `\| let _: ColourRed =>` | an enum predicate as a pattern, as Crystal writes it. It names the one member of an enum in the package whose predicate is `red?`, so an exhaustive `case` with `in` branches stays exhaustive. It is an error when no enum, or more than one, has such a member (write `when Colour::Red`), and for any other `when .name` |
| `begin … rescue … ensure … end` | `try … else … then … end` |
| `begin … ensure … end` | `try … else error then … end`: with no `rescue`, a failure goes on once `ensure` has run, as in Crystal; Pony's `try` alone would drop it. Where nothing in the body can fail, there is no `else`, or, when the value is used, one that says it is unreachable |
| `def f … rescue … ensure … end` | the body in such a `try`, as in Crystal: `rescue` and `ensure` there cover the whole body, after the clauses |
| `x! rescue y` | `try x()? else y end`. In an assignment, `return`, `break` or `next`, the value is what is rescued: `a = x! rescue y` is `a = (x! rescue y)`. An assignment to an index or through a setter is a call, so all of it is rescued, as in Crystal: `a[i]! = v rescue y` is `try a(i)? = v else y end`. A literal `y` there would be dropped, and is an error that says to write `a[i] = (v rescue 0)`. After a multiple assignment it is an error. An `if` or `unless` after it applies to the whole, and a `rescue` after an `if` covers the `if` |
| `raise` (takes no value) | `error` |
| `unreachable` | see below |
| `consume x` | `consume x`; `x` is a local, `@field` or `x.@field`. Anything else, as `consume s.lower`, is an error that says a call's result is already fresh: assign it directly |
| `recover iso do … end` / `recover do … end` | `recover iso … end` / `recover … end` |

A statement after `return`, `break`, `next`, `raise` or `unreachable` in the same list is an error: "this can never run: `return` on line 4 always leaves first".

#### `unreachable`

A keyword, and an expression that says control never gets here. If it does, the program prints `main.spk:9:27: unreachable code was reached` and exits with status 1, as a broken contract does: no `rescue` catches it and no `ensure` runs. No option leaves it out.

```crystal
def ref pop : T
  expects @items.size > 0
  @items.pop! rescue unreachable
end
```

```pony
try _items.pop()? else
  _SpkContract.fail("main.spk:3:22: unreachable code was reached")
  return _SpkContract.absurd[T]()
end
```

- **Its type.** Pony has no expression that fits every type, but one that leaves the method has no type, and so fits anywhere. The value returned is never made: `absurd[T](): T^` fails too. It is needed because `return` must give the method's type. A message handler, a constructor and a method with no return type use a plain `return`.
- **In a constructor**, Pony lets `return` stand only where every field is set, so the fields without a default are first given `absurd` values.
- **As a method's last statement** it is the value itself, since Pony forbids a `return` there.
- **In a block passed as a value** whose result is used, as `Run.twice(4) { |k| k > 3 ? unreachable : k }`, the type to return is not written anywhere, and Pony rejects the plain `return`. Call a method that has the `unreachable`.
- **Outside a method's body**, in a contract, a field's default or a parameter's, it is an error.
- **`prove`** reports each one as `unreachable`: proved when no path leads there. In the `rescue` of a call that may fail for reasons the prover does not know, it is `not covered`, and names the call.

### Blocks

Step 1 has no `yield`. A block is either loop sugar or a lambda.

| Sparkle | Pony | Note |
|---|---|---|
| `xs.each do \|x\| … end` | `for x in xs.values() do … end` | *(typeless, by method name)* |
| `xs.each_with_index do \|x, i\| … end` | `for (i, x) in xs.pairs() do … end` | |
| `n.times do \|i\| … end` | `for i in Range[USize].till(0, n) do … end` | `n` must be a `USize` |
| `(a...b).each do \|i\| … end` | `for i in Range[USize].till(a, b) do … end` | no runs where `b` is below `a` |
| any other `recv.m(args) do \|x\| … end` or `{ \|x\| … }` | `recv.m(args, {(x) => …})` | lambda as last argument |
| `&.name` as an argument | `{(x) => x.name()}` | |

`break` and `next` work inside loop sugar because it is a real Pony loop.

A block in braces needs no parameters, as in Crystal: `n.times { work }`. A `{` right after a call always starts a block. It cannot start a tuple or hash argument, since a call's arguments are in parentheses.

### `yield` (step 2)

A method whose body contains `yield` is a **yielding method**. It is not compiled by itself. Each call to it with a block is replaced by a copy of its body, in which `yield a, b` runs the block with its parameters bound to `a` and `b`. The block runs in the caller, so it can assign the caller's locals, which a lambda cannot.

```crystal
class Bag
  @items : Array(UInt32)

  def each_item
    @items.each do |x|
      yield x
    end
  end
end

total : UInt32 = 0
bag.each_item do |v|
  total += v
end
```

becomes, in place of the call:

```pony
var y1_self = bag
for y1_x in y1_self.spk_yf_items().values() do
  var v = y1_x
  total = total + v
end
```

- **Which method.** The receiver's type decides, read from a type-checking round as for fields and methods (see *Fields and methods*). A call with no receiver inside a type is that type's. A call whose receiver's type has no yielding method of that name is lowered as before, as loop sugar or a lambda, so `xs.each do … end` on an `Array` is still a `for` loop.
- **When it is settled.** A call is copied as soon as a round gives its receiver's type. One whose receiver's type has no such method is left as an ordinary call only after a round that copies nothing: until then the type may still be Pony's for a call not yet replaced, as `h.keys` is an iterator before the prelude's `keys` gives an `Array`.
- **Names.** The copy's receiver, parameters and locals get a fresh prefix (`y1_`), so they cannot clash with the caller's. Error messages print them without it.
- **Fields.** Pony fields are private to their type, so the copy reads `@items` through a generated method `spk_yf_items`, with the yielding method's capability and the return type `this->` the field's type. It is public, so that a copy in another package can call it; the `spk_` prefix keeps it out of Sparkle code.
- **Tuples.** Pony's tuples have no `<`. Where the yielding method declares two locals with a type variable, `later : B` and `earlier : B`, that stands for a tuple in the copy, `later < earlier` compares them item by item, asking only `<` of each.
- **Constants.** A bare `N` in the copy that names a constant of the yielding method's type becomes `D::N`, so it keeps that type's value wherever the copy lands.
- **Errors** inside the copy are reported at the yielding method's line, with a note giving the call.
- **Nesting.** A yielding method may call another with a block. Each level is one more type-checking round. A yielding method that reaches itself is an error.
- **Arguments.** `yield` takes values as a call does, with or without parentheses. A block may name fewer parameters than `yield` passes; the rest are ignored. A block that names two or more, given one value, takes it apart as a tuple (see *Hash*); naming more than that is an error.
- **Values.** `yield a` used as a value is the block's last statement, so `total += yield x` sums what the block gives. A call whose value is used becomes a sequence expression whose last statement is the method's. The last statement of a list counts as used, since it may be the list's value, as the last statement of a method body is its result.
- **Receivers.** The copy holds the receiver in a local of its own. A unique receiver, such as `xs.clone`, an `iso` value, is held as `ref`, so that the copy can read it more than once. A receiver that is a local holding an `iso` (not a value just made, which is `iso^`) cannot be held a second time, so the copy uses the local itself: `part.empty?` on an `iso` `part` works. The block of a copied method whose block signature gives a parameter a tuple type reads `t[0]` as `t._1`, as below.
- **Jumps.** In the block, outside a loop or block of its own:
  - `next` ends this run of the block; each run is a `repeat … until true`, whose `continue` leaves it. `next v` makes `v` the value of this `yield`.
  - `break` leaves the whole call, skipping the rest of the method, as in Crystal: a flag local is set, the run ends, and each loop of the copy that holds the `yield` breaks when it is set, while the statements after it are skipped. `break v` makes `v` the call's value.
  - `return` returns from the method around the call, since the block runs there.

  In the yielding method, `return` leaves the call, by the same flag, and `return v` makes `v` the call's value.
- **Values from jumps.** A value is kept only where it is used; otherwise it is evaluated, for its effects, and dropped.
  - `next v`, where the `yield` value is used, ends the run with `break v`, and the run's `else` is a value that is never reached, `_SpkContract.absurd[T]()`, so that the run's type is the block's type `T`. Pony needs `T` written out, so the method must declare its block's type, as `&block : A -> T`. A bare `next` there is an error, because the block must give a value.

    ```crystal
    labels = xs.map do |x|
      next "small" if x < 10
      "big"
    end
    ```

    becomes, for each element, `result.push(repeat if x < 10 then break "small" end; "big" until true else _SpkContract.absurd[String]() end)`.
  - `break v` and `return v`, where the call's value is used, keep `v` in a local of type `(R | None)`, where `R` is the method's declared return type. After the statement that can end the call early, the copy's value is `if done then <kept> else <the rest> end`. The kept value is narrowed to `R` by a `match`, unless `R` already holds `Nil` or a bare `break` or `return` could also have ended the call, which gives `nil`. Crystal would widen the call's type to hold `v`; here `v` must be an `R`. The kept assignment of a `break v` takes the `break`'s position, and an error there or at `v` is followed by a note: "`break` gives `upto` its value, which must be its return type, `Array(Int32)`, or nothing".

    ```crystal
    def find_item : Int64?
      @items.each do |x|
        return x if yield x
      end
      nil
    end

    first = bag.find_item { |v| v < 0 }
    ```

  - `_SpkContract`, the primitive that contracts use, is added once to a package that has contracts or needs `absurd`. If `absurd` is ever reached, which would be a translator bug, it prints `unreachable code was reached` and exits with status 1.
- **Not yet**, each an error that says so: `break` in a block whose `yield` value is used, as in `map { |x| break … }`, because it would have to leave the expression around the `yield` part-way through; `next v` where the method does not declare its block's type; and `break v` or `return v` where the call's value is used and the method declares no return type.
- **Outside a yielding method's block**, `break v` in a `while` gives the loop its value, as in Pony and Crystal, and `next v` is an error: the value would go nowhere.

### Hash

`Hash(K, V)` is Pony's `Map[K, V]` from `collections`, which the translator adds a `use` for (see [hash-design.md](hash-design.md)). It is unordered: iteration follows the map's slots, not insertion.

| Sparkle | Pony | Notes |
|---|---|---|
| `{"a" => 1, "b" => 2}` | `Map[String val, I32 val].create().>update("a", 1).>update("b", 2)` | `K` and `V` are the keys' and values' types: a literal's own (`1` is `Int32`), or else read from a type-check round, as narrowing reads a subject's. Several types make a union |
| `{} of K => V` | `Map[K, V].create()` | an empty literal needs its types, as `[] of T` does |
| `{k => v} of K => V` | as above, with the types given | |
| `h[k]!` / `a[i]!` | `h(k)?` | the value, or an error the caller handles |
| `h[k]?` / `a[i]?` | `try h(k)? else None end` | the value or `nil`, which narrows |
| `h[k]` / `a[i]`, where the lookup can fail | `h(k)`, which `ponyc` rejects; the message is reworded: "this call can fail: mark it with `!` to handle the failure, as in `h[k]!` or `x.first!`; for a lookup, `h[k]?` gives nil instead" | the error that follows gives the line |
| `h[k] = v` | `h(k) = v` | `update` |

The prelude reopens Pony's `HashMap(K, V, H)`, the class behind `Map`, with inline-only methods: `each` (one `{K, V}` pair per run), `fetch(k, default)`, `has_key?`, `delete` (the removed value, or `nil`), `keys` and `values` (arrays), `empty?`, `select` and `reject` (hashes), and `include Enumerable({K, V})`. `size` is Pony's own.

A block that names two or more parameters, given one value by `yield`, takes it apart: the parameters are the value's `_1`, `_2` and so on, as Crystal does for a tuple. So `h.each { |k, v| … }` and `h.map { |k, v| … }` work, as does any yielding method that yields a tuple. Given a value that is not a tuple, such as an `Int32`, ponyc reports `couldn't find '_1' in 'Int32'` at the call; a note follows: "the block names 2 parameters, which take a tuple apart, and is given an `Int32`: name one parameter, or yield a tuple".

### Inline-only methods on Pony's types (step 4)

A Sparkle `class` named after a Pony type **reopens** it, and a `module` holds methods for types to `include`. Their methods are **inline-only**: every call, with or without a block, is replaced by a copy of the method's body, as for a yielding method, and nothing of them is compiled. This is how the library's `prelude` gives Pony's `Array` Crystal's `map`, `select` and `sum` (see [enumerable-design.md](enumerable-design.md)).

```crystal
module Enumerable(A)
  def map(&block : A -> B) : Array(B) forall B
    result = [] of B
    each do |x|
      result << yield x
    end
    result
  end

  def sum : A
    total : A = 0
    each do |x|
      total += x
    end
    total
  end
end

class Array(A)
  include Enumerable(A)
end
```

`xs.map { |x| x * 2 }`, for an `xs` of type `Array[U32]`, becomes:

```pony
var y1_self = xs
var y1_result = Array[U32].create()
for y1_x in y1_self.values() do
  y1_result.push((var x = y1_x; x * 2))
end
y1_result
```

- **Which types reopen.** A `class` whose name is a type of Pony's `builtin` or `collections` package, or of a Pony package the file requires, reopens that type. It may hold methods and `include`s only: a field, a constructor or a `maintains` is an error, so a reopened type gains no state and its own rules still hold. Reopening a Sparkle type is not supported.
- **Modules.** `module Name(A)` holds inline-only methods. `include Name(T)` in a reopening gives the type those methods, with the module's `A` read as `T`.
- **Calls.** A call to the name of an inline-only method is a site, with or without a block. As for yielding methods, the receiver's type decides: `Array[U32 val] ref` names `Array`. A receiver whose type has no such method is lowered as before, so a Sparkle class's own `count` is unaffected. A site whose receiver's type is not known yet waits for a later round.
- **On another call's value**, as in `h.keys.sort`, the outer call waits until the inner one is copied: Pony's own `keys` gives an iterator.
- **On a field**, the receiver is seen through `self`: `this->Array[Dog ref] ref`. `A` is then `this->Dog ref`, as Pony reads an element of it; an element that is `val` or `tag` is the same through any view.
- **Clashing names.** The reopening's method wins over Pony's method of the same name: `xs.find { … }` is Crystal's `find`.
- **Type parameters.** In the copy, the type's parameters are the receiver's type arguments: `A` is `U32` above, so `[] of A` is `Array[U32]` and `total : A = 0` is `var total: U32 = 0`.
- **The block's type.** `&block : A -> B` declares the block's parameter types and its value's type; `&block : A, USize -> B` takes two. `forall B` after the return type names a type that each call fixes. For a site whose method has `forall` names, one more type-check round lowers the site as a loop over an empty array of the block's parameter types, binding the block's value to a local `spk_probe_<n>`; the local's type, read after ponyc's expression pass, is `B`. The loop is only type-checked, never run. A call in the block to another copied method, `xs.map { |x| x + xs.sum }`, is decided first, and the probe made again once its copy is in the block. A fresh `iso` or `trn` value, such as an interpolated string, gives the type with its own capability, `String` rather than `iso String`, as a local takes it, unless the block ends with a `recover` or `consume`.
- **`self`** in an inline-only method is the receiver, and a bare call such as `each` is a call on it. `each` on a Pony type is loop sugar, so the copies iterate with Pony's `values()`.

### Contracts (step 3)

A method states what it `expects` of its caller and what it `guarantees` in return; a type states what it `maintains`. Each clause is checked at run time, and a failure prints the clause and its place, then exits with status 1. The design and its reasons are in [contracts-design.md](contracts-design.md).

```crystal
class Account
  maintains @balance >= 0

  @balance : Int64 = 0

  def ref withdraw(amount : Int64) : Int64
    expects amount > 0, amount <= @balance
    guarantees @balance == old(@balance) - amount, result == amount

    @balance -= amount
    amount
  end
end
```

becomes a wrapper with the method's name around the body, renamed `_spk_withdraw`, plus one method that checks the invariant:

```pony
fun ref withdraw(amount: I64): I64 =>
  var spk_view: Account box = this
  var spk_arg_amount: box->I64 = amount
  if not (spk_arg_amount > 0) then _SpkContract.fail("main.spk:8:13: contract failed in Account.withdraw: expects amount > 0") end
  if not (spk_arg_amount <= spk_view._balance) then _SpkContract.fail("…") end
  var spk_old_1 = spk_view._balance
  _SpkContract.keep(spk_old_1)
  var spk_result = _spk_withdraw(amount)
  var spk_result_view: box->I64 = spk_result
  if not (spk_view._balance == (spk_old_1 - spk_arg_amount)) then _SpkContract.fail("…") end
  if not (spk_result_view == spk_arg_amount) then _SpkContract.fail("…") end
  _spk_maintains("Account.withdraw")
  consume spk_result

fun ref _spk_withdraw(amount: I64): I64 => …

fun box _spk_maintains(spk_after: String) =>
  if not (_balance >= 0) then _SpkContract.fail("main.spk:2:13: contract failed after " + spk_after + ": maintains @balance >= 0") end
```

- **Placement.** `expects`, then `guarantees`, then [`modifies`](#modifies) lines open a `def`, and `expects` lines an `on`, before its body; `maintains` lines open a type, before its fields and methods, or a loop's or block's body ([loop](#maintains-on-a-loop), [block](#maintains-in-a-block)), or follow statements in that body ([checkpoint](#maintains-after-statements)). A clause anywhere else is an error. The four words are reserved.
- **Conditions.** A clause holds one or more conditions, separated by commas; each is checked, and reported, on its own. Each is a `Bool` expression. A clause is not a call: a parenthesis right after the word, as in `expects(x > 0, "message")`, is an error that says so; `expects (x > 0)`, with a space, is a condition in parentheses.
- **Read-only.** Conditions in the wrapper see `self` through `spk_view`, a `box` alias (a call without a receiver included: `ok(n)` is `self.ok(n)`), and each argument through a `box->` alias, so calling a `ref` method in a condition is a type error. `maintains` is checked in a `box` method. An `iso` argument or result seen through `box->` is a `tag`, which a condition cannot read, but for one thing: an `expects` may ask an `iso` argument's `size` and `empty?`, which it asks the argument itself, `d.size()`.
- **Blocks.** A condition may call a method with a block, as code may. Its parameters are the block's own, and the rest of its body reads `self` and the arguments read-only, as the condition does: `expects cells.all? { |c| c < @limit }` checks each element against the field. `all?`, `any?` and the other inline-only methods are inlined into the check (step 4).
- **`result`** is the return value, and **`old(expr)`** is `expr` evaluated before the body runs; both only in `guarantees` and in an index of `modifies`. `old`'s value must be `val`, which numbers, `Bool` and `String` literals are: `_SpkContract.keep` takes `Any val`, so `old(@items)` of a `ref` array is a type error. Write `old(@items.size)`. Every `old(expr)` is worked out on entry, whatever the clause tests before it: `i == 0 || @a[i]? == old(@a[i - 1]?)` stops the program when `i` is 0. The prover asks for what `expr` needs without those tests, at each return; it does not ask where the method ends in an error instead.
- **When.** `expects` is checked on entry, `guarantees` on each normal return; a partial method that fails promises nothing. Every call, recursive ones included, goes through the wrapper.
- **`maintains`** is checked after each constructor, each public `ref` method and each message handler. It is checked after a public `ref` method that raises too, before the error reaches the caller, who may rescue it and go on using the object. A constructor that raises leaves no object to check. A method whose name starts with `_` is a helper and is not checked, so it may leave the invariant broken for its caller to restore. A `class`, `struct` or `actor` with `maintains` and no constructor gets an empty `def self.new`, so the rule is checked, and proved, after the default constructor too: `@n : Int32 = 0` under `maintains @n >= 1` fails `after C.new`.
- **Constructors** are not wrapped: `expects` is checked before the body and `guarantees` and `maintains` after it. `result` and `old` are errors in a constructor's clauses, and so is `return` in a constructor with clauses or under `maintains`.
- **Message handlers** take `expects`, checked when the message is processed, and `maintains`. `guarantees` on a handler is an error: no caller sees its end.
- **Failure** writes `file:line:column: contract failed in Type.method: clause` to standard error and exits with status 1, through C's `fprintf` and `exit`, declared once per package with Pony FFI in a generated primitive `_SpkContract`. Output that other actors have not yet written, `env.out <~ print` included, may be lost.
- **Builds.** `check` and `build` check every clause. `build --release` keeps only `expects`; `--contracts=all` keeps all four.
- **Not yet**, each an error that says so: clauses on a yielding method or a `tag` method, and `maintains` in a trait, interface or primitive. A yielding `ref` method is not checked against `maintains`.

#### `modifies`

`modifies` lists what a method may change, and says that the rest is as it was ([modifies-design.md](modifies-design.md)):

```crystal
def ref push(item : T)
  expects @count < @slots.size
  guarantees @slots[old(@tail)]? is item, @count == old(@count) + 1
  modifies @slots[old(@tail)], @tail, @count
```

- **What it lists.** A field, `@count`; an array, `@slots`, or a parameter `xs` that is an `Array` the method may change; and a slot of either, `@slots[i]`, without `?` or `!`. Several `modifies` lines are one list.
- **What it promises** when the method returns:

  | Not listed | Is |
  |---|---|
  | a field that is not an `Array` | the same value or object, by `is`, or a NaN as before. The state of that object is not spoken of |
  | a field that is an `Array` | the same array, with the same slots |
  | an array parameter | an array with the same slots |
  | a slot of an array, some of whose slots are listed | the same element, or still past the end |

- **A change is a difference seen at the end.** What is written and put back has not changed.
- **An index is read at the end**, as in `guarantees`: `old(@tail)` is where `@tail` was, and `result` may be used. So a stack's `push` says `modifies @items[old(@items.size)]`, and its `pop!` says `modifies @items[@items.size]`.
- **A place is a place in an array, not in a name.** Where `xs` and `ys` are one array, `modifies xs[0]` lists `ys[0]` too.
- **When it runs,** the wrapper keeps each field that is not listed, and a copy of each array that is not listed whole, and compares them after the body: `contract failed in Ring.push: modifies @slots[old(@tail)], @tail, @count: @slots[0] changed`. That takes a pass over each such array at each call. Its builds are those of `guarantees`.
- **Where it may not stand:** in a trait or an interface, which has no fields to list; on a constructor; on a handler, as no caller sees its end; and wherever `guarantees` may not. Each is an error that says so.
- **Without it** a method promises nothing of the kind.

#### Trusted methods

`trusted` before a `def` says that the prover takes the method's contract as given ([trusted-design.md](trusted-design.md)). It is for a wrapper around a library that states no contract.

```crystal
trusted def ref roll : USize
  guarantees result >= 1, result <= 6
  @rand.int(6).usize + 1
end
```

- **Where.** In a type, on the line of the `def`, in front of it. `trusted` is a name anywhere else. The method states an `expects`, a `guarantees` or a `modifies`: without one it is an error, as is `trusted` on a handler, which cannot have `guarantees`, or on an abstract method, which has no body.
- **Builds.** Its `guarantees`, its type's `maintains` after it, and the `maintains` of its loops and blocks are checked in every build, `--release` included.
- **`prove`** lists what it cannot prove of the method as `trusted, checked when it runs`; for a clause with a block, such as `all?`, it adds `by going through the whole array`. What it can prove is `proved`, and `--prove` may drop its check. Where the walk of the body stops, the line is `trusted, as the prover cannot follow it: …`, and each `guarantees` is listed as trusted.
- **Callers** use its `guarantees`. A proof that rests on a trusted one is `proved, trusting Cup.roll`; it counts as proved, and `--prove` may drop its check, as control never comes back from `roll` with a false clause.
- **Not covered by trust**, as no check would catch it: `maintains … before T.m` in the body, a `_` method's `maintains` after it, and `expects … allows all that Sink.put does`. If the walk of the body stops and the type has a `maintains`, the type's other methods are `proved, assuming` it.
- **The report** ends with `trusted: 1 method, Cup.roll`, and the totals count the trusted checks apart. `prove` also names a method that need not be trusted, as all of it is proved, and `guarantees` that cannot all hold, which exit with status 1.
- **`--strict`** exits with status 1 for a method that need not be trusted, and for one that calls no library: no method of a type that a package the program requires declares.
- **A certificate** lists each trusted method with its clauses as `predicate.trusted`, `"Cup.roll guarantees result >= 1, result <= 6"`, when there are any. `verify-cert` prints them, `trusted: Cup.roll …`, and its derived step fails when the sources trust others.

#### Clauses on an abstract method

An abstract method has no `end`, so its clauses are the lines right after it. The three words are reserved, so nothing else can start there.

```crystal
interface tag Sink
  abstract on put(count : USize)
    expects count <= 10
end

actor Small
  include Sink
  on put(n : USize)      # checks n <= 10
    @out <~ print("#{n}")
  end
end
```

- **Taking over.** A type that includes a trait or an interface, directly or through another, takes the clauses of each method it defines, abstract or default there: every `guarantees`, added to its own, and the `expects`, unless it states an `expects` of its own, which replaces them. Of several included types that state `expects` for one method, the first counts. A method with another number of parameters takes nothing.
- **Parameters** are matched by position, and may have other names. A parameter named after a method that the clause calls is an error.
- **Failure.** The message gives the clause's place in the trait and the method that failed: `sink.spk:3:13: contract failed in Small.put: expects count <= 10`. A type error in the clause is reported there too, with the method that takes it.
- **Without `include`**, a type that only fits an interface takes nothing, and nothing is checked when it runs. `sparkle prove` still compares the two.
- `guarantees` on an `abstract on`, and `result` where nothing is returned, are errors, as on any method.
- **Lowering.** `inherited.cr` copies the clauses onto the methods before the contracts are lowered. Each copied node has a position of its own on the method's line, from column 100,000 on, recorded in `origins` as an inlined method's is.

#### `maintains` on a loop

A `maintains` at the top of a body holds before and after each step of that body: for a type, each method; for a loop, each pass. Its lines open a `while`, `until` or `loop do` body, before its first statement.

```crystal
def ref fill
  while @items.size < 5
    maintains @n <= 3 * @items.size
    @items << 1
    @n += 3
  end
end
```

becomes a check in front of the loop's condition, which Pony evaluates as a sequence:

```pony
fun ref fill() =>
  while
    if not (_n <= (3 * _items.size())) then _SpkContract.fail("main.spk:8:15: contract failed in Counter.fill: maintains @n <= 3 * @items.size") end
    _items.size() < 5
  do
    _items.push(1)
    _n = _SpkContract.add[USize](_n, 3, "main.spk:10:5")
  end
```

- **When.** Each time the loop is about to test its condition: on entry, and after each pass, including one that `next` ends early. `until c` tests `not c`, and `loop do` tests `true`, so the rule is the same. `break`, `return` and `raise` leave in the middle of a pass, and nothing is checked on the way out. A `while v = expr` checks before it matches `expr`, so a condition cannot name `v`.
- **Conditions** are `Bool` expressions, one or more, separated by commas, each checked and reported on its own, as a type's are. They see the locals, parameters and fields in scope at the loop. `old` and `result` are errors in them. A condition must not change anything: an assignment in one is an error; a call that changes something is not caught yet.
- **Failure** reads `file:line:column: contract failed in Type.method: maintains clause`, at the clause, and exits as other contracts do.
- **Builds.** As `guarantees` and a type's `maintains`: `check` and `build` keep it, `build --release` drops it, and `--contracts=all` keeps it. With `--prove`, `--release` drops it only when it is proved: the checks after it may have been proved from it.
- **`prove`** proves the clauses on entry, from what is known before the loop. For a pass, it forgets what the body may change (the locals it assigns, the fields when the body calls or assigns one, and the sizes of arrays it changes), assumes the clauses and the condition, walks the body, and proves the clauses at its end and at each `next`. After the loop it assumes the clauses and that the condition is false, joined with the state at each `break`. A loop without `maintains` is walked the same way with nothing assumed, so the checks after it are still proved, from what the loop did not change. The report names each: `maintains clause on entry to the loop at L:C` and `maintains clause after a pass of the loop at L:C`. A forgotten integer keeps its type's bounds, and a counterexample names its value in the pass, as `@n in the loop` when the value before the loop is shown too.

#### `maintains` in a block

A block's `maintains` holds before and after each run of the block. Its lines open the block's body, before its first statement, in any block: one given to `each`, `each_with_index` or `times`, to a yielding method such as `map`, or to a method that takes a function. `loop do` is a loop, and follows the rule above.

```crystal
on start(producers : USize)
  producers.times do |i|
    maintains @promised <= @capacity
    @waiting << Producer.new(i, self)
  end
end
```

becomes checks at the top of the block's body and at its end:

```pony
be start(producers: USize) =>
  for i in Range[USize].till(0, producers) do
    if not (_promised <= _capacity) then _SpkContract.fail("main.spk:3:15: contract failed in Manager.start: maintains @promised <= @capacity") end
    _waiting.push(Producer(i, this))
    if not (_promised <= _capacity) then _SpkContract.fail("main.spk:3:15: contract failed in Manager.start: maintains @promised <= @capacity") end
  end
```

- **When.** At the start of each run, and at its end, including a run that `next` ends. `break`, `return` and `raise` leave mid-run without the end check, as in a loop. A block that never runs is never checked.
- **The block's value** is kept: the last statement's value, or `next v`'s, is held while the checks run.
- **Conditions** are as a loop's, and cannot name the block's parameters, which an error says. A parameter is the same at both checks of a run, so a clause such as `count == i` could not hold at both.
- **Builds** are as a loop's.
- **`prove`** walks a block given to `each`, `each_with_index` or `times` as a loop, with or without `maintains`. It proves the clauses at the start of a run from what is known before the call, when a run happens: the array is not empty, or the count is above zero. For a run it forgets what the body may change, assumes the clauses, binds the parameters to unknown values (an index below the size or count, an element within its type's bounds), walks the body, and proves the clauses at its end and at each `next`. After the call, either no run happened and nothing changed, or the clauses hold, joined with the state at each `break`. The report reads `maintains clause at the start of a run of the block at L:C` and `maintains clause after a run of the block at L:C`. A block given to a yielding method is copied into the method's code, once for each `yield`, and each copy is proved the same way: the clauses at its start, from what is known there, and at its end and at each `next`. When the method has more than one `yield`, the report names the copy: `… of the block at L:C, yield 2 of 2 in twice`. Between runs, each loop in the method that holds a copy keeps the clauses as its own, under a hidden flag that says a run has happened: proved at the end of each pass as `maintains clause between runs of the block at L:C`, and assumed at the start of the next. Until the first run, what the block changes keeps its value from before the call, so the first run's start is proved from there. A failure between runs means the yielding method itself changes what the clause reads.
- **Unrolling.** A block whose runs are few and fixed is walked once per run instead: `n.times` with `n` fixed, or `each` on a range with fixed bounds, `(0...4).each`, of at most 8 runs, with no `break` in the body. Each run binds the parameter to its value, `0`, `1`, … for `times` and the range's elements for `each`; proves the clauses at its start and at its end and each `next`, from the exact state; and forgets nothing. This proves what an invariant cannot say, such as `maintains @total <= 5` over `5.times { @total += 1 }`, which needs the count of runs left. A block given to a yielding method whose loop unrolls is walked the same way. A counterexample names the run: `counterexample in run 3 of 5`. A fixed number is an integer literal, or a constant whose value is one: `N` inside the type that declares `N = 5`, or `C::N` anywhere; also converted, as `N.to_usize` or `N.usize`, when the value fits the target type, since `times` counts in `USize`. `prove` reads such a constant as its value everywhere, in code and in clauses.
- **One line per check.** A check walked once per unrolled run is reported once, with its worst verdict: a counterexample, then unknown, then not covered, then proved assuming, then proved. Copies of a yielding method are separate code, each reported.

#### `maintains` after statements

A loop's or block's `maintains` written after statements of its body is a checkpoint: it holds each time a pass or run reaches it, and is checked there, as in SPARK's `Loop_Invariant`. It may name the block's parameters, which have one value in a run.

```crystal
def self.new(count : USize)
  @taken = [] of Bool
  count.times do |i|
    @taken << false
    maintains @taken.size == i + 1
  end
end
```

becomes a check where the clause stands:

```pony
new create(count: USize) =>
  _taken = Array[Bool].create()
  for i in Range[USize].till(0, count) do
    _taken.push(false)
    if not (_taken.size() == (i + 1)) then _SpkContract.fail("main.spk:5:15: contract failed in Table.new: maintains @taken.size == i + 1") end
  end
```

- **Where.** At the top level of a `while`, `until` or `loop do` body, or of a block's body, after one or more statements. Consecutive `maintains` lines are one checkpoint. A body has one group of clauses: at its top, or a checkpoint, not both. A `maintains` inside an `if`, a `case` or another nested body that is not itself a loop's or block's is an error.
- **`next`** before a checkpoint is an error, as a pass it ends would skip the check: "`next` before a `maintains` skips its check: move the `maintains` above the `next`, or test the condition in an `if`". `next` after it, `break`, `return` and `raise` anywhere are allowed.
- **The block's value.** A block whose last statement is a checkpoint has the value `None`, in every build, so a block whose value is used ends with that value instead: `xs.map { |x| y = x * 2; maintains y > x; y }`.
- **Conditions and builds** are as a loop's: `old` and `result` are errors, and `build --release` drops the check.
- **`prove`** walks a `while`, `until` or `loop do`, or a block given to `each`, `each_with_index` or `times`, from the checkpoint, as SPARK does. It proves the clauses when the first pass or run reaches them, from what is known before the loop. Then, for any pass that reaches the checkpoint, it forgets what the body may change, assumes the clauses, walks the rest of the body, tests the condition or whether another run follows, walks the body again up to the checkpoint, and proves the clauses there. After the loop either no pass ran, or one stopped at a `break`, or the last pass reached the checkpoint, the clauses held, and the rest of its body ran. For `times`, and for `each` on a range, the next run's parameter is one more, and the last run's is one below the count or the range's end, so `maintains @taken.size == i + 1` above gives `@taken.size == count` after the loop. For `each` and `each_with_index` on an array, whether another run follows is unknown; the index of `each_with_index` is 0 in the first run and one more in each next, and an element is an unknown value, within what is known of the array's elements. The report names each check: `maintains clause on first reaching it in the loop at L:C` and `maintains clause on reaching it again in the loop at L:C`, or `… the block at L:C`. A checkpoint anywhere else, such as in a block copied into a yielding method, an unrolled run, or a `while v = expr` loop, is proved from what is known where it stands, and assumed after it: `maintains clause at the checkpoint`.

## 5. Tooling

1. **Positions.** Every lowered node carries the `.spk` file, line and column it came from, so `ponyc` reports errors at the Sparkle line and quotes it.
2. **Diagnostics.** Pony type expressions inside messages are re-printed in Sparkle syntax, including in notes that point into the Pony stdlib (`Array[String val] ref` → `ref Array(val String)`, `(String val | None val)` → `val String?`). A primed name loses its prime, and an enum member's Pony name is printed as Sparkle's: `ColourRed` → `Colour::Red`.
   - A method name `is_x` prints as `x?`.
   - A method that changes its object without `def ref` is named: "this method changes the object, so it must be declared `def ref add_one`", at its `def` line; writing a field in one says "this writes a field, so the method must be declared `def ref`".
   - An accessor that returns a field holding a `ref` object, `def following : Node?` returning `@following`, gets a note with the result type to write, `def following : this->Node?`: a `def` without `ref` sees its fields as `box`. For a copy, `def items : Array(Item)` returning `@items.clone`, the elements are what is seen as `box`, and the type is `Array(this->Item)`.
   - `self.run` where the object has no `run` gets a note: a `def self.run` is called on its type, as in `App.run(…)`.
   - A call that changes a receiver held as `box` or `val`, outside a method that must be `def ref`, gets a note. For `box`: it is read-only, as is anything read through it, such as a getter's result, so hold the object as `ref`. For `val`: it never changes, so change a copy, `copy = xs.clone`.
   - A keyword cannot name a method (`on next`, `def end`): "`next` is a keyword, so it cannot name a method: choose another name". Crystal allows it; Sparkle may later.
   - "a behaviour must handle any potential error" says "a message handler", and how: `begin … rescue`, or a form that gives nil, such as `x[i]?`. "an actor constructor must handle any potential error" is reworded the same way.
   - Assigning a parameter, `n += 1`, says that `n` is a parameter, which keeps its value, and to assign a local of another name. Crystal allows it; Pony does not.
   - A type parameter with no constraint, whose values are stored or returned, gets one note: constrain it, as in `class Stack(T : val)`.
   - A method `x?` that is not found (Pony's `is_x`) gets a note: if the method is Pony's `x`, call it without `?`.
   - A call on a local that holds an `iso` or `trn` value, such as `items = recover iso do [] of Item end` then `items << Item.new`, gets a note: such a value takes only sendable arguments, `val`, `iso` or `tag`, and is read only through calls that give back one; build it from sendable values, or hold it as `ref` by giving the local a type.
   - Reading a `ref` field inside `recover` names the idiom for building a value to send: an empty `iso` value made outside the block, filled, then sent with `consume`.
   - A `recover` whose value is a local holding an `iso`, as `copy : iso Array(USize) = b.clone` … `copy`, gets a note: end the block with `consume copy`.
   - A call of a prelude method, or `each`, on an `iso` or `trn` value is one error at the call, in place of those it causes in the inlined copy: "`sort` reads `data` through a second reference, and `iso` allows only one: freeze it first, as in `sealed : val Array(UInt64) = consume data`, then call `sealed.sort`".
   - `Array(T).new(n, x)`, Crystal's, gets a note naming `Array(T).init(x, n)`.
   - A trait or interface method that a type includes but does not write (`no body found for method 'x'` at the `include` line) gets a line with its signature in Sparkle's form, read from the Pony source of the package: "the type it includes requires it: write `def ref _on_start_failure(reason : StartFailureReason)`". A partial method shows `!`; type arguments that are only the trait's own parameters are left out.
   - A method looked up on a literal of unknown type, as `[{0, 0}, {0, 1}].each`, says to give it a type first: `xs = [...] of T`.
3. **Capability statistics.** `sparkle caps` reports, per file, how many capability annotations were written, by position (type declaration, `def`, type, `recover`) and by capability.
4. **Paths.** A file or directory that does not exist is reported as `sparkle: <path>: no such file or directory`, for every command.

## 6. CLI

```
sparkle translate PATH              # print the lowered tree, in ponyc's AST notation
sparkle check PATH [--wrapping]     # type-check only, no code generation; list wrapping operations
sparkle build PATH [-o DIR] [--release [--contracts=all]] [--prove]  # PATH is a .spk file, or a directory holding main.spk
sparkle run PATH [--release [--contracts=all]] [--prove] [-- args]   # build, then run the binary
sparkle build PATH --certificate FILE [--sign KEY]                 # as --prove, and record what it relied on
sparkle verify-cert FILE [PATH] [--binary FILE] [--solver CMD] [--signers FILE]  # re-check a certificate
sparkle sign-cert FILE KEY          # add a signature to a certificate
sparkle caps PATH...                # capability statistics
sparkle spec [PATH...] [-e TEXT] [--timeout SECONDS]  # run the examples of spec files
sparkle format [PATH...] [--check]  # lay out .spk files in one way; `-` reads standard input
sparkle prove PATH [--strict]       # spike: prove that checks cannot fail (needs z3)
```

`build` puts its binary in `.sparkle/bin/`, or `-o DIR`. `run` and `spec` build in a directory of their own, under `.sparkle/run/` or `.sparkle/spec/`, and remove it when the program ends, so several can run at once from one directory. One left by a command that was stopped is removed by the next, after a day.

`check --wrapping` lists the operations that wrap instead of stopping, for an audit of the unchecked code. After a check that passes, it prints one line per operation in the root package's source as written, so not those of the checks Sparkle adds, sorted by position, then a count:

```
main.spk:4:11: wraps: &*
main.spk:9:5: wraps: &+=
main.spk:12:20: wraps: .u8
3 wrapping
```

- **What is listed:** `&+ &- &*`, `&+= &-= &*=`, and Pony's conversions without arguments, `x.u8` … `x.ulong`, in method bodies, contracts, field defaults, constants and parameter defaults.
- **Where:** once, where it is written. A yielding method's operation is not repeated at each call, and the library's are not listed.
- **By name:** a conversion is known by its name, without types, so a method of one's own called `u8` with no arguments is listed too.
- No solver is needed. The exit status is `check`'s. `prove` prints the same list beside its obligations.

`prove` is an experiment (docs/spike-prove.md). It runs the type-check rounds, then asks `z3`, a separate program that must be installed, whether each checked operation, `guarantees`, `maintains`, and a callee's `expects` at each call can fail. It prints one line per obligation, `file:line:col: what: verdict`, followed by a line for each wrapping operation (`wraps: &*`, `wraps: .u8`). A verdict is `proved`; `proved, assuming T.m, ...`, when the proof takes on trust the `guarantees` or `maintains` of methods that are not themselves proved; `counterexample, when name = value, ...`, with values that break it, each as close to zero as z3 can find in a second, listed by name, and, for a clause, those that a loop's `maintains` relates to the ones in it, as `n` in `total <= n - first`; `unknown`, when z3 gave up; or `not covered: reason`, for a construct the spike cannot model, such as a loop. A call the prover can follow, on `self`, on a type name, or on a receiver whose type a round reported, has its `expects` proved, its `guarantees` assumed, and a result within its return type; on a primitive's name, `Mix.hash(x)`, it reaches the primitive's own methods. An assignment to a setter, `account.limit = 50`, is a call of `limit=`, and its `expects` is proved there. `@n += f` reads `@n` before it calls `f`, as the program does. A call or message to an object just made, `Worker.new(n, 7) <~ work(i)`, knows each field the constructor sets once, straight from a parameter, when only constructors assign it: there `@n` is `n`. `T.min_value` and `T.max_value` of an integer type are its bounds, in code and in clauses: `expects parts != -1 || total != Int32.min_value`. `Array(T).new` and `Array(T).new(n)`, which only reserves space, are new empty arrays, as `[] of T` is. A Pony conversion of an integer, `x.u8`, is `x` wrapped into the target type, so `(i % 7).i64 + 1` is proved; a conversion of anything else is unknown. A local without an annotation takes its type from the checked arithmetic assigned to it, through a ternary: `d = big ? x % 100 : 0` makes `d` a `UInt64`. A call that may change the object forgets its fields (see *Calls on other objects* below), except a field only constructors assign: no other method of its type assigns it, and no code assigns it as `x.@name`, so it keeps its value once the object is made. `@size = size` in `def self.new` and nowhere else makes `@size` such a field. What an array's elements hold is in *Elements of arrays*, below. Of all of them at once a clause can speak: `a.all? { |x| P }` in a clause, with a one-parameter block whose body `prove` can model, says each element, which may be nil in an `Array(T?)`, satisfies `P`, and `prove` keeps that through the method. Assumed from `expects` or `maintains`, it holds for each element read, by `a[i]!`, `pop!` or `shift!`, or as the parameter of `each` or `each_with_index` on the array when the block does not change it. Proved, at a call or at a clause's check, it holds for a new array when each element in its literal satisfies `P`; after `push`, `<<` or `unshift` of a value that does; after an element is replaced, `a[i] = v`, by one that does; after `pop!`, `shift!` or `delete_at!`; and after `clear`. Any other change to the array forgets it, as does a change to what `P` reads. A write to an element of a shared array forgets what is known of every other shared array's elements, as it may be the same array; a write to an element of an array the prover knows changes nothing else, so it does not forget the object's fields. On a shared array it is a fact about the array's contents, left out as its size is (see *When* below). A callee's `expects` at a call sees the sizes and contents of the arrays passed to it, as they were before the call. A call to a method that returns an array gives a new array of unknown size and contents, save what the callee's `guarantees` say of it: `guarantees result.all? { |x| x < 10 }` holds for each element the caller reads. A `recover` block's value is that of its last expression. `P.name` on a primitive `P` is read in place when `name` is a getter, as on `self`: a method with no parameters and no `expects` whose body is one expression. Its body is walked where it is called, so `Clock.tick` with the body `None` is not a call that may change an array. A counter, `@f += 1` whose only counterexample is the counter at its largest value, is listed under `unbounded counters` instead. The last line counts the obligations proved, proved assuming, and unproved, with the unproved split into counterexample, unknown and not covered; the unbounded counters, if any, are counted apart from the counterexamples: `2 unproved (1 counterexample, 1 unbounded counter, 0 unknown, 0 not covered)`. The exit status is 1 if any obligation has a counterexample or is unknown, or if z3 is missing, if a method's `expects`, or a type's `maintains`, cannot all hold, or, with `--strict`, if a method states no contract or a clause says nothing; else 0.

**Operations that wrap.** The result of `&+ &- &*`, of their assignments and of Pony's conversions is known exactly: the sum, difference, product or value, wrapped into its type. So `(@n &+ 1) % 6` cannot overflow, `a &+ b` is `a + b` where that fits, and `n.u8` is `n` when `n <= 255`. Clauses may use them, and the checked conversions, of which `x.to_u8` is `x`.

- **In a clause** the type comes from the declarations: a parameter, a field, `result`, an array's `size`, a getter with a return type, an array's element, a literal's suffix, the other side of the operation or comparison, or the other result of a `? :`. For a local in a loop's or block's `maintains` it comes from the local's assignments. Where those settle nothing, the clause is `not covered`.
- **A float's conversion** is an unknown value in code, and `not covered` in a clause.

**What a loop leaves unsaid.** After a loop, its `maintains` is all that is known of what it changes. When a clause has a counterexample, or is unknown, the line ends with each loop of the method that may change something the clause rests on, and what its `maintains` say of that: ``…: counterexample; the loop at 41:5 may change `@error`, and no `maintains` there names it``, or ``…; the loop at 9:5 may change `@at`, and all it maintains of it is `@at <= @text.size` ``. A loop's own clause has only the first kind. A clause rests on a local or field that it names, or whose value after the loop is part of what it claims, as where the method returns it. A field read through a getter counts as named.

**A clause's own arithmetic.** The program computes a clause with the same checks as any code, so a clause is `proved` only when computing it cannot stop the program either: its sums and checked conversions fit, and it divides by nothing that may be zero. `guarantees result + 1 > 0` is a counterexample when `result` may be the largest value. What stands to the right of `&&` and `||` is computed only when the left side leaves it open, so `b == 0 || a / b <= a` divides safely. A clause taken as given, as an `expects` is in its own method, gives the same assurance: its sums fitted.

**What is known of a value.**

| Value | The prover knows |
|---|---|
| an optional, `T?` | when it is `nil`, as a condition of its own: `x.nil?`, `x == nil`, `x` tested in an `if`, `x && …` or `x || …` in a clause. Two optionals are equal when both are `nil`, or neither is and they are the same |
| a parameter, a field, or a result declared `T?` | nothing at first of whether it is `nil`; a loop that assigns it forgets it again |
| a member of an enum | its place among the members: two members differ, and a value is one of them. A `case` branch names one as `Colour::Red` or as `.red?`. Where the branches name every member, or are `in` branches, one of them runs. `x.red?` is read where the program declares no other method of that name on `x` |
| a value whose type is written as an `alias` | what it knows of the type the name stands for |
| a tuple | each of its parts, as its type or the literal gives it: `result[0] == n`, `result == {n, true}`. An array or an object in one is unknown, and so is a tuple that a loop assigns |
| `a.addc(b)`, `subc`, `mulc`, `divc` on integers, in code | whether the result does not fit, exactly, and the result when it does; the wrapped result of one that does not is unknown |
| a narrowed value, `if x = …`, or one that a check converts or adds | that it lies within the type the round gives it |
| `s[i]?` and `s[i]!` on a `String` | present, or without an error, exactly where `i` is below `s.size`; a `UInt8`, the same one each time and for each string with the same letters |
| a `String` | its `size` and `empty?`, the same for two strings with the same letters; whether it has the letters of another, which is `==`; whether it is the same object, which is `is`; and the letters of a literal without interpolation, its escapes read. A `ref`, `iso` or `trn` one can change, so only `is` is known of it. What decides is the place that holds it: `s : ref String = "#{a}b"` can change, and `s : String = "#{a}b"` cannot. In a clause, so are the `size` and bytes of `x \|\| d`, and of an optional where the clause has ruled `nil` out |
| a character, `'a'` | its number |
| any other value, such as a float | nothing. Comparing two of them is an unknown `Bool` in code, and `not covered` in a clause. So is testing for `nil` a value whose type the prover does not know |

A clause that uses what the prover cannot model is `not covered`. Where such a clause would be taken as given, as an `expects` is in its method, nothing of it is. One about a value it can model but does not know, such as the result of a method with no `guarantees`, has a counterexample.

**Elements of arrays.** `prove` keeps the history of each array's contents, and reads `a[i]!`, `a[i]?`, `a.first?` and `a.last?` from it, in code and in clauses, `old` included:

| After | Index `i` holds |
|---|---|
| `[x, y]`, `Array(T).init(v, n)` | the value given there |
| `a[k]! = v`, `a[k]! += v` | `v`, or the sum, where `i == k`; else what it held |
| `a << v`, `a.push(v)` | `v` at the old size; else what it held |
| `a.unshift(v)` | `v` at 0; else what `i - 1` held |
| `a.insert!(k, v)`, which fails when `k > a.size` | `v` at `k`; before it, what it held; after it, what `i - 1` held |
| `a.pop!`, `pop?`, `a.truncate(n)` | what it held |
| `a.shift!`, `shift?`; `a.delete_at!(k)` | what `i + 1` held, from the place removed on |
| the two branches of an `if` | what the branch taken left |
| `b[k]! = v`, where `b` may be `a` | if they are one array and `i == k`, an unknown value; else what it held |
| a call that states a `modifies` | an unknown value at the slots it lists; else what it held |
| `clear`, a loop or another call that may change `a` | an unknown value of the element type, the same one each time it is read |

**An array in order, and what is in it.** `prove` follows two more claims in clauses, and `includes?` in code too:

- **`a.sorted? { |x, y| x < y }`**, of the prelude's `Enumerable`, is true when the block holds for each two neighbours. The prover follows it where the block only compares its two parameters, either way round, with `<`, `<=`, `>` or `>=`, on integers: those are orders, so what holds of neighbours holds of any two elements. Any other block is `not covered`, and is checked when the program runs.
- **`a.includes?(x)`** says that some index holds `x`. It is followed for integers, `Bool`, `String` and enums. An inlined copy of the call carries the question (`Sequence#asks`), so that its answer is known in code.
- **No "for all" reaches z3.** Each claim is a named truth value (`ordering.cr`). If the order is false, two neighbours at a place with a name are out of order; if `includes?` is true, a place with a name holds `x`. If the order is true, each two of the elements that the walk reads are in order; and where one that it reads is `x`, `includes?` is true. All of these follow from what the claims mean, so no proof is false for them. One that needs an element which nothing reads is missed, and shows a counterexample that cannot happen. The first 48 indices read of each state of an array count.
- **What a call to `sort_in_place` leaves** is not known to be in order.

**What a method or a clause reads:**

- **`a[i]?` is nil** exactly where `i` is not below the size, or the element is nil. **`a[i]!` in a clause** makes it part of the claim that `i` is below the size.
- **A callee's effect** on an array is what its `guarantees` say, and its `modifies` says what it leaves alone. A caller of `set(0, 5)` without a `modifies` knows slot 0 and has forgotten slot 1.
- **`modifies`** is proved of the method itself: each field that is not listed holds what it held, and so does any one slot that is not. All of this must be proved for the line to be `proved` and for `--prove` to drop its check; else each thing that is not has a line, `modifies @slots[old(@tail)], @tail: counterexample, @slots may change elsewhere, when slot = 1`. A value that may be of several types, as `(Int32 | String)`, is known to be the same only where it was not assigned. A loop that writes to an array leaves only what its `maintains` says, so a slot-wise `modifies` after one is not proved.
- **After a call** that the walk does not follow, on `self` or with an array as an argument, what `modifies` does not list is as it was before. In a loop, the same holds of what none of the methods called lists, with an array that one lists a slot of taken as listed whole. An array of the caller's that is no field and was not passed is as it was when the method, and each it calls on `self`, changes arrays only through its own fields and parameters or new arrays, all of plain values (`src/sparkle/confined.cr`); a method that writes through what a hash or an object holds may reach any. Of an object in a field or a parameter the prover keeps no state, with or without `modifies`: after `@t.one(1)` and `@t.two(2)`, it does not know that `@t.zero` is still 1.
- **`a is b`** is known for two values of one type when each value of that type is itself: an integer, a `Bool`, a `String`, an enum, or a type of the program that is not an interface. A NaN is not itself, so a float is not such a type. A type parameter is one when every argument that the program writes for it is; `is` on any other is `not covered`.
- **`a == b`** on objects runs their own `==`, so it is `not covered` in a clause, and the report says to use `is`. On integers, `Bool`, enums, `String`, and optionals and tuples of these, it is known.
- **Two names for one array.** What is known of an array that another reference may change is listed as its size is (see *When* below): the verdict is `proved`, taking two names to be two arrays, and `--prove` keeps the check.

**An array's size** is taken to be at most 2^63 - 1, as no machine's memory holds more elements. So `old(@items.size) + 1` cannot overflow. This is an assumption about machines, not a check.

**Who may rely on `maintains`.** Every method but a constructor starts from its type's `maintains`, so whoever calls it answers for that:

- A call from outside finds it holding, as each public method and handler is proved to keep it. So is a `_` method that other objects call, and a `_` handler: `maintains @a == @b after T._break`. No check runs there.
- A call on `self` may come while the rule is broken. `prove` asks for it first, `maintains @a == @b before T._check`. If that cannot be proved and the callee is a `_` method, or one that only reads, the callee is proved again without relying on the rule, so a helper may restore it. For another public method it is a failure.
- A call on another object that may call back into this one must find the rule holding: ``maintains @a == @b before `poke`, which may call back into this `T` ``.

A method that raises keeps the rule as one that returns does: `maintains @a == @b after T.go! raises`, proved from the state at each point where an error can leave it. It shares its run-time check with `after T.go!`, so `--prove` leaves that out only when both are proved.

A caller that fails this is named by what relies on it: `proved, assuming T.go`.

A proof says nothing of a promise nobody wrote, so after the report `prove` says how many methods state a contract: `contracts: 3 of 8 methods state one`. With `--strict` it then lists each one that states none, `file:line:col: Type.method states no contract`, and exits with status 1 if there are any. Only the root package's methods count, as they were written, and the line is left out when none counts. The rules:

- **A method counts** when it can change its object or returns a value, and **a handler** when it, or a method of its type that it calls, assigns a field or an element of one, or calls a method on a field whose name says it changes its object: a `ref` method of the same file, or a collection's `push`, `clear` and the like.
- **Private methods count too**, those whose names start with `_`, and so do `Main`'s: a caller, in the type or outside, knows of a method only what its clauses say. `maintains` does not speak for a `_` handler, as it is not checked after one.
- **Left out** are constructors, for which `maintains` speaks; abstract methods, whose clauses count for the types that take them over; methods that cannot take a clause, which are `tag`, yielding and inline-only ones; a getter whose body is one expression, which the prover reads in place; a setter that only assigns its argument; and a method that returns a `String` and cannot change its object, as clauses say little about text.
- **A method states a contract** when it has an `expects`, a `guarantees` or a `modifies`. A handler, which cannot have `guarantees`, also does when its type has a `maintains`.
- **The type it returns speaks for it** when that type has a `maintains`: the caller of `def parse : Level` may rely on `maintains @n <= 100` of `Level`, and a `guarantees` repeating it would say nothing. This goes for `Level` and `Level?`, in any file or package and under an `alias`, and not for an array or another union of them. It does not excuse a method from saying what it did to its own object (next).
- **A clause that says nothing** (below) does not count, if it is a `guarantees` or a `maintains`. One that says little does.
- **A method that changes a field owes a `guarantees`.** A `modifies` is not one: it says where, not what. `--strict` also lists one that states only `expects`, `Shop.sell changes a field, and no `guarantees` says how`, and exits with status 1. Changing a field is judged as for a handler, above. A handler, which cannot have one, is not listed, and nor does the type's `maintains` answer for a method: it says what is always true, not what the call did. The count of methods that state a contract is unchanged.
- **Each field that a method changes is named.** When such a method has a `guarantees`, `--strict` lists the fields that neither a `guarantees` nor `modifies` names, `Ring.push changes @tail, and no clause names it`, and exits with status 1. A `guarantees` names the fields that it reads, itself or through methods of the type; `modifies` names those it lists, whole or by a slot, but not one in an index. A clause that says nothing names none.
- `build --prove` and certificates leave the line out.

**Clauses that say nothing.** Before that line `prove` names each clause of the root package's types and methods that is empty, as z3 sees it. No verdict changes.

| Clause | Reported when | Exit status |
|---|---|---|
| `expects` | no call can satisfy all of the method's: `the expects of Tank.fill cannot all hold: what is proved of it means nothing` | 1 |
| `maintains` of a type | no object can satisfy all of the type's: `the maintains of Tank cannot all hold` | 1 |
| `guarantees` | it holds whatever the body does: `guarantees result >= 0 of Tank.level says nothing: it holds whatever the body does` | 1 with `--strict` |
| `maintains` of a type | it follows from its fields' types: `maintains @level >= 0 of Tank says nothing: it always holds` | 1 with `--strict` |
| `expects` | it follows from what comes before: `expects @n < 100 already follows from the types, maintains and the clauses before it` | 0 |

- **Whatever the body does.** The question is asked with a new, unknown value for the result, each array the method is given, and each field, if the method may change its object, is a constructor, or takes a parameter that is not a number, a `Bool` or a `String`. They have only their types and the `maintains` checked after the method. That is why a `guarantees` repeating the type's `maintains` says nothing on a public method, and does say something on a `_` method.
- **A sum in a clause** is checked when it runs, so `expects n + 1 > 0` says something: a call with the largest `n` stops.
- **A clause taken from a trait or an interface** is judged there, not on each type.
- **Passed over:** a clause the prover cannot model, one z3 gives up on, a loop's or block's `maintains`, and, when a method's `expects` cannot all hold, its other clauses.

**Fields that keep their default.** A field that starts as an integer literal, `@limit : USize = 5`, and that nothing assigns, in a constructor, another method, or a setter, has that value in every method.

**Calls on other objects.** What a call can change is read from declared types: those of the receiver's fields, when the method can change its object, and those of the method's parameters, followed through classes, structs, unions, tuples, arrays, hashes and sets.

- `val` values, numbers, `Bool`, `String`, enums, primitives and actors lead nowhere: nothing can be changed through them.
- `h[k] = v` on a `Hash` stores a value and changes nothing else. A call on an array of plain values, given plain values or arrays, changes at most arrays of that type; its `clone` is a new array with the same size and elements, its `reverse` one of the same size, and `slice(from, to)` one of the items between the two that it has.
- A copy of `index`, `sort`, `sort_by`, `map`, `select` or `reject` from the prelude carries the call it stands for, as one of `includes?` does. Where the array has the same size after the copy as before it, and the block holds no `break`, the result has that size, or for `select` and `reject` at most that; an index is nil or below it. A copy of a method without a block, on an array of plain values, changes nothing past its bound locals, so what was known of other arrays stays.
- A string with an interpolation has at least the bytes written around it. `s + t` has the size of both, and the same letters each time for the same two; where `t` is not known as a string, at least the size of `s`.
- A getter of another object, `x.name`, gives the same value each time for the same `x`, where its field lasts: a class without type parameters, declared once; a getter that only returns the field and states no `guarantees`; a field that holds an integer, a `Bool`, an enum, a `String`, or an object of a type of the program, or may be nil besides; that nothing but the constructors assigns; and no method or constructor that uses `self` other than to call or read it, as it could show the object before it is done. Any other getter is a call, and in a clause `not covered`.
- A new object's fields that last hold what its constructor gave them, wherever the object goes: `guarantees result.error.nil?` reads them of an object that a method returns.
- What a type `maintains` holds for the fields that last of any object of that type, and a proof that uses it assumes the type's constructors.
- `env.args`, for a parameter `env : Env`, is one array that never changes. It may be empty.
- `x.nil?` changes nothing.
- An interface, a function, a type parameter, or a library's type other than `Hash` and `Set` may lead anywhere.
- An operator or an index on anything but a number, a `Bool` or an array, `list << x`, `a == b`, `grid[i]`, counts as a call of every method of that name in the program that can change its object or a parameter, since the receiver's type may not be known. Those of a library are taken to change only their own object.
- When this object's type is not among those reached, its fields keep their values, and so does each array that is not reached: for an array of plain values, no array of its type is, and for an array of objects, no array at all. Otherwise the fields and arrays are forgotten.
- A call's receiver is worked out first, then its arguments, then the call: `@items.push(f)` adds to the size that `f` left.
- An actor's fields change only through its own code, but an array it shares may be changed by a call on any object that can reach an array of that type.
- A call on a type's name, `Util.poke(x)` or `Poker.new(x)`, counts as one on another object when it is given an object. A method of a number, a tuple's part, and a method of a `String` given strings, plain values or conversions of them reach nothing.

**Calls that may run one of several methods.** The type a call is written on does not always name the method that runs.

- **A trait or an interface:** each type of the program that includes the trait, or that has all of the interface's methods, may be the receiver. The `expects` of each one's method is an obligation at the call, `expects n <= 10 of Small.put`. Where it is not proved, the verdict is `not covered: …: it can fail, if this `Sink` is a `Small``, as the prover does not know which type it is.
- **A union:** the `expects` of each member's method is an obligation.
- **A method taken over from a trait:** a call on a type that includes the trait, and does not define the method, has the trait's `expects`.
- **Nothing is assumed** of such an `expects` after the call, nor is a trait's getter read in place when a type defines it again.
- **When the trait's or the interface's method states an `expects`**, that is the obligation at the call. Each type of the program then answers for its own, once, at its method: `expects n <= 3 allows all that Sink.put does`, proved from the interface's `expects` and the type's `maintains`. A type that includes the trait can fail it with a `counterexample`; one that only fits is `not covered`, as it may never be used so. An `expects` that reads the object's state is `not covered` there, once, and not at every send. A type of a library package still has its `expects` listed at each call.
- **The `guarantees`** of a trait's or an interface's method are assumed after the call, and what follows is `proved, assuming` each type's method whose own copy is not proved. An interface's are always `assuming every other Sink.size`, as a Pony type may fit it unseen, and so are a trait's when a type does not take them over. `--prove` drops no check that rests on such a proof.

**Comparisons.** Both sides of a comparison have one type, so where the type of one side is known, the other is within its range: in `while i < words.size`, with `i` a `USize`, `i += 1` cannot overflow, whatever `words` is.

**Bits.** `a & m`, `m` a literal, lies from 0 to `m`; `a >> n`, `n` a literal below the width of `a`, is `a` divided by 2ⁿ and rounded down. Of `|`, `^` and `<<` the prover knows only the type.

**Local objects.** `prove` follows the state of an object made in the method it is walking, so a caller's use of it can be proved:

```crystal
stack = Stack(String).new
stack.push("top")
stack.pop        # expects @items.size > 0 of Stack.pop: proved
stack.pop        # counterexample
```

- **Handing over.** `consume x` is `x`'s value, so what is known of an array or an object goes with it: after `@d = consume d`, `@d.size` is the size `d` had.
- **What is followed.** An object of a `class` made by its constructor, or returned new by a method the walk can follow, for as long as every reference to it is a local, or `self` in its own methods. `other = stack` is a second name for one object, and both see each change. A `struct` and an object read from a field are not followed, and an `actor` only until its first message.
- **Its methods.** A call on it is walked in place, in the callee's body, with its fields as they are then: `push` needs no `guarantees` for `size` to be known after it. So is a call, on `self` or a primitive, that is given the object or returns an object of a class. The checks in that body are proved once, where they are written, and taken as passed here, as the program would have stopped otherwise; the callee's `guarantees` are assumed as at any call. The walk goes at most 4 calls deep, follows at most 200 calls in a method, and does not follow recursion. Past that, or where the body holds something `prove` cannot model, a method that may change the object leaves its fields unknown but for the callee's `guarantees` and the type's `maintains`; one that cannot leaves them known.
- **What ends it.** Storing the object in a field, an array or a tuple, passing it to code that cannot be walked, sending it in a message, a type whose own unwalked methods hand out `self`, and a name that holds different objects on two branches. From then on another reference may change it, so its state is unknown, and the report says where: `it reads the object's state, which the prover does not know here: it lost track of `stack` on line 12, where something else may have kept it`.
- **An actor's first message.** While only locals of the method that made it hold an actor, nothing else can send it a message, so the first finds it as its constructor left it: `p = Producer.new(s)`, then `p <~ start` with `expects @sent == 0`. A constructor that gives `self` away, or sends it a message, itself or through a method it calls, ends this before it starts. After the first message the state is unknown. The constructor runs after its caller goes on, so what it checks is taken for granted at the first message and nowhere else.
- **Loops.** A loop whose body only reads the object leaves it known. One that calls its other methods makes its fields unknown, but for the type's `maintains` and what the loop's own clauses say: `maintains stack.size == i` reads a getter of the object. A loop that uses it in any other way ends it.

`translate`, `check`, `build` and `run` take `-D NAME` (or `-DNAME`), a build flag for ponyc, as `crystal build -D` and `ponyc -D` do. Pony's `net` package needs one to choose an OpenSSL version, even without SSL. When the program requires `net`, `ssl` or `crypto` (or a package under one) and no OpenSSL flag is given, Sparkle chooses it from the first `libssl.so` or `libssl.dylib` in the directories the linker searches (`PONYPATH`, then the system's), followed through its symlinks to the versioned file: `.so.3` is `openssl_3.0.x`, `.so.1.1` `openssl_1.1.x`, `.so.4` `openssl_4.0.x`, and likewise for `.dylib`. An unknown version, or none found, is an error that names the flag to pass. `-D` overrides the choice, as in `sparkle run -D libressl app`.

`build` generates unoptimised code, as `crystal build` does; `--release` optimises it, which takes about twice as long, and drops `guarantees` and `maintains` checks unless `--contracts=all` is given. It lowers the package and compiles it with the `libponyc` linked into `sparkle`, writing the binary to `.sparkle/bin/` unless `-o` says otherwise, using the standard library of the Pony installation that holds `$SPARKLE_PONYC`, else `lib/pony` beside an installed `bin/sparkle` (`make install`), else the one holding the first `ponyc` found via `.tools/ponyc/bin/ponyc` (installed by `make ponyc`), then `vendor/ponyc/build/release/ponyc` (built by `make ponyc-source`), then `PATH`. Both paths are searched upward from the executable's directory and from the current directory.

`build --prove` and `run --prove` leave out the arithmetic, conversion and contract checks that `prove` shows cannot fail (docs/drop-proved-design.md). The prover runs inside the build, on the same sources; a dropped check becomes Pony's plain operator, `i = i + 1` for `i = _SpkContract.add[USize](i, 1, "main.spk:6:5")`, or `x.u8()` for a conversion.

- **What may go:** `+ - * / %`, unary `-` and their assignments, and integer-to-integer conversions (`to_u8` …), in the root package. Also the checks of contract clauses written in the root package: a `guarantees` clause; a type's `maintains` after a method, which goes when every clause of it is proved there; and a loop's or block's `maintains` clause, at every point it is checked, in every copy of a yielding method. `expects` always stays, as a caller the prover does not see can break it.
- **When:** a check is named by its operation, its position, and, in a yielding method's copy, where it was copied from and into. A clause's check is named by its kind (`guarantees C.f`, `maintains after C.f`, `maintains`) and where the clause is written. A name is dropped only when every obligation with it is `proved`, not `proved, assuming`; no obligation with its name is `not covered`, and the walk of its method did not stop at something `not covered` (`the rest of M is not checked`); and the proof still holds with every fact about the size or the elements of a shared array left out, unless nothing has run before the check. Another reference changes a shared array only while code runs, so its size may be relied on until the method's walk reaches a call (but not a conversion, a read such as `size`, `[]` or `each` on an array, or a call to a primitive's method given only integers, which holds no state and is handed no reference), a change to an array, or an operation the prover does not model. A loop's pass or a block's run repeats, so anything in it that runs code comes before every check in it. An array is unshared, and its size may be relied on, when no other reference can change it: a parameter or field that is `iso`, `trn` or `val`, or a `ref` field only ever used as the receiver of a call, an index or `<<`, an argument to a primitive's method that can keep no reference (below), or assigned a new array (`[] of T`, `Array(T).new`), and never read as `x.@name`. Such a field's new array is unshared from where it is assigned, as `@items = [] of T` in a constructor's body, or given in the field's declaration. `@items.push(x)` and `@items.size` keep `@items` unshared; `xs = @items`, `other.keep(@items)`, a getter returning `@items`, or `@items = items` from a parameter make it shared. A local is unshared while it holds a new array, or the result of a primitive's method given only plain values, which has nowhere to keep a reference: until it is stored in a field or an array, assigned to another name, or passed to a call that may keep it. The name that an inlined method's copy has for its receiver, `yN_self`, is not another name if its own uses are of these kinds. A call to a primitive's method keeps no reference to an array passed to it when the other arguments are plain values or arrays of integers and it returns nothing, an integer, a `Bool` or a `String`; when it also takes each array as `box` or `val`, it changes none of them, and what was known of them stays known. An array that a `recover` block gives as `iso`, `trn` or `val` is unshared from then on, and what was known of it stays known. Every other array, a `ref` parameter among them, is shared, as it may be another reference's.
- **Two literals**, as in `1 + 2`, keep their check, since the plain operator would leave the literals' type to inference.
- **The build says** `sparkle: dropped 1 of 1 arithmetic checks and 2 of 3 contract checks (see .sparkle/bin/NAME.prove.txt)` on standard error, and writes `prove`'s report beside the binary. The counts cover the root package's checks; a type's `maintains` after a method counts once, and `--release` has no contract checks to count but `expects`. When every check of a type's `maintains` is left out, so is the method that holds them, with any arithmetic in its clauses.
- z3 is needed, and its absence is an error. Without `--prove` nothing changes, and z3 is not needed.

`build --certificate FILE` implies `--prove`, and writes to `FILE`, conventionally `NAME.cert.json`, what the build relied on: an [in-toto](https://github.com/in-toto/attestation) statement in a [DSSE](https://github.com/secure-systems-lab/dsse) envelope, the format Sigstore and SLSA attestations use.

```json
{
  "payload": "<base64 of the statement>",
  "payloadType": "application/vnd.in-toto+json",
  "signatures": [{"keyid": "SHA256:…", "sig": "<base64>"}]
}
```

The statement, decoded:

```json
{
  "_type": "https://in-toto.io/Statement/v1",
  "predicate": {
    "checks": [
      {"col": 7, "file": "main.spk", "kinds": ["overflow"], "line": 7, "methods": ["C.sum_to"],
       "name": "OpAssign + main.spk:7:7", "queries": ["(set-logic ALL)\n…(check-sat)\n"]}
    ],
    "flags": ["--prove"],
    "report": "<prove's report>",
    "sources": [{"path": "main.spk", "sha256": "…"}],
    "tools": {"ponyc": "0.78.2", "sparkle": "87cc185", "z3": "4.13.0"}
  },
  "predicateType": "https://github.com/nogginly/sparkle/certificate/v1",
  "subject": [{"digest": {"sha256": "…"}, "name": "sum"}]
}
```

- **The subject** is the binary, by name and hash.
- **The statement** has its keys sorted, and nothing that changes from one build to the next, so two builds on one machine write the same bytes. Its sha256 is the certificate's **digest**, which names the whole build.
- **A source's path** is relative to the package's directory, or `@library/prelude/array.spk` for one from the Sparkle library. Sources are listed by hash, not included.
- **A query** is SMT-LIB any solver reads: `(set-logic ALL)`, the declarations and facts, the claim negated, `(check-sat)`. `unsat` means the check cannot fail. Where the drop relied on the proof without the facts about array sizes, that is the query written. A check lists one query per obligation behind it.
- **`--sign KEY`** signs with an SSH key, in the namespace `sparkle-cert`: `ssh-keygen -Y sign` over DSSE's pre-authentication encoding, `DSSEv1 28 application/vnd.in-toto+json LEN PAYLOAD`, with `LEN` the payload's length in bytes. `sig` is the signature's bytes, unarmoured, in base64; `keyid` is the key's fingerprint. Without `--sign`, `signatures` is empty. `sign-cert FILE KEY` adds one more, so that, say, CI can sign a certificate after `verify-cert` has derived its proof; the statement is unchanged.
- `FILE` is replaced. A directory there is an error.

`verify-cert FILE [PATH]` checks a certificate against the sources at `PATH` (default `.`), reading `@library/` paths from the library `build` would use. It prints a line per step and exits 1 if any fails:

```
statement: ok, digest 495e3e20…
sources: ok, 5 files
queries: ok, 1 unsat by z3
derived: ok, 1 query matches sparkle 87cc185
proof: these sources carry the certificate's proof
signature: ok, by builder@example
binary: not checked (give --binary PATH)
```

1. **statement**: the envelope's `payloadType`, and the statement's `_type` and `predicateType`, are the ones above. Anything else, or JSON that does not parse, fails as `statement: unreadable`.
2. **sources**: each source matches its hash, and every file that the program at `PATH` requires is listed, so a file that a wildcard newly matches fails. A changed comment fails.
3. **queries**: the solver answers `unsat` to each, run as `CMD FILE` (default `z3`) on the query written to a temporary file, reading its first line. A failure names the check and the query's place in it, `OpAssign + main.spk:7:7, query 1`.
4. **derived**: this `sparkle` proves the sources again, with z3, and finds each listed check droppable with the same queries. This ties the queries to the sources: a query that is unsat but not the sources' own, such as `(assert false)`, fails here. It runs only when the statement names this `sparkle`'s commit, as the queries' text depends on the prover; otherwise it says `not checked` and does not fail.
5. **proof**: `these sources carry the certificate's proof` when steps 1 to 4 pass; `the queries are unsat and the sources match; not derived` when step 4 did not run; else `not shown`.
6. **signature**, with `--signers FILE`, an SSH allowed-signers file (`builder@example ssh-ed25519 AAAA…`): some signature is over the envelope's payload, in the namespace `sparkle-cert`, by someone in it, and the line names them. Without `--signers` signatures are counted but not checked. `--signers` with no signature fails.
7. **binary**, with `--binary FILE`: its hash matches the subject's. This is reported apart from the proof, as a rebuild elsewhere is not expected to give the same bytes.

Without `sparkle`, steps 3, 6 and 7 can be done with `jq`, a solver, `ssh-keygen` and `sha256sum`:

```sh
jq -r .payload sum.cert.json | base64 -d > statement.json
jq -r '.predicate.checks[].queries[]' statement.json   # each query, for a solver
jq -r '.subject[0].digest.sha256' statement.json       # compare with sha256sum of the binary
{ printf 'DSSEv1 28 application/vnd.in-toto+json %d ' "$(wc -c < statement.json)"; cat statement.json; } > pae
{ echo '-----BEGIN SSH SIGNATURE-----'; jq -r '.signatures[0].sig' sum.cert.json | fold -w 70; echo '-----END SSH SIGNATURE-----'; } > sig
ssh-keygen -Y verify -f allowed_signers -I builder@example -n sparkle-cert -s sig < pae
```

**Attestations.** `verify-cert` also reads a certificate as GitHub attests it: a Sigstore bundle, whose `dsseEnvelope` is the envelope above, or JSON Lines of bundles, as `gh attestation download` writes, taking the first whose statement is a Sparkle certificate. The statement is checked as before. A bundle's signatures are Sigstore's, which `gh attestation verify` checks: the signature step says so and passes, fails with `--signers`, and `sign-cert` refuses a bundle.

CI attests every Savina benchmark and `examples/contracts` on each push to `main` (`script/certify.sh`, `make certify`): it builds each with `--certificate`, runs `verify-cert` with deriving and `--binary`, then hands the binary and the statement's predicate to `actions/attest`. The binaries and certificates are kept as the run's `certificates` artifact. To check one:

```sh
gh attestation verify nqueens -R nogginly/sparkle --predicate-type https://github.com/nogginly/sparkle/certificate/v1
gh attestation download nqueens -R nogginly/sparkle      # the bundles, as a .jsonl named after the binary's digest
sparkle verify-cert sha256:….jsonl bench/savina/nqueens --binary nqueens
```

The first says GitHub's workflow on this repository signed a Sparkle certificate for this binary; the last, that the sources carry its proof.

### Specs

`sparkle spec` compiles spec files into one program and runs each `it` in a process of its own, as a broken contract, an overflow and `unreachable` stop the process they happen in ([docs/spec-design.md](spec-design.md)). `src/sparkle/specs.cr` rewrites the parsed files before the rounds; `src/sparkle/spec_runner.cr` runs the program.

| Sparkle, in a spec file | Becomes |
|---|---|
| `describe X do`, `describe "x" do`, `context` | nothing: its name comes before those of the examples in it |
| `it "name" do … end` | a method of a class made for the file, called by a generated `Main` when its argument is the example's number |
| `it "name" do \|done\| … end` | the same, with `done : Done`, an actor whose `ready` tells the runner |
| `pending "name"` | an example that is counted and not run |
| `x.should m(v)`, `x.should_not m(v)` | `x`, then `v`, bound once; the test; and a call that prints `file:line:col: expected …, got …` and exits 1 |
| `expect_raises { … }` | the block in a `begin`, and a failure when it reaches its end |
| `expect_stop("text") { … }` | the block; the runner wants an exit code other than 0 and `text` on standard error |

- **Words:** `describe`, `context`, `it` and `pending` are read so only at the top level, and `should` and `should_not` only before a matcher. In a program they are an error that names `sparkle spec`.
- **Files:** the files named, those under a directory named `*_spec.spk`, or `spec/`; with what they require they are one program. `FILE:LINE` selects the examples whose lines include `LINE`. Every `actor Main` of the program is left out, and the generated one added.
- **Types:** `eq` is `==`, so it follows *Comparing optionals* and *Comparing collections*, and a literal takes the subject's type. `be_close` is `(x - v).abs <= d`.
- **What a failure shows:** an argument written out of literals is shown as its source; other values as `"#{[x]}"` shows them. A class of the program without a `string` is shown by its name.
- **The body** may use `env`, and may raise, which fails the example.
- **An example fails** when its program exits with a code other than 0, crashes, is still running at the time limit (10 seconds, or `--timeout`), or ends before a `ready` it asked for. As many run at once as there are processors. The report lists the failures in order, with the output of each, though what was posted to `env.out` just before a failure may not have been written.
- **Not supported:** statements in a `describe` outside an `it`, `before_each`, tags, and matchers other than `eq`, `be_nil`, `be_true`, `be_false` and `be_close`. An `expect_stop` that is not the last statement of its `it` is an error.

### Format

`sparkle format` lays out `.spk` files in one way, Crystal's wherever Crystal has the same syntax ([docs/format-design.md](format-design.md) has every rule). It has no options.

- **Which files:** those named, and those under a directory named, or under the current one. Hidden files and directories, `.sparkle/` among them, are skipped unless named.
- **What it prints:** `Format FILE` for each file it changed. With `--check` it changes nothing, prints `FILE is not formatted` for each file it would change, and exits 1 if there is one.
- **What it may change:** space, blank lines and the last newline. It moves the source's tokens and writes none (`src/sparkle/formatter.cr`); the parser notes on a token what it is where its text does not tell, such as the `-` of `-1` (`Token#role`). The result is parsed again, and its tokens, comments and tree must be the source's, or the file is left alone.
- **A file that does not parse** is left alone, with its error; the others are formatted, and the exit code is 1.

### Lint

`sparkle lint [PATH...]` names what compiles and is probably a mistake, a line each, `FILE:LINE:COL: TEXT`, and exits 1 if there is a finding. It reads the files `format` would, as they were parsed: it does not compile, knows no types, and never runs z3. It has no options, and no way to switch off a rule ([docs/lint-design.md](lint-design.md) says why).

| Rule | Found | Not found |
|---|---|---|
| Local never read | `n = 1`, and `n += 1` whose value nothing uses | a name that starts with `_`; one of `a, b = …`; a parameter |
| Field never read | the same, for `@n`, in its type, a trait or module, or as `x.@n` | one with a `getter` |
| Private method never called | `def _name` that no file names, except inside itself | one that Pony's runtime calls, such as `_final`; one of a type that includes something from elsewhere |
| Same thing twice | both sides of a comparison, `&&` or `\|\|`; both branches of an `if`, `unless` or `? :` | sides that may differ: a float, a method that changes its object, or one that no file defines, other than `size` and `empty?`; what an example tests, `(a == a).should be_true` |
| Empty branch | an `if`, `elsif`, `unless` or `else` with nothing before what ends it | a `when` or a `rescue` |
| Example that tests nothing | an `it` with no `should` or `expect_…`, in it or in a method it calls; a `\|done\|` never used | a `pending` one |

- **One program at a time:** a private method may be called, and a field read, from another file. Give the directory that holds all of them. When a file is named, those beside it, and below, are read for the names they use.
- **By name:** `_step` in one type counts as called when any `_step` is. So the rules miss some mistakes, and do not invent any.
- **A file that does not parse** is reported, with exit code 1, and nothing else is, as what it uses is unknown.

## 7. Not in step 1

Macros (`record`, `getter!`, `property!`), methods inside an `enum`, calls with arguments but no parentheses (`puts "x"`), symbol literals, FFI, `let`/`embed` fields, generic method calls, reopening types.

## 8. Known semantic gaps

- Reading an assignment's value aliases the target, so `x = (y = consume z)` fails for an `iso` `z`. Assign, then `consume y`.
- An index, setter or field assignment cannot be used as a value (see *Assignment as a value*).
- A variable first assigned inside a branch or loop is scoped to that block, as in Pony.
- `ticks = 0` is an `Int32`, as in Crystal, so it will not compare with a `USize`. Write `ticks : USize = 0`.
- A named argument is primed by method name alone. If two types in a package each define `f` and only one primes its parameter `x`, then `f(x: 1)` is primed for both, and `ponyc` reports the call to the other.
- `x.@name` picks the private field whenever the enclosing type has an ivar of that name, so a type with `@out` cannot also read `env.@out`; it can read `env.out`.
- Each link of a chain of bare method names (`a.b.c`) costs one more round of type checking. The first round loads the standard library the package uses (about 2 s with `collections`); later rounds take under 0.1 s.
- A bare name is resolved once per position, so it cannot be a field for one caller and a method for another, for example in a generic method used with two types.
- In a generic type, a `ref` method that returns `this->T`, with `T` the type's parameter, is refused once it has a contract: the wrapper calls the body on `self`, which gives a `T`, and Pony does not take that for a `this->T`. `box->T` compiles, and so does `T` when it is `val` or `share`.
- In a `case`, a tuple pattern `{a, b}` compares against existing values; binding is written `{a : String, b : UInt32}`.
- A continuation line inside parentheses may not start with an operator; end the previous line with it instead.
- A field used as a receiver, `@items.push(next_item)`, is read after the arguments (see *Order of evaluation*), so an argument that reassigns that field changes which object the call reaches. Binding the field would break an `iso` field, which cannot be aliased.
- `def pop` and `def pop!` both become `pop`; `def empty?` and `def is_empty` both become `is_empty`. Defining both is an error from `ponyc`.
- A float within rounding of the largest `Int64` or `UInt64` converts without failing: `18446744073709551616.0.to_u64` saturates to `UInt64::MAX`, which turns back into the same float.
