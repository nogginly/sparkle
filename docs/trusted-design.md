# `trusted`: a contract for code the prover cannot see into

For wrapping a library that states no contract, or too little. The four decisions were accepted, and all of it is built: the rules as they stand are in [step1-spec.md](step1-spec.md#trusted-methods). The trials below were run on 2026-12-27, before it was.

## The problem, in one example

```crystal
require "random"

class Cup
  @rand : Rand = Rand.new(7, 0)

  def ref roll : USize
    guarantees result >= 1, result <= 6
    @rand.int(6).usize + 1
  end
end
```

`Rand` is Pony's, and says nothing that `prove` can read. We know that `int(6)` gives 0 to 5. The prover does not:

```text
main.spk:7:16: guarantees result >= 1: counterexample
main.spk:7:29: guarantees result <= 6: counterexample
main.spk:8:5: overflow: counterexample
main.spk:19:13: overflow: proved, assuming Cup.roll
```

The caller, at line 19, is served well enough. The wrapper is not: it can never be proved, so `prove` exits 1 for ever, and a real fault has three permanent neighbours to hide among.

There is a way out today: test the answer in the body.

```crystal
n = @rand.int(6).usize + 1
return 1 if n < 1 || n > 6
n
```

Now both clauses are proved, and so are the callers. But the overflow in `+ 1` stays, and a wrong library is papered over with an invented 1 instead of being caught.

## The idea

```crystal
trusted def ref roll : USize
  guarantees result >= 1, result <= 6
  @rand.int(6).usize + 1
end
```

It is a customs seal: the officer at the next border reads the label and does not open the crate. Someone has to answer for the label.

Prusti, for Rust, has the same mark, `#[trusted]`, and its manual warns what a wrong label does: a function trusted to ensure `42 == 23` lets the caller prove `1 == 2`. Dafny offers a remedy, in `/testContracts`: it checks the contracts of outside code when the program runs.

**Sparkle can do that by default, as every clause can already run.** So the proposal is *trusted by the prover, checked by the program*:

```mermaid
flowchart TD
  C["A caller of roll"] --> R["roll runs"]
  R --> Q{{"Do its guarantees hold?<br/>checked in every build"}}
  Q -->|yes| P["the caller goes on,<br/>and what was proved of it is true"]
  Q -->|no| X["the program stops at roll,<br/>naming the clause"]
  style Q stroke:#d97706,stroke-width:3px
```

A caller's proof then rests on nothing unverified. It never runs with a false label, since the program has stopped by then.

## Why "in every build" matters

`--release` drops `guarantees`. Here is a wrapper whose clause is wrong: it promises 1 to 6 and may give 0. Its caller computes `n - 1`.

| Build | What happens today at the 0 |
|---|---|
| debug | stops in the wrapper: `contract failed in Dice.roll: guarantees result >= 1` |
| `--release` | stops one step later, in the caller: `arithmetic overflow` |

The release build is saved only because `--prove` keeps every check whose proof says `assuming`. If a caller of a trusted method lost its check, and the clause was not checked either, `n - 1` would wrap round to 18,446,744,073,709,551,615 and carry on.

So one of the two checks must stay. Keeping the wrapper's is better: there is one wrapper and there are many callers, and the message names the culprit.

## The rules

1. **Where:** before `def`, in any form that may have `guarantees`. It needs a contract: a `trusted def` with no `expects` or `guarantees` is an error.
2. **The body** has no obligations of its own: overflows, `expects` of what it calls and its `guarantees` are listed as trusted, not as unproved, unless the prover can prove them. Their checks stay when the program runs.
3. **Its `guarantees`**, and its type's `maintains` after it, are checked in every build, `--release` included.
4. **Callers** prove the method's `expects` as always, and may use its `guarantees` as proved. The report names the method, and `--prove` may drop their checks.
5. **What stays an obligation in the body:** `maintains` before a call that relies on it. No check runs there, so nobody would catch a false one. In a trial, a body that broke the rule and then called another method of its type made that method's proof worthless. Where the prover cannot follow the body, the type's other methods say `assuming`, as today.
6. **`guarantees` that cannot all hold**, such as `42 == 23`, are reported, and `prove` exits 1.

The report:

```text
main.spk:7:16: guarantees result >= 1: trusted, checked when it runs
main.spk:19:13: overflow: proved, trusting Cup.roll
5 proved, 0 proved assuming, 0 unproved (…), 3 trusted, 1 wrapping
trusted: 1 method, Cup.roll
```

A certificate lists the trusted methods and their clauses, so that whoever reads it knows which labels were not opened.

## How it could be abused

A model told to satisfy `prove --strict` once renamed `run` to `_run` to escape it. `trusted` is a far better escape: mark everything, and `prove` is content. Three things stand against that:

- the last line of the report counts and names the trusted methods;
- a `trusted` that is not needed, as everything in the body is proved without it, is reported, and fails `--strict`;
- `--strict` accepts `trusted` only on a method that calls something outside the program, which is what it is for.

The third is a rule about purpose. Our 52 programs have 197 checks that `prove` cannot settle, yet only 11 of our files use a library at all; "the prover is not clever enough" must not become "trusted".

## Decisions

1. **Who carries the risk?** I recommend that **the program does**: the clauses are checked in every build, and callers count as proved.

   | | Checked in every build | On trust alone, as Prusti |
   |---|---|---|
   | A wrong clause | stops the program at the wrapper | anything may happen in callers |
   | Callers | `proved`, and may lose their checks | `assuming`, and must keep them |
   | Cost | the clause runs at each call: trifling for `result <= 6`, a pass over the array for `all?` | none |

   A warning for a costly clause would be one more thing to silence, and nobody can tell what is costly for every program. So the clause's own line in the report says it instead, with no effect on the exit code: `trusted, checked when it runs, by going through the whole array`.

2. **What is it called?** I recommend **`trusted`**: Prusti uses the word for this, and it says who is taken at their word. `unsafe` says the opposite of what happens here, as the program is as safe as before.

3. **Methods, or blocks too?** I recommend **methods only**. A block would need a place for its contract and a name for the report; a method has both. Moving three lines into a method is little work, and gives the library one door instead of many.

4. **Does `--strict` limit where it may stand?** I recommend **yes**: only on a method that calls something outside the program. Without `--strict` it may stand anywhere, and is listed.

## What building it found

Three faults in what was there already, each of which let `--prove` drop a check that could fail. They were mended first:

- A method that broke its type's `maintains` and then raised was neither checked nor proved. It is now held to the rule at each point where an error can leave it.
- A `rescue` saw a local object's fields as they were before a call that the prover could not follow.
- `--release --prove` dropped a loop's `maintains` that was not proved, along with the checks proved from it. Such a clause now stays, for the reason above: a proof may rest on a clause that is false only if the program stops at it.

## In steps

1. The spec, the parser, and the checks in every build.
2. `prove`: the verdicts, the count, the three guards, and what `--prove` may drop.
3. Certificates: the list, and `verify-cert` printing it.
4. The skill: when to use it, with the `Cup` above; and one page in `learn/` on a wrong label.

Steps 1 and 2 belong in one branch, as either alone would mislead. Steps 3 and 4 can follow in the same one or the next.

## Left out until needed

- **Contracts for a library's own methods**, without a wrapper, which Prusti calls external specifications. It suits many calls to one library, but the check has to run at each call.
- **A trusted message handler.** It cannot have `guarantees`; let it call a trusted method.
- **A reason beside the mark.** A comment does that.
