# `gh attestation verify` and `verify-cert`

**Group:** [Certificates](../README.md#certificates)

CI attests each benchmark: `actions/attest` signs the binary's certificate through Sigstore with the workflow's identity. A consumer can run two commands:

```sh
gh attestation verify nqueens -R nogginly/sparkle --predicate-type https://github.com/nogginly/sparkle/certificate/v1
sparkle verify-cert sha256:….jsonl bench/savina/nqueens --binary nqueens
```

**Question.** Each command checks something the other can't. What does each one establish, and why does a consumer need both before trusting that nqueens' dropped checks were safe to drop?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

One answers "who built and vouched for this binary?", the other "does the claim hold?"

</details>

<details>
<summary>Answer</summary>

- **`gh attestation verify`** establishes *who*. GitHub's workflow on `nogginly/sparkle` signed a Sparkle certificate whose subject is this binary's hash, and the signature is valid and logged. It doesn't look inside the predicate: it can't tell whether the queries are unsat, or whether they belong to the sources.
- **`sparkle verify-cert`** establishes *what*. The sources match, every query is unsat, the prover derives the same queries from the sources, and this binary is the subject. It does not check Sigstore signatures: it says so and leaves them to `gh`.

You need both because each covers the other's gap. Without `gh`, anyone could write a certificate whose proof checks out, name *their own* binary as the subject, and you'd have no reason to believe that binary was built from those sources. Without `verify-cert`, you'd know CI vouched for the certificate, but not whether its proof holds; CI could have run a buggy `sparkle`. Together: a trusted builder made this binary, and the claim it made about it checks out.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md), [The binary and the certificate, from two places](subject-and-signature.md)
