# What an element holds

For proving which value is where in an array. The four decisions at the end are accepted, and level 1 is built; the rules it follows are in [step1-spec.md](step1-spec.md), *Elements of arrays*. The trials were run on 2026-12-29.

## The problem, in one example

A ring buffer, from the first run of exercise 3. Its contracts speak of counts and bounds, and all 50 checks are proved. So are all 50 when `push` writes to the wrong slot:

```crystal
def ref push(item : T)
  expects @count < @capacity
  guarantees @count == old(@count) + 1

  if @slots.size < @capacity
    @slots << item
  else
    @slots[@head]! = item rescue unreachable   # should be @tail
  end
  @tail = (@tail + 1) % @capacity
  @count += 1
end
```

It is a cloakroom that counts its coats and does not look at the tickets. The clause that looks can be written today, and the running program checks it:

```crystal
guarantees @slots[old(@tail)]? is item
```

| | The program, run | `prove` |
|---|---|---|
| the right `push` | goes on | `not covered` |
| the wrong `push` | stops: `contract failed in Ring.push` | `not covered` |

So `prove` cannot tell them apart, and a model asked for "0 unproved" must delete the one clause that matters.

## What others do

Dafny and SPARK both prove this clause. They treat an array as a map from index to value: a write gives a new map, equal to the old one except at one index. There are three levels of claim.

| Level | The claim | A bug only it catches |
|---|---|---|
| 1. This slot | `@slots[old(@tail)]? is item` | writing to, or reading from, the wrong slot |
| 2. The other slots | every other slot is as it was | a `push` that also overwrites a neighbour |
| 3. The whole queue | the contents are the old ones, then `item` | any break in the order |

**Level 1 has a hole, and it is worth seeing.** This `push` keeps every clause above, and `pop` returns what was in the head slot:

```crystal
@slots[(@tail + 1) % @capacity]! = item rescue unreachable
@slots[@tail]! = item rescue unreachable
```

The program prints `1 4 3 4` for `1 2 3 4`. Only level 2 sees it.

Level 3 is usually stated with a *ghost*, a plain list that exists for the proof and is not in the program. Both languages have ghosts; Sparkle does not.

## The idea

The prover already keeps a history of each array's contents, for `all?`: made of these values, then one added, one replaced, some removed (`Change` in `prover.cr`). Level 1 asks that history a second question: what is at index `i`?

```mermaid
flowchart TD
  R["read index i<br/>of the contents now"] --> Q{{"What made<br/>these contents?"}}
  Q -->|"a[k] = v"| W["v if i is k,<br/>else ask the contents before"]
  Q -->|"push v"| P["v if i is the old size,<br/>else ask the contents before"]
  Q -->|"a branch"| J["each side's answer,<br/>under its condition"]
  Q -->|"nothing known"| U["an unknown f(i):<br/>the same i gives the same value"]
  style U stroke:#d97706,stroke-width:3px
```

Two things must be added to the history: the index of a write, and which end or place a removal took from.

| Change | Index `i` now holds |
|---|---|
| `a[k]! = v` | `v` where `i == k`, else as before |
| `push v`, `<<` | `v` where `i` is the old size, else as before |
| `pop!`, `clear` | as before, where `i` is below the new size |
| `shift!` | what `i + 1` held |
| `unshift v` | `v` where `i == 0`, else what `i - 1` held |
| `delete_at!(k)` | as before where `i < k`, else what `i + 1` held |
| anything else | unknown |

The unknown is a function, not a fresh value for each read, as today. That alone proves that two reads of `@xs[i]!` with nothing between them agree.

## What it costs

Written by hand as z3 questions, for the ring above, with an unknown capacity:

| Question | z3 says | Time |
|---|---|---|
| Level 1, right `push` | proved | 17 ms |
| Level 1, wrong `push` | counterexample | 21 ms |
| Level 2, right `push` | proved | 17 ms |
| Level 2, used by a caller after 16 calls | proved | 19 ms |
| Level 3, right `push`, no ghost | **gives up** | 0.7 s |

Starting z3 is most of each time. Solvers also have a theory of arrays, `select` and `store`; it took as long on each. The function is the better fit: it needs no "for all" at level 1, and it folds the history as `all?` does.

These are one method's questions, not a program's. The real cost is known only when it is built, so the 77 programs we compare before and after a prover change are to be timed too.

## The rules

1. **A clause may read an element**: `a[i]!`, `a[i]?`, `a.first?`, `a.last?`, in `expects`, `guarantees`, `maintains`, and inside `old`.
2. **`a[i]?` is nil** exactly where `i` is not below the size.
3. **`a[i]!` in a clause** raises when `i` is out of range, and the running program stops there. So the index is part of what is to be proved.
4. **`old(a[i]?)`** reads the contents, and `i`, as they were at the start.
5. **After a call** that may change the array, its contents are unknown but for what the `guarantees` say. A loop is the same: unknown but for its `maintains`.
6. **An array that others may hold** is forgotten on a write to any array it may be, as for `all?` now.
7. **`--prove` keeps** a check whose proof rests on the contents of an array another reference may change. This is the rule for sizes and `all?`.

Rule 7 is where a mistake would hurt: a check dropped on a false fact corrupts, and does not stop. It gets its own specs, each with a second reference that writes in between.

## `is` or `==`?

This `add` is right, and its clause fails:

```crystal
class Bag(T : val Equatable(T))
  def ref add(item : T)
    guarantees @s.last? == item
    @s << item
  end
end
```

```text
nan.spk:4:16: contract failed in Bag.add: guarantees @s.last? == item
```

The item was a NaN, which does not equal itself. A class may define `==` as it likes, too. So a prover that takes `item == item` for granted proves something false.

`is` asks whether they are the same value or object, which is what the clause means. For integers, `Bool` and enums the two agree.

`is` does not rescue the NaN, though: in Pony `nan is nan` is false, for a `Float64` and for a `T` that holds one. So `is` on a `T` is proved only where every type the program gives for `T` has values that are themselves: integers, `Bool`, `String`, enums and the program's own classes and actors. In a program with a `Bag(Float64)`, the clause is `not covered`.

## What it will not do

- **Level 2**, the other slots. See decision 3.
- **Level 3**, which needs ghosts, and proofs that a solver does not find alone.
- **Hashes.** `@h[k]?` is the same idea with keys for indices, but a key's equality is the program's own. Separate work.
- **The state of an object in an array**: `@accounts[i]!.balance` stays unknown. Which object it is will be known.

## Decisions

1. **How is an unknown array written for z3?** I recommend **a function of the index**, over the theory of arrays. It costs the same in the trials, and every fact stays free of "for all".

2. **What does `==` prove between two elements?** I recommend **only for integers, `Bool`, enums and `String`**, where a value always equals itself. For a `T`, a float or a class, `==` stays `not covered`, and the report says to use `is`.

   | | `is` for the rest | Assume `x == x` always |
   |---|---|---|
   | The NaN above | `not covered`, with `is` too | proved, and false |
   | A generic ring | needs `T : val` | needs `T : val Equatable(T)` |
   | What a reader must learn | when to write `is` | nothing |

3. **Level 2: now, later or never?** I recommend **later, as its own note**, which is now built, as [modifies-design.md](modifies-design.md). The solver is not the obstacle: 17 ms. The clause is. Said plainly, it compares the array with a copy of itself from before the call, so the *running* check would copy the whole array each time. The likely answer is a clause of its own, such as `changes @slots[old(@tail)]`, which the prover checks from the history, and a debug build checks by copying. That is new syntax, and deserves an example or two from real programs first.

4. **Which programs show it worked?** I recommend these, before it is called done:
   - the ring, with its two clauses: 0 unproved;
   - the two bugs, wrong slot in `push` and in `pop`: a counterexample at the clause;
   - the neighbour bug above: still proved, and the page on the prover says so;
   - the 77 programs: no proof lost, and the time compared;
   - random programs of writes and reads, each clause that is proved also run.

## What was built

Level 1, as the rules above say, and with it:

- `Array(T).init(v, n)`, and `all?` over an array of optionals: a collector's slots, `Array(USize?).init(nil, 8)`, need both.
- The overflow of `a[i]! += 1` and `x.n += 1`, which `prove` did not list.

The programs of decision 4: the ring has 0 unproved, for a `T` and an unknown capacity too; each wrong slot has a counterexample at its clause; the neighbour bug is still proved; no proof of the 77 programs is lost. They take 54 s in place of 80 s, as z3 now looks for the smallest counterexample for a second, not five. In random programs of writes and reads, over 600 claims that held on a sample were tried on 4,000 inputs each: none that was proved failed.
