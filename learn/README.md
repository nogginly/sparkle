# Learning Sparkle by question

Each page asks one question about how Sparkle works, then hides a hint and an answer behind folds. Commit to an answer before opening either; being wrong first is the point.

Every code block on these pages compiles, and every verdict an answer quotes from `sparkle prove` is checked by `spec/docs_spec.cr`. If the language changes and an answer goes stale, the specs fail.

```mermaid
flowchart LR
  L["Loops and invariants"] --> A["Aliasing and sharing"] --> P["The prover"]
```

Take the groups in order. Loops and invariants come first: they teach how a proof is built. Aliasing comes next: the prover's rules about arrays make sense only once you know when two names can be one array.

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

## Aliasing and sharing

When can another reference change an array you hold?

1. [A returned array the callee also keeps](aliasing/returned-and-kept.md): why a fresh name isn't a fresh array.
2. [A call that never names the array](aliasing/call-that-never-names-the-array.md): why two parameters may be one array.
3. [Sizes survive an element write; contents don't](aliasing/sizes-survive-element-writes.md): what a write can and can't change.
4. [A `val` array sent to another actor](aliasing/val-sent-to-actor.md): many readers versus one writer.

## The prover

What `sparkle prove` can show, and what it needs from you.

1. [Bounding the elements, not just the argument](prover/element-bounds.md): a precondition must bound the values used.
2. [A primitive that hands the array back](prover/primitive-that-returns-the-array.md): returning is a way of keeping.

## Writing a question

- One question per page, in a group's folder, listed here in the order a learner should meet it.
- Shape: a short program, the **Question**, a "write your answer down" nudge, then a folded **Hint** and a folded **Answer**, then **Read more** links into `skills/sparkle/` and `docs/`.
- Ask for an explanation or a prediction ("why must it…?", "is it dropped?"), not for a choice.
- Keep the program the smallest that shows the point. A `crystal` block is compiled; a `text` block right after it is the program's exact output, and the program is run. A `prove` block anywhere below it lists lines that `--prove`'s report, or the build's summary, must contain.
