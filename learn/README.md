# Learning Sparkle by question

Each page asks one question about how Sparkle works, then hides a hint and an answer behind folds. Commit to an answer before opening either; being wrong first is the point.

Every code block on these pages compiles, and every verdict an answer quotes from `sparkle prove` is checked by `spec/docs_spec.cr`. If the language changes and an answer goes stale, the specs fail.

```mermaid
flowchart LR
  M["Actors and messages"] --> B["Blocks, control flow and narrowing"] --> I["Integers and conversions"] --> K["Contracts"] --> Y["Capabilities and classes"] --> L["Loops and invariants"] --> A["Aliasing and sharing"] --> P["The prover"] --> C["Certificates"]
```

Take the groups in order. The first five, on actors, blocks, integers, contracts and capabilities, are about the language and need nothing from the others. Loops and invariants come next: they teach how a proof is built. Aliasing comes next: the prover's rules about arrays make sense only once you know when two names can be one array.

## Actors and messages

What posting a message promises, and what order messages arrive in.

1. [Posting a message, or holding a lambda](actors/posting-or-a-lambda.md): what `<~` leaves you.
2. [Two senders, one order](actors/causal-order.md): causal order.
3. [A count that reaches zero twice](actors/counted-twice.md): a race that depends on the thread count.
4. [Replies in any order](actors/replies-in-any-order.md): a sum doesn't care who answers first, and a list does.

## Blocks, control flow and narrowing

How a block is copied into its caller, and how a condition narrows an optional.

1. [A `next` that gives a value](blocks/next-with-a-value.md): why the block's type must be declared.
2. [A call that a `break` can end](blocks/break-ends-the-call.md): the type of a call's value.
3. [An assignment that must come first](blocks/assignment-first.md): narrowing and the order of evaluation.
4. [Two block parameters, one value](blocks/two-parameters-one-value.md): taking a tuple apart.
5. [Missing, or there and `nil`](blocks/missing-or-nil.md): `x[i]? || d` against `x[i]! rescue d`.

## Integers and conversions

Where integer arithmetic and conversions can fail, and which checks catch it.

1. [A division that overflows](integers/division-overflow.md): the one signed division that doesn't fit.
2. [A conversion that comes back unchanged](integers/sign-and-round-trip.md): why `to_u64` checks the sign as well as the round trip.
3. [A loop count from a negative number](integers/usize-of-a-negative.md): `.usize` against `to_usize`.
4. [A float that looks like an integer](integers/float-through-usize.md): why the prover's wrapping rule is for integers only.

## Contracts

What a contract can state, what it leaves out, and who answers for it when it fails.

**Rules and promises.** What each kind of clause is for.

1. [One rule across three fields](contracts/three-fields-one-rule.md): a type's rule against a field's.
2. [A rule broken for a line](contracts/a-rule-broken-for-a-line.md): when `maintains` has to hold.
3. [Rules at the door, or for life](contracts/rules-at-the-door.md): `expects` in a constructor against `maintains`.
4. [A `property` under `maintains`](contracts/property-and-maintains.md): a setter is a public method.
5. [A range on a type](contracts/range-on-a-type.md): constrained types and the prover.
6. [`expects`, or `nil`](contracts/expects-or-nil.md): a mistake against an answer.
7. [`rescue unreachable`, or a default](contracts/unreachable-or-a-default.md): a claim against a decision.
8. [Which half comes first](contracts/which-half-comes-first.md): a clause is code, and runs left to right.

**What the clauses leave out.** Programs that are proved, and wrong.

9. [A deposit that forgets](contracts/a-deposit-that-forgets.md): what is always true, against what this call did.
10. [Nothing unproved, and wrong](contracts/nothing-unproved-and-wrong.md): what “0 unproved” counts.
11. [True, and worth saying](contracts/true-and-worth-saying.md): could a wrong body break it?
12. [One clause, two methods](contracts/one-clause-two-methods.md): what a `_` method owes its caller.
13. [A clause with room in it](contracts/a-clause-with-room-in-it.md): an inequality that lets a bug through.
14. [No rule says that it finishes](contracts/no-rule-says-finish.md): never wrong, against done in the end.

**What was left alone.** `modifies`, and the fields nobody mentions.

15. [What a `drop` promises](contracts/what-a-drop-promises.md): how many is not which.
16. [The third item down](contracts/the-third-item-down.md): “and nothing else”.
17. [What `modifies` alone tells a caller](contracts/what-modifies-alone-says.md): “I touched it, and won't say how”.
18. [`old` in an index](contracts/old-in-an-index.md): which slot, read when.
19. [A field you forgot to mention](contracts/a-field-you-forgot.md): what silence means in each style.
20. [Caught at home](contracts/caught-at-home.md): a complaint about a caller that did nothing wrong.

**Between two parties.** Messages, interfaces, and code that is taken on trust.

21. [Two totals](contracts/two-totals.md): an `expects` on a message that reads the actor's state.
22. [Asking more, asking less](contracts/asking-more-asking-less.md): an interface's terms and an actor's own.
23. [A clause that changes hands](contracts/a-clause-that-changes-hands.md): which abstract method a clause belongs to.
24. [A label that is wrong](contracts/a-wrong-label.md): what `trusted` rests on.
25. [Two promises that cannot both hold](contracts/two-promises-that-cannot-both-hold.md): from a contradiction, anything.

## Capabilities and classes

What a reference lets you do with what you read through it.

1. [Children read through a `box`](capabilities/children-through-box.md): `this->` and why read-only carries down.

## Loops and invariants

How `maintains` on a loop or a block is proved, and what a proof may rest on.

1. [On entry, before the first pass](invariants/on-entry.md): the base case of a loop invariant.
2. [A counterexample that can never happen](invariants/unreachable-witness.md): the step is proved from any state the clause allows.
3. [Does `0 <= i` help?](invariants/redundant-bound.md): what the step actually uses.
4. [True at every pass, and still not proved](invariants/true-is-not-enough.md): inductive invariants.
5. [What a loop makes the prover forget](invariants/what-the-loop-changes.md): assigned versus untouched variables.
6. [A loop that runs up to `n` inclusive](invariants/less-or-equal.md): the top value.
7. [A block run twice](invariants/two-yields.md): one copy of the block per `yield`.
8. [A block run in a loop](invariants/yield-in-a-loop.md): start, end and between runs.
9. [A clause that is only checked when the block runs](invariants/each-and-size.md): no runs, nothing to check.
10. [Proved, assuming another method](invariants/proved-assuming.md): trusting a promise.
11. [A guarantee that rests on an unproved invariant](invariants/invariant-behind-a-guarantee.md): a kept check as a fact.
12. [A `break` that stops the unrolling](invariants/break-and-unrolling.md): what a path condition costs.
13. [The same clause at the end of the body](invariants/checkpoint-at-the-end.md): a checkpoint moves the base case.

## Aliasing and sharing

When can another reference change an array you hold?

1. [A returned array the callee also keeps](aliasing/returned-and-kept.md): why a fresh name isn't a fresh array.
2. [A call that never names the array](aliasing/call-that-never-names-the-array.md): why two parameters may be one array.
3. [Sizes survive an element write; contents don't](aliasing/sizes-survive-element-writes.md): what a write can and can't change.
4. [A `val` array sent to another actor](aliasing/val-sent-to-actor.md): many readers versus one writer.
5. [A call in the loop that never names the array](aliasing/a-call-in-the-loop.md): `box` limits your reference, not anyone else's.
6. [A primitive's call in the loop](aliasing/a-primitive-call-in-the-loop.md): a call that can reach no array.
7. [A field kept to itself](aliasing/field-kept-to-itself.md): why a getter shares an array it never changes.
8. [A field assigned once](aliasing/assigned-once.md): a constructor versus a method called once.

## The prover

What `sparkle prove` can show, and what it needs from you.

1. [Bounding the elements, not just the argument](prover/element-bounds.md): a precondition must bound the values used.
2. [A primitive that hands the array back](prover/primitive-that-returns-the-array.md): returning is a way of keeping.
3. [A conversion the prover cannot model](prover/unmodelled-conversion.md): kept checks are the facts dropped ones stand on.
4. [What `push` and `shift?` must say](prover/push-and-shift.md): the facts behind a proved buffer.
5. [A promise about one slot](prover/a-promise-about-one-slot.md): true clauses that leave something out.

## Certificates

What a certificate proves, what `verify-cert` checks, and what stays on trust. The first five pages run `sparkle` in a terminal session that the specs replay.

1. [The same sources, built again](certificates/rebuild.md): the proof and the binary are separate questions.
2. [A comment added after certifying](certificates/comment-line.md): a certificate is about exact bytes.
3. [A query that is unsat, but not the right one](certificates/forged-query.md): what `derived` adds.
4. [A certificate from a buggy `sparkle`](certificates/old-sparkle.md): when `derived` can't run.
5. [A signature over bytes, not meaning](certificates/exact-bytes.md): DSSE and re-serialising.
6. [A reviewer with another solver](certificates/another-solver.md): which parts of the chain they checked.
7. [The binary and the certificate, from two places](certificates/subject-and-signature.md): who, what and which binary.
8. [`gh attestation verify` and `verify-cert`](certificates/two-verifiers.md): why you need both.
9. [What a public log adds to a signature](certificates/transparency-log.md): Rekor.
10. [An edited statement inside a bundle](certificates/edited-bundle.md): unchanged versus right.

## Writing a question

- One question per page, in a group's folder, listed here in the order a learner should meet it.
- Shape: a short program, the **Question**, a "write your answer down" nudge, then a folded **Hint** and a folded **Answer**, then **Read more** links into `skills/sparkle/` and `docs/`.
- Ask for an explanation or a prediction ("why must it…?", "is it dropped?"), not for a choice.
- Keep the program the smallest that shows the point. A `crystal` block is compiled; a `text` block right after it is the program's exact output, and the program is run. A `prove` block anywhere below it lists lines that `--prove`'s report, or the build's summary, must contain. A `console` block below it is a terminal session run in a new directory `app` holding the program as `main.spk`: `$ ` lines are commands, `> ` lines continue them, and every other line must appear in what they print. Keep its commands portable between Linux and macOS: `perl` and `python3`, not `sed -i`.
