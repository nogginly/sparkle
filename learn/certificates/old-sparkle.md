# A certificate from a buggy `sparkle`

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

**Question.** A certificate was built, and signed, by a CI workflow you trust. But that workflow ran an older `sparkle` whose prover had a bug, so one check it dropped should have stayed. You run `verify-cert` with today's fixed `sparkle`. Which step catches the bug?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`derived` re-runs the prover. Which prover, and on what condition does it run at all?

</details>

<details>
<summary>Answer</summary>

None of them. The `derived` step runs only when the certificate names the same `sparkle` commit as the verifier, because the queries' text depends on the prover's code. With any other commit it says "not checked", and the proof line says so:

```console
$ sparkle build . -o out --certificate app.cert.json
$ python3 - <<'EOF'
> import json, base64
> envelope = json.load(open("app.cert.json"))
> statement = json.loads(base64.b64decode(envelope["payload"]))
> statement["predicate"]["tools"]["sparkle"] = "0000000"
> envelope["payload"] = base64.b64encode(json.dumps(statement, sort_keys=True).encode()).decode()
> json.dump(envelope, open("old.cert.json", "w"))
> EOF
$ sparkle verify-cert old.cert.json .
derived: not checked (certificate from sparkle 0000000
proof: the queries are unsat and the sources match; not derived
```

And with the *old* `sparkle`, `derived` would run and pass, since it repeats the same bug. The queries pass too: a prover bug makes a query that is unsat but says less than the check needs.

What catches it is proving the sources again with the fixed `sparkle`: `sparkle prove`, or a new build with `--certificate`. That check stays, and the old and new certificates disagree. So the person who must act is whoever ships the binary, the CI workflow included. When a prover fix lands, old certificates should be re-issued, not just re-verified.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
