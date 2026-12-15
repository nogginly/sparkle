# A reviewer with another solver

**Group:** [Certificates](../README.md#certificates)

A reviewer runs `sparkle verify-cert FILE . --solver cvc5 --binary app` on their own machine, with their own build of the same `sparkle` commit, and every step passes. The proof chain has three parts:

1. **The translation:** `sparkle` turns the sources into one query per check, and a query that is unsat means the check can't fail.
2. **The solver** says each query is unsat.
3. **The build** turns the sources into the binary, dropping exactly the listed checks.

**Question.** Which of the three has the reviewer now checked independently of your machine, and which do they still take on trust?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

For each part, ask: whose code ran it during the review?

</details>

<details>
<summary>Answer</summary>

- **The solver: independently.** cvc5 is a different program from the z3 you used, written by different people. Two solvers agreeing that a query is unsat is much stronger than one.
- **The translation: partly.** `derived` re-ran the prover on their machine, so your machine didn't produce the queries. But it was the same `sparkle` code, so a bug in the translation, a query that is unsat but says less than the check needs, comes out the same on both machines. They still trust `sparkle`'s prover to model Pony correctly. Reading its code, or another implementation, is the only check on that.
- **The build: not at all.** `--binary` says this binary is the one the certificate names, and nothing more. Builds aren't reproducible, so they can't rebuild and compare. They trust whoever built it, which is what a signature from a trusted builder is for. See [The same sources, built again](rebuild.md).

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
