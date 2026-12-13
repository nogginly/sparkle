#!/bin/sh
# Certifies each Savina benchmark and examples/contracts into OUT (default
# .certify): builds it with --certificate, checks the certificate against
# its sources and binary, deriving the proof, and writes the statement's
# predicate beside it for attestation. OUT/programs.json lists the names.
set -eu
out=${1:-.certify}
sparkle=${SPARKLE:-bin/sparkle}
rm -rf "$out"
mkdir -p "$out"
names=""
for dir in bench/savina/*/ examples/contracts/; do
  name=$(basename "$dir")
  mkdir -p "$out/$name"
  "$sparkle" build "$dir" -o "$out/$name" --certificate "$out/$name/$name.cert.json"
  "$sparkle" verify-cert "$out/$name/$name.cert.json" "$dir" --binary "$out/$name/$name"
  jq -r .payload "$out/$name/$name.cert.json" | base64 -d | jq .predicate > "$out/$name/predicate.json"
  names="$names${names:+,}\"$name\""
done
echo "[$names]" > "$out/programs.json"
