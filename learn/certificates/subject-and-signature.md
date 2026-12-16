# The binary and the certificate, from two places

**Group:** [Certificates](../README.md#certificates)

The certificate's subject lists one thing: the binary, by name and sha256. You download the binary from one place and its certificate from another, and the certificate's signature checks out.

**Question.** Which step tells you the two belong together? And what can a valid signature *not* tell you?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

A signature answers "who said this?". What does it say about whether it's true?

</details>

<details>
<summary>Answer</summary>

The `binary` step, `verify-cert FILE . --binary PATH`: it hashes the file and compares the hash with the subject's. Nothing else links them, since the binary carries no reference to its certificate.

A valid signature tells you two things: who made the statement, and that it hasn't changed since. It can't tell you:
- **that the statement is true.** The signer may have run a buggy `sparkle` (see [A certificate from a buggy `sparkle`](old-sparkle.md)), or simply been wrong. The `sources`, `queries` and `derived` steps are what check the claim.
- **that these are the sources you have.** The signature covers the sources' *hashes*. You still need the `sources` step against your checkout.
- **that the binary in your hand is the subject.** That is the `binary` step's job.

So the steps answer separate questions: who (signature), what (sources, queries, derived) and which binary (binary). You need all three before you rely on the dropped checks.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
