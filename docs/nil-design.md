# Nil: a design proposal

How Sparkle narrows an optional, `T?`, to `T`, as Crystal does, and how it prints `nil`. Today `x.nil?` is `(x is None)` and narrows nothing, so code that Crystal accepts fails in Sparkle, and `"#{nil}"` prints `None`. The decisions are settled; they are listed below. Three facts were checked first:

- Crystal 1.x was run on each case below, to settle what it narrows and prints.
- Pony 0.78.2 compiled each lowering in this note by hand, guards and tuples included.
- The translator already reads the types it needs from type-check rounds, as it does for `yield` and probes.

## What it looks like

```crystal
def label(x : Int32?) : String
  return "none" unless x        # x is Int32 from here on
  "#{x + 1}"
end

if v = cache.get(key)           # v is the value, not nil
  use(v)
end

while job = queue.pop?          # stops at the first nil
  run(job)
end

if a && b && a > b              # a and b both narrowed
  …
end

ok = x.nil? || x > 0            # x is narrowed after `||`
n = x || 0                      # Int32: the value, or 0
"[#{x}]"                        # "[nil]" when x is nil; Crystal prints "[]"
```

## What Crystal does

Run with Crystal on `x : Int32?` and a field `@v : Int32?`:

| Code | In Crystal |
|---|---|
| `if x … end` | `x` is `Int32` in the branch |
| `if @v … end` | `@v` stays `Int32?`: a field is not narrowed, since a call in the branch could change it |
| `if v = @v … end` | `v` is `Int32` |
| `return unless x`, then more statements | `x` is `Int32` after the guard |
| `unless x.nil? … end`, `if x.nil? … else … end` | `x` is `Int32` where it cannot be nil |
| `x && x > 2`, `x.nil? \|\| x > 2` | `x` is `Int32` on the right |
| `x \|\| 0` | `Int32` |
| `x.try { \|v\| v + 1 }` | `Int32?`: the block runs only when `x` is not nil |
| `"#{x}"`, `x.to_s` with `x` nil | `""`; `x.inspect` is `"nil"` |
| `x = nil` inside a narrowed branch | `x` is `Nil` from there on |

## How it works

Pony has no flow typing: only a `match` narrows. So each narrowing becomes a `match` whose pattern binds the value under a new name. Inside the narrowed region, reads of `x` refer to that name. The pattern needs `x`'s type without `None` written out, and the translator does not know types. A type-check round supplies them: it reports the printed type of each expression that a narrowing tests, as it already reports receivers' types.

```mermaid
flowchart TD
    A["if x … end"] --> R["Round: the type of x,<br/>(I64 val | None val)"]
    R --> Q{{"Does it hold None?"}}
    Q -- "no, it is Bool" --> B["A plain if"]
    Q -- "no, anything else" --> E["Error: an if needs a Bool or an optional"]
    Q -- yes --> M["match x | let spk_n1_x: I64 val => … else … end;<br/>reads of x in the branch become spk_n1_x"]
```

| Sparkle | Pony |
|---|---|
| `if x then A else B end` | `match x \| let x1: T => A' else B end` |
| `if a && b && a > b` | `match (a, b) \| (let a1: Ta, let b1: Tb) if a1 > b1 => A' else B end` |
| `if v = expr` | `match expr \| let v: T => A else B end` |
| `while v = expr` | `while true do match expr \| let v: T => body else break end end` |
| `return unless x`, then rest | `match x \| let x1: T => rest' else return end` |
| `x.nil? \|\| c` as a value | `match x \| let x1: T => c' else true end` |
| `x && c` as a value | `match x \| let x1: T => c' else false end` |
| `x \|\| d` | `match x \| let x1: T => x1 else d end` |
| `x.try { \|v\| e }` | `match x \| let v: T => e else None end` |
| `"#{x}"` where `x` may be nil | `match x \| None => "nil" \| let s: T => s.string() end` |

`A'` is `A` with reads of the narrowed local renamed. `T` is the subject's printed type with `None` removed. Several conditions joined by `&&` become one `match` on a tuple, with a guard, so the `else` branch is written once. The `||` and `&&` value forms test the left side only, as Crystal does.

**Rounds.** Each narrowing waits for the type of its subject, as a yielding call waits for its receiver's type. Until then it is lowered unnarrowed, as `if x isnt None`, so that the round still type-checks everything else. Most programs need no extra round: the field-or-method loop already runs at least one, and it decides every narrowing whose subject is not itself narrowed. A subject whose own type comes from another narrowing, such as `b = a` inside `if a`, waits one more round.

**Printing.** Interpolation already calls `string()` on each part, and the round already reports the receiver's type of every call. A part whose type holds `None` gets the `match` above; every other part is lowered as today.

## Decisions

1. **Truthiness.** Crystal treats every value except `nil` and `false` as true, so `if count` is always true for an `Int32`. Proposed: an `if`, `unless`, `while` or `&&` accepts a `Bool` or an optional, and anything else is an error. Pony requires a `Bool`, and such an `if` is usually a bug. An optional `Bool?` is an error too, because Crystal would treat its `false` as false while narrowing would treat it as present: write `x == true`.
2. **Fields are not narrowed**, as in Crystal: `if @v` tests `@v`, and the branch still sees `@v` as optional. Write `if v = @v`. In an actor this matters more, not less: `@v` is the actor's state, and the rule keeps a test and a later read from being mistaken for one atomic step.
3. **Guard clauses narrow the rest of the block**: `return`, `next`, `break` or `raise` with `unless x` or `if x.nil?`. This is Crystal's most common use of narrowing, so it is proposed for the first build.
4. **`&&` and `||` narrow their right side**, in conditions and as values. As a value, `x && c` is a `Bool` (`false` when `x` is nil), where Crystal gives `nil`. Pony's `&&` needs `Bool`s, and a `Bool` is what such code almost always wants.
5. **Assigning a narrowed local** in its region ends the narrowing there: reads after the assignment see the local itself, as optional. Crystal re-types the local to what was assigned. That is rare, and an error from `ponyc` points at the read; write a new name instead (`y = 10`). It is a real loss from Crystal: narrowing again after each such assignment, from the assigned value's type, costs one more round, and is the first thing to add when real code needs it.
6. **Helpers**: `x || default` and `x.try { … }`; no `not_nil!`, which is bad form in Crystal too: narrow with `if`, a guard clause or `case`. They are lowered as rules, not written in the prelude, because `T?` is a union, and a union has no methods to reopen.
7. **Printing**: `nil` interpolates as `nil`, and `x.string` is `"nil"` for `nil`; Sparkle has no `to_s` until step 6's `String` work. Crystal prints `""`, which hides a missing value; Sparkle keeps it visible, and `x || "-"` says what a missing value means where that matters.

## Not covered

- **`iso` and `trn` optionals.** Matching an `iso` aliases it, so the pattern cannot bind it as `iso`. Narrowing one needs `consume`, as in `if v = (consume x)`. The error comes from `ponyc`; a clearer one can follow when real code meets it.
- **Narrowing by type** other than `nil` (`if x.is_a?(String)`). `case x when s : String` covers it today, and `is_a?` can reuse this machinery later.
- **A narrowed name in errors.** `ponyc` reports a renamed read as `spk_n1_x`; messages print it as `x`, as copies of yielding methods print their locals without the `y1_` prefix.

## Building it

Proposed order, one change:

1. The spec section.
2. A position-based type report in `Ponyc::Session`, for expressions that are not call receivers.
3. Narrowing in `if`, `unless`, `elsif`, the ternary and `while`.
4. Guard clauses.
5. `&&` and `||`.
6. The helpers.
7. Printing.
8. The skill page, `limits.md`, and the prelude's `min?` and `max?` rewritten without their `case` workaround.

The `implementer` can take the specs, the docs and the prelude.

Built as proposed, in `src/sparkle/narrowing.cr`; the rules as built are in [step1-spec.md](step1-spec.md), *Nil*. The `implementer` wrote the specs, the example, the skill pages and the prelude's `min?` and `max?`.
