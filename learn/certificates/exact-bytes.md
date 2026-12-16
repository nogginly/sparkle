# A signature over bytes, not meaning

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

**Question.** The DSSE signature covers the payload's exact bytes. Why does that let Sparkle skip a canonical encoding, the reason ASN.1's DER is often chosen for signed data? And what goes wrong if a tool re-serialises the JSON payload, say with indentation, before checking the signature?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Who has to agree on the bytes: the signer and the verifier, or everyone who might ever write the same statement?

</details>

<details>
<summary>Answer</summary>

A canonical encoding matters when the verifier *rebuilds* the bytes from the meaning and must land on exactly what was signed. DSSE never rebuilds. The envelope carries the signed bytes themselves, in base64, and the verifier checks the signature over those bytes, then parses them. There's nothing to reconstruct, so there's no need for one true serialisation.

The flip side: the bytes are the statement. Re-serialise them, and the meaning survives but the signature doesn't:

```console
$ sparkle build . -o out --certificate app.cert.json
$ ssh-keygen -q -t ed25519 -N "" -C builder@example -f key
$ echo "builder@example $(cut -d' ' -f1,2 key.pub)" > signers
$ sparkle sign-cert app.cert.json key
$ python3 - <<'EOF'
> import json, base64
> envelope = json.load(open("app.cert.json"))
> statement = json.loads(base64.b64decode(envelope["payload"]))
> envelope["payload"] = base64.b64encode(json.dumps(statement, indent=2).encode()).decode()
> json.dump(envelope, open("reformatted.cert.json", "w"))
> EOF
$ sparkle verify-cert reformatted.cert.json . --signers signers
derived: ok
signature: does not match the statement
```

`derived` still passes: the reformatted statement says the same thing. But it is no longer the statement anyone signed. A tool may parse the payload however it likes, but must never re-encode it and treat the result as signed. Sparkle also sorts the statement's keys and leaves out anything that varies between builds, but that is so two builds on one machine write the same digest, not for the signature's sake.

</details>

**Read more:** [spec: certificates and `verify-cert`](../../docs/step1-spec.md)
