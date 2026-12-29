# What a method leaves alone

Level 2 of [elements-design.md](elements-design.md): saying that the *other* slots of an array are as they were. The five decisions at the end are accepted, and it is built: the rules are in [step1-spec.md](step1-spec.md#modifies), and [what the build found](#what-the-build-found) is at the end. The trials were run on 2026-12-29.

## The problem, in one example

This `push` keeps its promise, and loses an item ([the page in `learn/`](../learn/prover/a-promise-about-one-slot.md) runs it):

```crystal
def ref push(item : Int32)
  expects @count < 3
  guarantees @slots[old(@tail)]? == item, @count == old(@count) + 1

  @slots[(@tail + 1) % 3]! = item rescue unreachable   # the neighbour's slot
  @slots[@tail]! = item rescue unreachable
  @tail = (@tail + 1) % 3
  @count += 1
end
```

1, 2 and 3 go in; 3, 2 and 3 come out; every clause is proved. The clauses say what the method did, and none says what it did *not* do. A removal firm's receipt lists the sofa delivered. It does not list the fence.

The missing clause cannot be written today. It has to compare the array with itself before the call, and `old(@slots)` is a type error, because it would be the same array.

**Fields have the same gap.** The vending machine of exercise 2 (set2, v2) spends nine clauses on saying that nothing happened:

```crystal
def ref cancel : String
  guarantees @state == State::Idle, @credit == 0, @returned == old(@returned) + old(@credit)
  guarantees @taken == old(@taken), @earned == old(@earned), @stock == old(@stock)
```

Its `coin` left them out. So a `coin` that also puts a tea into the empty machine breaks no clause of the class. The proof fails in `main` alone, whose script happens to cancel a sale that should have been refused.

## What others do

| | The claim |
|---|---|
| Dafny | `modifies this` says which *objects* may be written. For the slots of an array, a "for all" is written by hand: `forall i :: 0 <= i < a.Length && i != k ==> a[i] == old(a[i])` |
| SPARK | One equation: `Slots = (Slots'Old with delta Tail'Old => Item)`, the old array with one slot replaced. It says levels 1 and 2 together |

Both compare with the whole old array. Dafny never runs its clauses, so that costs it nothing. SPARK's can be run, and then the array is copied.

## The idea

A clause that lists what a method may change. What it does not list, the method leaves as it was:

```crystal
def ref push(item : T)
  expects @count < @capacity
  guarantees @slots[old(@tail)]? is item, @count == old(@count) + 1
  modifies @slots[old(@tail)], @tail, @count
```

For the prover this needs no "for all". It takes one slot that is not in the list, any slot, and asks what is there now and what was there before. Level 1 answers both from the history of the contents.

```mermaid
flowchart TD
  C["modifies @slots[k], @tail"] --> W{{"Who asks?"}}
  W -->|"the method itself"| M["Take any slot i other than k:<br/>is it what it was?"]
  M --> F["Take each field not listed:<br/>is it what it was?"]
  W -->|"a caller"| A["Slot k is unknown,<br/>but for the guarantees"]
  A --> B["Slot i is what it was<br/>before the call"]
  style M stroke:#d97706,stroke-width:3px
```

### Who gains

1. **The method itself.** The neighbour's slot becomes a counterexample at `modifies`. This is the main gain.
2. **A caller that the prover cannot follow into the method.** It already walks into a method of an object that the caller made itself, so there it needs no such clause. It does not for these, where it now forgets the whole array:

| Call | After `one(1)`, which sets slot 0, and `two(2)`, which sets slot 1, is slot 0 still 1? |
|---|---|
| on an object made in the caller | proved today |
| on the object itself, `one(1)`, `two(2)` | counterexample; proved with `modifies` |
| on a field, `@t.one(1)`, or a parameter | counterexample, with `modifies` too: the prover keeps no state of such an object, not even of a number in it |

## What it costs

**The prover.** Written by hand as z3 questions, for a ring of unknown capacity: the right `push` is proved; the neighbour bug has a counterexample; and a caller that sees only the clauses can prove that after 1, 2 and 3 go in, 1 comes out. All four questions together take 0.03 s of z3's time. Without `modifies`, the last has a counterexample.

**The running program.** The check copies the array before the call and compares after it. Per call of a method that writes one slot, in a debug build:

| Slots | No clause | `maintains @xs.all? { … }` | The copy, written by hand |
|---|---|---|---|
| 8 | 0.05 µs | 0.3 µs | 0.6 µs |
| 1,000 | 0.05 µs | 19 µs | 58 µs |
| 100,000 | 0.05 µs | 1.3 ms | 4.5 ms |

So it is about three times an `all?`, which we already accept. A `--release` build checks only `expects`, and `--prove` leaves out what it has proved.

## The rules

1. **`modifies`** follows `guarantees` in a `def`. It lists fields, `@count`; whole arrays, `@slots`; and slots, `@slots[i]`. An array parameter may be listed too, `xs` or `xs[i]`.
2. **Anything not listed is as it was**, when the method returns:

   | Not listed | What is promised |
   |---|---|
   | a slot of a listed `@slots[i]` | the same element, or still past the end |
   | an array | the same array, with the same slots |
   | any other field | the same value or object; the state of that object is not spoken of |

3. **A change is what can be seen at the end.** A slot that is written and then put back has not changed.
4. **An index is read at the end, as in `guarantees`.** So `old(@tail)` is where `@tail` was, and `result` may be used: a pool that hands out a free slot says `modifies @slots[result]`.
5. **The size** follows from the slots. With one slot `k` listed, an array grew by one, at `k`; shrank by one, at `k`; or kept its size. So a stack's `push` says `modifies @items[old(@items.size)]`, and its `pop!` says `modifies @items[@items.size]`.
6. **"The same"** is `is`, or two NaNs. In Pony `nan is nan` is false, so `is` alone would call an untouched NaN changed.
7. **After a call**, what is not listed is known as before, `all?` included. `--prove` keeps a check that rests on an array which another reference may change, as it does today.
8. **It cannot stand** in a trait or an interface, which has no fields to list; on a constructor, which gives every field its first value; or on a handler, whose end no caller sees.
9. **A place is a place in an array, not in a name.** Two parameters may be one array, and then `modifies xs[0]` lists `ys[0]` too, as in Dafny. Without this, no method that is given two arrays could keep its word.
10. **No `modifies`, no promise.** The clause stays optional, and `--strict` does not count it as the `guarantees` that a method owes: it says where, not what.

## What it will not do

- **Moves.** After `shift!`, `unshift` or `delete_at!`, every slot may hold something else, so only `modifies @slots` is true. Saying that all moved up by one is level 3.
- **Loops.** A loop that writes to an array makes its slots unknown afterwards, but for what its `maintains` says. A method that writes in a loop cannot have a slot-wise `modifies` proved; it is still checked when run.
- **The state of an object in an array or a field**, as in `@accounts[i]!.balance`.
- **Hashes.** An unlisted hash is the same hash; its entries are not spoken of.

## Decisions

1. **How is it said?** **A clause of its own, `modifies`**, as in Dafny and JML. The first proposal was `changes`, which no other prover uses, and which is a likelier name for a variable. `mutates` suggests changing an object in place, which `def ref` already says.

   | | `modifies @slots[old(@tail)]` | As SPARK: `@slots == old(@slots).with(old(@tail), item)` | As Dafny: an `all?` over the indices |
   |---|---|---|---|
   | Says levels 1 and 2 together | no, two clauses | yes | no |
   | Fields too | yes | no | no |
   | Easy to get wrong | no | no | yes: the range, the exception, `old` inside a block |
   | New in the language | a reserved word | a method that copies an array | `old` that copies an array |

   No `.spk` file in the repository or in the exercise runs uses `modifies` as a name.

2. **Does it speak of every field, or only of the arrays it names?** I recommend **every field**. `modifies @slots[old(@tail)]` on a method that also moves `@tail` reads as untrue. And the strength of a full list is that *forgetting is safe*: leave out `@stock`, and the prover asks why the stock changed. With arrays only, `coin` could still conjure a tea. The price is a longer line: a method that changes four fields lists four.

3. **Is a change a write, or a difference?** I recommend **a difference**, seen at the end. A running program can check it by comparing, wherever the write came from. Dafny counts writes, so a slot swapped and swapped back is an error there; ACSL, for C, counts differences.

   A reader of Dafny meets two more differences. There, a method without `modifies` may write to nothing that existed before the call; here it promises nothing. And Dafny reads the clause at the start, so `modifies @slots[@tail]` would mean the old tail there and means the new one here. The report of a slot that is not listed says so.

4. **What does a debug build do?** I recommend **copy and compare**, as measured above. The other way is to check nothing and leave it to `prove`. Then a wrong `modifies` would go unseen in every program that is not proved, and yet its callers rely on it.

5. **Which programs show it worked?** I recommend these:
   - the ring with `modifies` on `push` and `shift`: 0 unproved;
   - the neighbour bug: a counterexample at `modifies`, and the running program stops there;
   - the vending machine, with its nine "nothing happened" clauses replaced by `modifies`: 0 unproved; and a `coin` that restocks the machine: a counterexample at `modifies`;
   - a method that calls two others of its own object: slot 0 is still 1;
   - a pool's `modifies @slots[result]`, a stack's `push` and `pop!`, and an untouched NaN;
   - the 77 programs: no proof lost, and the time compared;
   - random methods with a random `modifies`, each run as well as proved.

## What the build found

1. **The programs of decision 5** behave as asked. The ring has 35 proofs and nothing unproved. The neighbour bug is a counterexample, `@slots may change elsewhere`, and stops the program. The vending machine without its nine clauses has 91 proofs and nothing unproved, and a `coin` that restocks it is `counterexample, @stock may change`. The 77 programs have the verdicts they had.
2. **Random methods, run as well as proved.** Some 2,500 clauses, on methods that write to two arrays, on methods that call those, and with both arrays the same one: no clause that was proved failed. Two builds with a fault put in on purpose gave 170 and 21 false proofs, so the trial can find one.
3. **"The same object" is not "the same contents".** The first build kept what it knew of an array in an *optional* field after a call that did not list the field. The clause promises only that it is the same array. A trial written to break the rule found it.
4. **Arrays that may be one.** A write to one array used to make the prover forget every other that might be the same. It now supposes, for each such pair, that they are one or are not, and only the slot written is in doubt.
