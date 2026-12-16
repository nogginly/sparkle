# A query that is unsat, but not the right one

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

**Question.** Someone edits the certificate and swaps the check's query for `(assert false)`, which every solver calls unsat. Which steps of `verify-cert` pass, which fail, and what does the failing step know that the others don't?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

`queries` asks the solver about the query it is given. Where did that query come from?

</details>

<details>
<summary>Answer</summary>

`statement`, `sources` and `queries` pass; `derived` fails.

```console
$ sparkle build . -o out --certificate app.cert.json
$ python3 - <<'EOF'
> import json, base64
> envelope = json.load(open("app.cert.json"))
> statement = json.loads(base64.b64decode(envelope["payload"]))
> statement["predicate"]["checks"][0]["queries"] = ["(set-logic ALL)\n(assert false)\n(check-sat)\n"]
> envelope["payload"] = base64.b64encode(json.dumps(statement, sort_keys=True).encode()).decode()
> json.dump(envelope, open("forged.cert.json", "w"))
> EOF
$ sparkle verify-cert forged.cert.json .
sources: ok
queries: ok, 1 unsat by z3
derived: Binary - main.spk:4:5 has other queries in these sources
proof: not shown
```

- **`queries`** checks that each query is unsat, and `(assert false)` is. It has no idea what the query is *about*.
- **`derived`** runs the prover on the sources again and compares the queries it writes with the certificate's. That ties each query to the code it claims to prove, and the forgery's query isn't the sources' own.

A proof is only evidence if it is a proof *of the right statement*.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
