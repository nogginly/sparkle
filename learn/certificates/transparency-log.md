# What a public log adds to a signature

**Group:** [Certificates](../README.md#certificates)

When CI attests a binary, Sigstore records the signing in Rekor, a public, append-only transparency log. The signature itself is made with a short-lived certificate bound to the workflow's identity.

**Question.** Suppose the workflow's signing identity were misused one day, say a compromised workflow signed a certificate for a doctored binary. What does the log let someone catch that a valid signature alone would not?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

A signature is checked one at a time, by whoever holds it. Who can see *all* the signatures an identity has made?

</details>

<details>
<summary>Answer</summary>

A valid signature only says "this identity signed this". It can't tell you what *else* that identity signed. A misused identity makes perfectly valid signatures.

The log changes that. Every signing is recorded, publicly, and nothing can be removed or rewritten. So:
- **Misuse is visible.** The project, or anyone monitoring the log, can list every attestation the workflow identity made, and spot one that no known CI run produced.
- **It can't be hidden later.** An attacker can't sign quietly and erase the evidence, since the log is append-only and its consistency can be checked.
- **Short-lived keys stay checkable.** The signing certificate lasts minutes. The log entry shows the signing happened while it was valid, so the signature can be checked long after the certificate expires.

The log doesn't *prevent* misuse; it makes misuse detectable. A signature is an alibi, and the log is the public record that lets someone check it.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
