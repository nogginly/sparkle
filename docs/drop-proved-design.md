# Dropping proved checks

A design for `sparkle build --prove`: a build that leaves out the run-time checks `sparkle prove` has shown cannot fail, and can write a certificate that says what was left out and why. Phases 1 and 2, `--prove` and the certificate, are built; the spec's *CLI* section has their rules. The decisions at the end are settled.

## What it does

```crystal
def sum_to(n : USize) : USize
  total : USize = 0
  i : USize = 0
  while i < n
    total &+= i
    i += 1
  end
  total
end
```

`i += 1` lowers to a call that tests for overflow, and `prove` reports it proved: inside the loop `i < n`, so `i + 1` fits.

| Build | `i += 1` becomes |
|---|---|
| `sparkle build` | `i = _SpkContract.add[USize](i, 1, "main.spk:6:5")` |
| `sparkle build --prove` | `i = i + 1` |

The program means the same either way. The second is faster, and relies on the proof instead of the test.

```mermaid
flowchart LR
  S["sources"] --> R["type-check rounds"]
  R --> P["prove, in the same process"]
  P --> K{{"check droppable?"}}
  K -->|yes| D["plain operator"]
  K -->|no| C["checked call, as today"]
  D --> L["lower and compile"]
  C --> L
  L --> B["binary"]
  P -.->|"--certificate"| T["certificate"]
  B -.-> T
  style K stroke:#d9822b,stroke-width:3px
```

## Rules

1. **Opt-in.** `build` and `run` take `--prove`. Without it nothing changes: every check stays, and z3 is not needed, so a program can always be shipped, only slower.
2. **z3 missing is an error.** With `--prove` and no z3, the build stops and says so. It does not quietly keep every check: the flag asked for proof, and a build that silently ignored it would mislead.
3. **Same build, same source.** The prover runs inside the build, on the source being compiled. No earlier report is reused, so a proof cannot go stale.
4. **What may be dropped:** integer arithmetic (`+ - * / %`, unary `-`, their assignments) and conversions (`to_u8` …); and, since phase 3, the checks of `guarantees`, of `maintains` after a method, and of a loop's or block's `maintains`. `expects` stays.
5. **When a check is droppable.** All of these hold:
   - every obligation for it is **proved** outright: not a counterexample, unknown, not covered, or "proved, assuming";
   - the method it is in was walked to the end, with no "not covered; the rest of M is not checked". A clause the prover cannot model, such as a callee's `expects` that reads another object's field, is one obligation, not covered; the walk goes on past it, so it keeps only its own check;
   - the proof does not read the size of a shared array. The prover assumes at entry that two fields hold different arrays; if they alias, a size it believes unchanged may have changed. An array no other reference can change is unshared: one that is `iso`, `trn` or `val`, or a `ref` field that never leaves its object (phase 4). The test: z3 is asked again with every fact that mentions a shared array's size symbol left out (a size the prover read from an input array, or one it forgot), and the claim must not mention one. Two literals, as in `1 + 2`, also keep their check, as the plain operator would leave their type to inference.
6. **Matching a proof to a check.** `prove` reads the program with its contracts as clauses, and `build` with them lowered, so the two are separate loads and a check is matched by name, not by node. A name is the operation and its node's kind (`Binary +`, `Unary neg`, `Call to_u8`), the file and position, and, for a node a yielding method's copy holds, the position it was copied from and the call it was copied into; the inliner numbers its copies, and the two loads need not number them alike. Several checks can share a name: `a + b + c` puts both `+` at the column where the expression starts. So a name is droppable only when **every** obligation with that name is proved, and then every check with that name is dropped. That is sound however the checks pair up.
7. **The build reports it**: `sparkle: dropped 12 of 31 checks (see .sparkle/bin/nqueens.prove.txt)`, with the full `prove` report written beside the binary.

`--prove` and `--release` are independent: `--release` optimises and drops `guarantees` and `maintains`; `--prove` drops what is proved. Both may be given: a loop's or block's `maintains` that is not proved then stays, as `5 - i` after a loop that `maintains i <= 5` is proved from it. A `guarantees` or a type's `maintains` may still go, as what rests on one that is not proved is `proved, assuming`, and keeps its own check.

## A certificate

`--certificate FILE` (which implies `--prove`) writes what the build relied on, so that someone else can check it without trusting the machine that built it.

### What it can honestly claim

A proof here has three parts, and each is trusted differently.

```mermaid
flowchart LR
  A["Sparkle's prover<br/>turns code into queries"] --> B["z3<br/>answers each query: unsat"]
  B --> C["the build<br/>drops those checks"]
  style A stroke:#d9822b,stroke-width:3px
```

- **The queries** can be checked again by anyone, with z3 or another solver such as cvc5. A query is a small SMT-LIB file whose answer must be `unsat`: "there is no state where this check fails".
- **The build** can be checked by hashes: these sources, with these flags and these tools, gave this binary, which dropped these checks.
- **The translation** from code to queries (the coloured box) is not checked by the certificate. It is Sparkle's prover, and a bug in it is a wrong query that a solver will still answer. This is the trust base, as in SPARK and Dafny, and it is why the prover's specs matter.

So the certificate is a **record that can be re-checked**, not a proof of the program by itself.

### What it holds

One file, `NAME.cert.json`: an [in-toto](https://github.com/in-toto/attestation) statement in a [DSSE](https://github.com/secure-systems-lab/dsse) envelope, the format of Sigstore and SLSA attestations. The envelope carries the statement as base64 bytes, with any signatures beside them:

```json
{"payload": "<base64>", "payloadType": "application/vnd.in-toto+json", "signatures": []}
```

The statement names the binary as its subject, and holds the rest as its predicate, with keys sorted so that the same build writes the same bytes:

```json
{
  "_type": "https://in-toto.io/Statement/v1",
  "predicate": {
    "checks": [
      {"file": "main.spk", "line": 6, "col": 5, "kinds": ["overflow"], "methods": ["C.sum_to"],
       "queries": ["(set-logic ALL)\n…(check-sat)\n"]}
    ],
    "flags": ["--prove"],
    "report": "<the full prove report>",
    "sources": [{"path": "main.spk", "sha256": "…"}],
    "tools": {"ponyc": "0.78.2", "sparkle": "<git commit>", "z3": "4.13.0"}
  },
  "predicateType": "https://github.com/nogginly/sparkle/certificate/v1",
  "subject": [{"name": "nqueens", "digest": {"sha256": "…"}}]
}
```

The sha256 of the statement's bytes is the certificate's digest: one value names the whole build. `--sign KEY` adds a DSSE signature made with an SSH key, so that it says who built it; `ssh-keygen` checks it, and GitHub publishes each user's public keys at `github.com/USER.keys`.

A signature covers the payload's bytes as they travel, not their meaning. A verifier checks it before parsing, and nothing rebuilds the bytes from parsed JSON, so no canonical encoding is needed: a tool that re-serialised the statement, with its keys in another order, would break the signature of a genuine certificate. DSSE signs a pre-authentication encoding, `DSSEv1 LEN TYPE LEN PAYLOAD`, so that a signature for one payload type cannot be taken for another.

### Checking one

`sparkle verify-cert FILE [PATH] [--binary FILE] [--solver cvc5] [--signers FILE]`, with the sources at `PATH`:

1. Read the envelope, and require an in-toto statement whose predicate is a Sparkle certificate.
2. Hash the sources at `PATH` (default `.`), and compare; a `.spk` there that the statement does not list also fails.
3. Print the `trusted` methods the statement lists, and run every query on the solver and require `unsat`.
4. Derive the proof again: prove the sources with this `sparkle` and require each listed check, with the same queries. Only when the statement names this `sparkle`'s commit.
5. With `--signers`, check that some signature is by a listed signer, and name them.
6. With `--binary`, hash the binary and compare with the subject.

It reports each step, and exits 1 on any mismatch. Step 3 is the one that does not trust the builder's z3; step 4 the one that does not trust the builder's `sparkle`. Without step 4, an unsat query that is not the sources' own, such as `(assert false)` with its hashes made to match, would pass, since nothing else ties the queries to the sources.

The steps answer different questions, so they are reported apart:

| Steps | Question | When they pass |
|---|---|---|
| 1 to 4 | Do these sources carry this proof? | The checks the certificate lists can be dropped from these sources |
| 5 | Who vouches for it? | Someone in the signers file signed this statement |
| 6 | Is this the binary that was certified? | The binary is the one built with them dropped |

Signing and deriving complement each other. A signature says who to hold to account, not that the proof is right; deriving shows the proof but needs `sparkle`. So a CI job can build with `--certificate`, run `verify-cert` with deriving, and then add its signature with `sign-cert`: a consumer then checks the signature and hashes with `ssh-keygen`, `jq` and `sha256sum`, and the queries with any solver, trusting CI's run of `sparkle` but not whoever built the binary. CI does this with GitHub's attestations instead of an SSH key (spec *CLI*, "Attestations"): `actions/attest` signs each benchmark's statement with the workflow's identity through Sigstore, so no key needs keeping, and `gh attestation verify` checks it.

A binary is not expected to match after a rebuild elsewhere. Two builds on one machine with the same tools give the same bytes, with or without `--release`, but a different `ponyc`, LLVM or system library changes them. So a mismatch at step 4 says only that this binary is not the certified one: use the certified binary, or build again with `--certificate` and keep the new certificate with the new binary.

## Risks

- **A prover bug becomes a wrong answer.** Today it gives a wrong report; with `--prove` the check is gone. Mitigations: only "proved outright" is dropped; CI builds and runs every example and benchmark with and without `--prove` and compares the output; the queries in a certificate can be checked by a second solver.
- **Little to drop at first.** On today's benchmarks few checks are proved: nqueens has 2 of 9, because nothing states that a column is below the board's size. The gain comes as programs carry `expects` and `maintains`; the flag makes that work pay.
- **Build time.** `prove` adds seconds: about 8 for the bounded buffer. That is paid only with the flag.

## Phases

1. **`--prove`** on `build` and `run`, dropping arithmetic and conversion checks under the rules above, with the summary line and the report. Built.
2. **`--certificate FILE`** and `sparkle verify-cert`. Built, as a DSSE envelope whose statement names a check as `--prove` does, and lists its kinds and methods; with deriving, and SSH signing (`--sign KEY`, `--signers FILE`).
3. **Contract clauses**: a proved `guarantees`, `maintains` after a method, or a loop's or block's `maintains`. `expects` stays, as a caller outside the program can break it; a private method's `expects` could go when every call is proved. Built. The contracts pass, which runs as the sources are read, leaves out a clause whose name is droppable; a clause in a yielding method is named where it is written, so every copy goes or none. A proof "assuming" another method's promise is not used, though that promise's check stays: the prover counts a yielding method among those that keep a type's `maintains`, and the contracts pass does not check it after one.
4. **Aliasing**: let checks that read sizes go, when the array is unshared. Built. Capabilities settle most: an `iso` or `trn` array has no other writable reference, and a `val` one cannot change. A `ref` field is unshared when every use, in every method of its type, is the receiver of a call, an index or `<<`, or an assignment of a new array; the local a yielding method's copy binds its receiver to counts as the field, so its uses must be the same. The size the prover gives an array after a call that may change it is shared unless the array is unshared, as is the size after a call that may change the object. A shared array's size is safe too until something runs: a call, a change to an array, or an operation the prover does not model. `Board.safe?` in nqueens reads a `box` board in a loop of comparisons, so `row - r` is proved from `r < board.size`. The walk marks each obligation with whether anything has run; a loop's pass that runs something marks its earlier obligations after the fact, as the next pass follows it.

   ```mermaid
   flowchart TD
     A[array read by a proof] --> B{{"iso, trn or val?"}}
     B -- yes --> U[unshared: size may be relied on]
     B -- no --> C{{"ref field?"}}
     C -- no --> R{{"has anything run before the check?"}}
     C -- yes --> D{{"every use a call, index, << or new array?"}}
     D -- yes --> U
     D -- no --> R
     R -- no --> U
     R -- yes --> S[shared: proof must stand without its size]
     style U stroke:#2a2,stroke-width:3px
     style S stroke:#c22,stroke-width:3px
   ```

Separately, and needing no solver: a block's start-of-run check repeats the previous run's end-of-run check with nothing in between, so only the first run's is needed.

## Decisions

1. **The flag is `--prove`**: it says what the build does. `--drop-proved` was the alternative.
2. **z3 missing with the flag is an error.** A warning and a build with every check kept was the alternative.
3. **The certificate holds re-checkable queries and hashes.** z3's own proof objects, which a separate checker could verify and so close the solver out of the trust base, were set aside for their size and work.
