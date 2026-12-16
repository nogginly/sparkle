# An edited statement inside a bundle

**Group:** [Certificates](../README.md#certificates)

An attacker downloads nqueens' attestation bundle and edits the statement inside it, adding a third dropped check, so that a binary with that check removed looks certified.

**Question.** Which check catches it: `gh attestation verify`, `verify-cert`'s `derived` step, or both? Would your answer change if the added check really were droppable?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

What does each one compare the statement against?

</details>

<details>
<summary>Answer</summary>

`gh attestation verify` catches it, always. The Sigstore signature is over the statement's exact bytes (see [A signature over bytes, not meaning](exact-bytes.md)). Any edit, true or false, breaks it.

`derived` catches it only if the claim is false. It proves the sources again and checks that each listed check is droppable with the same queries. An added check that the prover can't drop fails there. An added check that *is* droppable from these sources passes `derived`: the claim is true, just not what was signed.

So the two answer different questions. The signature says the statement is unchanged; `derived` says it is right. An attacker who adds a true claim has forged nothing that matters to safety. But they have still produced a statement nobody vouched for, and the subject's binary still isn't one CI built. That is why a consumer runs both ([`gh attestation verify` and `verify-cert`](two-verifiers.md)).

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
