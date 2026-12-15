# Learning Sparkle by question

Each page asks one question about how Sparkle works, then hides a hint and an answer behind folds. Commit to an answer before opening either; being wrong first is the point.

Every code block on these pages compiles, and every verdict an answer quotes from `sparkle prove` is checked by `spec/docs_spec.cr`. If the language changes and an answer goes stale, the specs fail.

```mermaid
flowchart LR
  A["Aliasing and sharing"] --> P["The prover"]
```

Start with the first group: the prover's rules make sense only once you know when two names can be one array.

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
