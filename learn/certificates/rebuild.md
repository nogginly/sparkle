# The same sources, built again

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

**Question.** The certificate names the binary by its hash. If someone rebuilt the same sources with the same `sparkle` on another machine, would you expect the same hash? What does your answer mean for how `verify-cert` should treat a binary?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

What, besides the sources, goes into a binary? Paths, timestamps, the order a compiler happens to do things in…

</details>

<details>
<summary>Answer</summary>

Don't expect the same hash. Pony builds are not reproducible byte for byte: even two builds on one machine can differ. So `verify-cert` keeps two questions apart:
1. **Do these sources carry the proof?** These are the `sources`, `queries` and `derived` steps. They need only the sources and the certificate.
2. **Is this the binary the certificate is about?** This is the `binary` step, with `--binary`. It compares hashes and nothing else.

Here a second build with `--release` stands in for "built again elsewhere": it gives other bytes from the same sources.

```console
$ sparkle build . -o out --certificate app.cert.json
$ sparkle build . -o other --release
$ sparkle verify-cert app.cert.json . --binary other/app
proof: these sources carry the certificate's proof
binary: other/app is not the certified binary
```

The proof still holds; it's the binary that is unaccounted for. This is the part of the chain that stays on trust whatever a verifier does: nothing shows that the certified binary was built from these sources, with only the listed checks dropped. A reproducible build would close the gap, because anyone could then rebuild and compare hashes. Until then, a signature from a builder you trust, such as CI, stands in for it.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
