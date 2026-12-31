# Saying that an array is sorted

For proving that a search finds what is there. The four decisions at the end are accepted, and it is built; the rules it follows are in [step1-spec.md](step1-spec.md), *An array in order, and what is in it*. The trials were run on 2026-12-31, before it was built.

## The problem, in one example

A sorted set, from the first run of exercise 9. Its binary search is proved: every index, every sum, and where it stops. So is this `add`, which is wrong:

```crystal
def ref add(x : Int64) : Bool
  i = place(x)
  return false if i < @items.size && @items[i]? == x
  @items << x      # should be put at i
  true
end
```

It is a librarian who looks up the right shelf, then leaves the book by the door. Nothing in the program says that the books are in order, so nothing is broken.

Two clauses would say what the class is for. Neither can be proved today:

| Clause | The program, run | `prove` |
|---|---|---|
| "`@items` rises, with no repeats" | needs a loop written by hand | `not covered` |
| `guarantees result == @items.includes?(x)` | checked | `not covered` |

## Which order?

The clause must say. A set wants "rising, no repeats", a leaderboard "highest score first". Neither Dafny nor SPARK has "sorted" in the language: the order is the comparison that you write.

| | Dafny | SPARK |
|---|---|---|
| Spelled out | `forall i, j :: 0 <= i < j < \|a\| ==> a[i] <= a[j]` | `for all I in A'Range => (if I /= A'First then A (I - 1) <= A (I))` |
| Falling; no repeats | `>=`; `<` | `>=`; `<` |
| Any order | `SortedBy(lessOrEqual, xs)` | a generic package that takes `Less` |

Both warn that not every comparison is an order. In rock, paper, scissors each beats its neighbour, and the first loses to the last. Dafny's `MergeSortBy` asks for a proof that yours is a total order. SPARK's library says in a comment that `Less` should be transitive, or its lemmas may contradict each other.

## Neighbours, or every pair?

"Each item is below the next" is cheap to check when the program runs. A binary search needs "each item is below *every* later one". The second follows from the first, one step at a time along the array, and a solver does not take those steps by itself. SPARK's library has a lemma for it, `Lemma_Transitive_Order`, which the programmer calls.

Sparkle can do without the lemma. For `<`, `<=`, `>` and `>=` on integers the step is always sound, so the prover may take it unasked:

```mermaid
flowchart TD
  C["maintains sorted, by neighbours"] --> Q{{"Is the block a, b compared<br/>by < <= > >= on integers?"}}
  Q -->|yes| P["taken as given:<br/>any two items the method reads<br/>are in that order"]
  Q -->|no| N["not covered,<br/>and checked when it runs"]
  P --> S["proved at the end:<br/>any two neighbours<br/>are in that order"]
  style P stroke:#d97706,stroke-width:3px
```

## What it costs

Written by hand as z3 questions, for the sorted set, with a limit of 5 s each:

| Question | With "for all" | Only at the places read |
|---|---|---|
| Neighbours give every pair | **gives up**, 5 s | taken as given |
| Insert at `place(x)` keeps the order | proved, 22 ms | proved, 17 ms |
| `x` is nowhere else, from every pair | proved, 14 ms | proved, 17 ms |
| `x` is nowhere else, from neighbours | **gives up**, 5 s | |
| The wrong `add` above | counterexample, 131 ms | counterexample, 18 ms |
| Insert one place too far | **gives up**, 5 s | counterexample, 22 ms |
| `result == includes?(x)` | | proved, 43 ms |
| the same, for a wrong `includes` | | counterexample, 17 ms |

"Only at the places read" leaves "for all" out. The order is stated for each two indices that the method or the clause reads, which are few. It never waits for a timeout, and a wrong program gets a counterexample and not `unknown`. That is what someone fixing a program needs.

Its price is that a proof needing an index that nobody reads is missed. The report then shows a counterexample that cannot happen, and a clause naming the index puts it right.

## The rules

1. **A clause may say that an array is sorted**, in `expects`, `guarantees` and `maintains`, with the comparison in a block.
2. **It is checked by neighbours** when the program runs. An empty array, and an array of one, are sorted.
3. **The prover takes it for every pair** when the block compares its two parameters by `<`, `<=`, `>` or `>=`, on integers. Any other block is `not covered`.
4. **A change keeps the order** when the prover can show it for the neighbours it made: `insert!`, `<<`, `unshift`, `a[i]! = v`, and removals.
5. **`includes?(x)` in a clause** means that some index holds `x`. It is proved for integers, `Bool`, enums and `String`, as `==` between elements is.
6. **After a call** that may change the array, the order is forgotten but for what its clauses say. A loop is the same.
7. **`--prove` keeps** a check whose proof rests on an array that another reference may change, as for sizes and `all?`.

A check walks the whole array, so a `maintains` makes each `add` and each `includes?` as slow as the array is long until it is proved. `--prove` drops it when it is, and `--release` drops it regardless.

## What it will not do

- **Say that nothing was lost.** An `add` that empties the array leaves it sorted. "The same items as before, and `x`" is level 3 of [elements-design.md](elements-design.md), which needs ghosts. `modifies` and the size catch part of it.
- **Prove `sort_in_place`.** Its result could be taken as sorted, as the prelude's own promise. The trial of "append, sort, still no repeats" was proved in 23 ms, but with a "for all" and a permutation. Later, if programs need it.
- **Your own comparison**, and so the rock, paper, scissors problem.

## Decisions

1. **How is it written?** I recommend **`sorted?` with a block**, a new method of the prelude's `Enumerable`:

   ```crystal
   maintains @items.sorted? { |a, b| a < b }              # rising, no repeats
   maintains @items.sorted? { |a, b| a.score >= b.score } # highest first
   ```

   | | `sorted? { \|a, b\| a < b }` | `(1...@items.size).all? { \|i\| … }` |
   |---|---|---|
   | Order | the block | the block |
   | Items | cannot be nil | `(@items[i - 1]? \|\| 0) < (@items[i]? \|\| 0)`, as a clause may not say `@items[i]!` |
   | Says more than "sorted" | no | yes: "all before `lo` are below `x`" |
   | Known from | Rust's `is_sorted_by`; Crystal's `sort` takes the same two parameters, though it has no `sorted?` | Crystal, and the `for all` of Dafny and SPARK |
   | Today | both lines above work when run, with the method added | does not compile: a range has no `all?` |

   [contracts-design.md](contracts-design.md) expected the second form, and I had suggested it too. The nil is what changed my mind. The two do not exclude each other: ranges with `all?` may follow when a program needs to speak of part of an array.

2. **Must the block be given?** I recommend **yes**. `sorted?` alone would have to mean `<=`, and a reader of a set's clause would not learn that repeats are out.

3. **"For all", or only the places read?** I recommend **only the places read**, for the reasons in the table of costs.

4. **What is built first?** I recommend **integers compared directly, with `includes?`**, which is exercise 9. Then a field, as `a.score >= b.score`: the program can check it at once, but the prover does not know the state of an object in an array, so the proof is separate work. It is done when:
   - the sorted set, with `insert!` and both clauses, has 0 unproved;
   - the `add` above, the insertion one place too far, and an `includes?` that forgets to look at what it found have a counterexample each;
   - no proof of the saved programs is lost, and the time is compared;
   - random programs of changes and searches are tried, and each clause that is proved also holds when run.

## What was built

As the rules say, for integers compared directly, with `includes?` followed in code as well as in clauses.

The programs of decision 4: the sorted set, with `insert!`, has 0 unproved of 27; each of seven wrong versions has a counterexample, the `add` above among them. Of 99 saved programs only exercise 9's result changed: its `includes?` has a counterexample in place of `not covered`, as its class does not say that the array is sorted. The time is the same.

In 1,350 random methods, 397 claims about order, `includes?` and elements were proved, and each was then tried on up to 3,000 inputs. One failed, and showed an older mistake: `prove` took the answer of an inlined `any?`, `all?` or `includes?` to be true. That is mended.
