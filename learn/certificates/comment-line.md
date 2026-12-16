# A comment added after certifying

**Group:** [Certificates](../README.md#certificates)

Every page in this group uses the same program. `sparkle build` drops the check on `xs.size - 1`, and `--certificate` records why: the sources by hash, one SMT query per dropped check, and the binary by hash, in a DSSE envelope.

```crystal
primitive P
  def last(xs : val Array(USize)) : USize
    return 0 if xs.size == 0
    xs.size - 1
  end
end

actor Main
  def self.new(env : Env)
    P.last([1, 2, 3])
  end
end
```

**Question.** The certificate lists the dropped check at `main.spk:4:5`. You add a comment line above it, then build again without `--certificate`. Which of `verify-cert`'s steps fail against the edited sources? And is the new binary any less safe?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Which steps look at the sources' bytes, and which at the check's position?

</details>

<details>
<summary>Answer</summary>

Two steps fail:
- **`sources`**: the file's hash changed, and even a comment counts.
- **`derived`**: re-proving the edited sources finds the check at `main.spk:5:5`, not `4:5`, so the listed check is "not proved droppable".

The queries are still unsat, since they are just logic, detached from the file.

```console
$ sparkle build . -o out --certificate app.cert.json
$ perl -pi -e 'print "    # a comment\n" if $. == 3' main.spk
$ sparkle verify-cert app.cert.json .
sources: main.spk differs
queries: ok, 1 unsat by z3
derived: Binary - main.spk:4:5 is not proved droppable in these sources
proof: not shown
```

Nothing is unsafe. A build without `--certificate` or `--prove` drops no checks at all, so the new binary keeps the check the certificate said could go. Build with `--prove` and the prover runs afresh, dropping the check at its new place on a new proof. What failed is the old certificate's claim to describe these sources. A certificate is evidence about exact bytes; change them and you need a new one.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
