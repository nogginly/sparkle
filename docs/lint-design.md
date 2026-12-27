# `sparkle lint`, and clauses that say nothing

Accepted. Both parts are built; *Clauses that say nothing* and *Lint* in [step1-spec.md](step1-spec.md) have the rules. The design covers code that compiles, runs and may even be proved, yet is probably a mistake. The trials below were run on 2026-12-27.

## The problem, in one example

```crystal
class Tank
  @level : USize = 0

  def ref fill(n : USize)
    expects n > 10, n < 5
    guarantees @level == 7
    @level = n
  end
end
```

`sparkle prove --strict` says `guarantees @level == 7: proved` and exits 0. It is not wrong: no `n` is both above 10 and below 5, so whatever is promised for such an `n` is true. "Every unicorn in this room is purple" is true as well. But the author learns nothing, and believes a great deal. Only a call to `fill` in the program shows that something is amiss.

A build is still safe, since `expects` is always checked when the program runs. The report is what misleads.

## Two kinds of finding, two tools

The trial wrote 15 rules and ran them on our 62 example, benchmark and library files, and on the 63 files of 15 exercise programs written by models. It then did the clause rules a second way, by asking z3.

| Finding | Seen by reading words | Seen by asking z3 |
|---|---|---|
| `guarantees true` | yes | yes |
| `guarantees result >= 0` on a `USize` | yes | yes |
| `expects @in_flight <= 5` where the type `maintains` it | yes, if spelled alike | yes |
| `expects @last_acked < 100`, which follows from two other clauses | no | yes |
| `expects n > 10, n < 5` | no | yes |
| `guarantees @max_in_flight <= 5` on a `_` method, where the type `maintains` it | **wrongly** reported, 5 times | rightly passed |

The last row settles it. `maintains` is not checked after a `_` method, so such a clause does real work: it tells the caller what the helper leaves true. A linter that matches words would have had the model delete it.

So the question decides the tool:

```mermaid
flowchart TD
  F["Something looks off"] --> Q{{"Does it depend on<br/>what a clause means?"}}
  Q -->|yes| P["sparkle prove<br/>asks z3"]
  Q -->|no| L["sparkle lint<br/>reads the syntax tree"]
  P --> P1["expects that cannot all hold<br/>clauses that say nothing"]
  L --> L1["unused locals, fields, helpers<br/>the same thing twice<br/>examples that test nothing"]
  style Q stroke:#d97706,stroke-width:3px
```

## Part 1: `prove` tells which clauses are empty

Two more questions for z3 for each method, asked from the facts `prove` already has: the types, `maintains` and `expects`.

1. **Can its `expects` all hold?** If not, everything proved of the method is empty.
2. **Does each clause say more than is known without it?**
   - An `expects`: does it follow from the types, `maintains` and the clauses before it?
   - A `guarantees`: would it hold *whatever the body did*? The fields, the result and any array the method was given take new, unknown values. If the clause must still hold, no body could break it.

The second question is the rule of thumb in the skill, "a useful clause is one that a wrong body would break", made into a check.

```text
tank.spk:4:11: the expects of Tank.fill cannot all hold: what is proved of it means nothing
tank.spk:5:16: guarantees @level == 7 of Tank.fill says nothing: it holds whatever the body does
producer.spk:46:29: expects @last_acked < 100 already follows from the clauses before it
```

A prototype asked 192 such questions of 67 programs, about `expects` and `guarantees`; it did not try the clauses of a type's or a loop's `maintains`:

| Programs | Findings | Of those, wrong |
|---|---|---|
| 52 examples and benchmarks | 0 | 0 |
| 15 by models | 16, all an `expects` that already holds | 0 |

Its first version had five wrong ones: it forgot that a method can change an array it is given. The real one needs a spec for each kind of value a method can change.

What it cannot see: a clause that the prover cannot model is passed over in silence, and a clause that says little, but something, is not reported.

## Part 2: `sparkle lint`

```text
sparkle lint [PATH...]     names each finding, exits 1 if there are any
```

It reads the same files as `sparkle format`: no compiling, no z3. It looks at a whole program at once, as a helper may be called from another file.

| Rule | Example |
|---|---|
| Local never read | `dead = 3` |
| Private method never called | `def _nobody` |
| Field never read | `@spare : Int32 = 1` |
| Same thing on both sides, or in both branches | `a == a`, `if x then f else f end` |
| Empty branch | `if ready?` with nothing before `end` |
| Example that tests nothing | an `it` with no `should` or `expect_…`; one with `\|done\|` that never uses it |

On the 125 files these found 4 problems, all of the last kind: `it "…" do |done|` around an `expect_stop`, which does not need `done`. The finished rules also see that `n += 1` alone reads nothing, and found 7 more in our own files, all true: counters and sums that no code looked at. On a file with each mistake planted they found every one. Two reasons for so few: the models had already run `check`, `spec` and `prove`, and our own files are reviewed.

Tried, and left out:

| Rule | Why |
|---|---|
| Unused parameter | 38 findings, nearly all in a test stand-in or a handler, whose message has a shape it does not choose |
| Code after `return`, `break` and the like | `sparkle check` already rejects it |
| `x == false` | needed when `x` is a `Bool?`; all 3 findings were such |
| `rescue` with nothing in it | both findings were meant |
| `ref` that is not needed | needs types; both findings were wrong |
| Style: names, length, complexity | the parser insists on some, `sparkle format` does the rest, and no one asked for more |

## Decisions

1. **Which half first?** I recommend **part 1**. It found 16 things to part 2's 4, and it closes a hole in what `proved` means. Part 2 is worth having, and is small.

2. **When does `prove` fail?** I recommend:

   | Finding | `prove` | `prove --strict` |
   |---|---|---|
   | `expects` that cannot all hold | exits 1 | exits 1 |
   | `guarantees` or `maintains` that says nothing | listed | exits 1, and the method does not count as stating a contract |
   | `expects` that already holds | listed | listed |

   The last is harmless: a repeated check costs a little time at run time, and some authors want to spell it out.

3. **Can a finding be silenced?** I recommend **no**: no comment to switch a rule off, and no configuration file. Each rule kept has an ordinary way out, such as deleting the line or using the value. A rule that needs a switch is a rule to drop.

4. **Is `lint` a command of its own?** I recommend **yes**, rather than warnings from `check`. A half-written program is full of unused things, and `check` should stay quiet until something is wrong.

## In steps

1. `prove`: the two questions, with a spec for each way a method can change a value; the report, `--strict`, and the skill's page on contracts.
2. `lint`: the six rules, one spec each that fires and one that must not; a run over the repository, the skill's examples and `learn/`; CI.

Each is a branch of its own.

## Left out until needed

- Fixing findings automatically.
- Rules that need types.
- Asking whether each clause is *used*: whether a proof would fail without it. z3 can say, and it would show which `maintains` carry the weight.
