require "file_utils"
require "./spec_helper"

private SOURCE = <<-'SPK'
  class C
    def sum_to(n : USize) : USize
      total : USize = 0
      i : USize = 0
      while i < n
        total &+= i
        i += 1
      end
      total
    end
  end

  actor Main
    def self.new(env : Env)
      env.out <~ print("#{C.new.sum_to(10)}")
    end
  end
  SPK

private DIR = File.join(Dir.tempdir, "sparkle-cert-#{Process.pid}")

private def verify_in(temporary : String, cert : String, package : String) : {Int32, String}
  output = IO::Memory.new
  status = Process.run(File.join(ROOT, "bin", "sparkle"), ["verify-cert", cert, package], env: {"TMPDIR" => temporary}, output: output, error: output)
  {status.exit_code, output.to_s}
end

Spec.after_suite { FileUtils.rm_rf(DIR) }

# Builds `SOURCE` once with `--certificate`; returns the package's
# directory, the certificate, and the binary. Pending when ponyc or z3 is
# not found.
private def certified : {String, String, String}
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  package, cert = File.join(DIR, "sum"), File.join(DIR, "sum.cert.json")
  binary = File.join(DIR, "bin", "sum")
  unless File.exists?(binary)
    Dir.mkdir_p(package)
    File.write(File.join(package, "main.spk"), SOURCE)
    err = IO::Memory.new
    code, _ = Sparkle::Driver.build(package, File.join(DIR, "bin"), err, certificate: cert)
    code.should eq(0), err.to_s
  end
  {package, cert, binary}
end

private def statement(cert : String) : String
  Sparkle::Certificate.read(cert).payload
end

# A copy of the certificate, its statement rewritten by the block and its
# signatures kept.
private def altered(cert : String, name : String, & : String -> String) : String
  copy = File.join(DIR, name)
  e = Sparkle::Certificate.read(cert)
  File.write(copy, Sparkle::Certificate.envelope(Sparkle::Certificate::Envelope.new(yield(e.payload), e.signatures)))
  copy
end

private def verify(cert : String, package : String, binary : String? = nil, solver : String = "z3", signers : String? = nil) : {Int32, Array(String)}
  output = IO::Memory.new
  code = Sparkle::Driver.verify_cert(cert, package, binary, solver, output, signers)
  {code, output.to_s.lines}
end

# A new SSH key in `DIR`, and an allowed-signers file naming it as
# `principal`. Pending when ssh-keygen is not found.
private def ssh_key(name : String, principal : String) : {String, String}
  Process.find_executable("ssh-keygen") || pending!("ssh-keygen not found")
  key = File.join(DIR, name)
  File.delete(key) if File.exists?(key)
  File.delete("#{key}.pub") if File.exists?("#{key}.pub")
  Process.run("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", principal, "-f", key]).success?.should be_true
  signers = "#{key}.signers"
  File.write(signers, "#{principal} #{File.read("#{key}.pub")}")
  {key, signers}
end

describe "sparkle build --certificate" do
  it "says so when it cannot write its files" do
    package, cert, _ = certified
    code, text = verify_in(File.join(cert, "none"), cert, package)
    code.should eq 1
    text.should contain "stopped: no files can be written in "
    text.should contain "set TMPDIR to a directory where they can"
    text.should_not contain "Unhandled"
  end

  it "names the ponyc that is linked in" do
    _, cert, _ = certified
    payload = Base64.decode_string(JSON.parse(File.read(cert))["payload"].as_s)
    JSON.parse(payload)["predicate"]["tools"]["ponyc"].should eq File.read(File.join(ROOT, "vendor", "ponyc", "VERSION")).strip
  end

  it "writes an in-toto statement in a DSSE envelope, with the binary as subject and the queries of each dropped check" do
    _, cert, binary = certified
    envelope = JSON.parse(File.read(cert))
    envelope["payloadType"].as_s.should eq "application/vnd.in-toto+json"
    envelope["signatures"].as_a.should be_empty
    payload = JSON.parse(statement(cert))
    payload["_type"].as_s.should eq "https://in-toto.io/Statement/v1"
    payload["predicateType"].as_s.should eq Sparkle::Certificate::PREDICATE_TYPE
    payload["subject"][0]["name"].as_s.should eq "sum"
    payload["subject"][0]["digest"]["sha256"].as_s.should eq Digest::SHA256.hexdigest(File.read(binary))
    check = payload["predicate"]["checks"].as_a.first
    check["name"].as_s.should eq "OpAssign + main.spk:7:7"
    check["methods"].as_a.map(&.as_s).should eq ["C.sum_to"]
    query = check["queries"][0].as_s
    query.should start_with "(set-logic ALL)\n"
    query.should end_with "(check-sat)\n"
    payload["predicate"]["sources"].as_a.map(&.["path"].as_s).should contain "main.spk"
  end

  it "refuses a directory as the certificate" do
    RULE_HOME || pending!("ponyc not found")
    Dir.mkdir_p(File.join(DIR, "a-dir"))
    err = IO::Memory.new
    code, _ = Sparkle::Driver.build(File.join(DIR, "sum"), File.join(DIR, "bin"), err, certificate: File.join(DIR, "a-dir"))
    code.should eq 1
    err.to_s.should contain "--certificate takes a file"
  end

  it "verifies against the same sources and binary" do
    package, cert, binary = certified
    code, lines = verify(cert, package, binary)
    lines.should eq [
      "statement: ok, digest #{Digest::SHA256.hexdigest(statement(cert))}",
      "sources: ok, #{JSON.parse(statement(cert))["predicate"]["sources"].size} files",
      "queries: ok, 1 unsat by z3",
      "derived: ok, 1 query matches sparkle #{Sparkle::Certificate::SPARKLE}",
      "proof: these sources carry the certificate's proof",
      "signature: none",
      "binary: ok",
    ]
    code.should eq 0
  end

  it "fails on a changed source, even a comment" do
    package, cert, _ = certified
    changed = File.join(DIR, "changed")
    FileUtils.rm_rf(changed)
    FileUtils.cp_r(package, changed)
    File.write(File.join(changed, "main.spk"), SOURCE + "# a comment\n")
    code, lines = verify(cert, changed)
    lines.should contain "sources: main.spk differs"
    lines.should contain "proof: not shown"
    code.should eq 1
  end

  it "fails on a file that a wildcard newly matches" do
    package, _, _ = certified
    several, cert = File.join(DIR, "several"), File.join(DIR, "several.cert.json")
    FileUtils.rm_rf(several)
    Dir.mkdir_p(File.join(several, "parts"))
    File.write(File.join(several, "main.spk"), "require \"./parts/*\"\n" + File.read(File.join(package, "main.spk")))
    File.write(File.join(several, "parts", "a.spk"), "class PartA\nend\n")
    err = IO::Memory.new
    Sparkle::Driver.build(several, File.join(DIR, "bin"), err, certificate: cert)[0].should eq(0), err.to_s
    File.write(File.join(several, "beside.spk"), "class Beside\nend\n")
    verify(cert, several)[1].should contain "proof: these sources carry the certificate's proof"
    File.write(File.join(several, "parts", "b.spk"), "class PartB\nend\n")
    code, lines = verify(cert, several)
    lines.should contain "sources: parts/b.spk is not in the certificate"
    code.should eq 1
  end

  it "fails on an envelope that does not hold a Sparkle statement" do
    package, cert, _ = certified
    copy = altered(cert, "other.cert.json", &.sub(Sparkle::Certificate::PREDICATE_TYPE, "https://example.com/other/v1"))
    code, lines = verify(copy, package)
    lines.should eq ["statement: unreadable (not a Sparkle certificate)"]
    code.should eq 1

    File.write(copy, "{}")
    code, lines = verify(copy, package)
    lines.should eq ["statement: unreadable (payload type is not application/vnd.in-toto+json)"]
    code.should eq 1
  end

  it "fails when the solver does not answer unsat" do
    package, cert, _ = certified
    solver = File.join(DIR, "liar.sh")
    File.write(solver, "#!/bin/sh\necho sat\n")
    File.chmod(solver, 0o755)
    code, lines = verify(cert, package, solver: solver)
    lines.should contain "queries: OpAssign + main.spk:7:7, query 1: sat, not unsat"
    code.should eq 1
  end

  it "reports another binary apart from the proof" do
    package, cert, _ = certified
    other = File.join(DIR, "other")
    File.write(other, "not it")
    code, lines = verify(cert, package, other)
    lines.should contain "proof: these sources carry the certificate's proof"
    lines.should contain "binary: #{other} is not the certified binary"
    code.should eq 1
  end

  it "fails on a forged query that is unsat" do
    package, cert, _ = certified
    copy = altered(cert, "forged.cert.json") do |text|
      payload = JSON.parse(text)
      payload["predicate"]["checks"][0]["queries"].as_a[0] = JSON::Any.new("(set-logic ALL)\n(assert false)\n(check-sat)\n")
      payload.to_pretty_json + "\n"
    end
    code, lines = verify(copy, package)
    lines.should contain "queries: ok, 1 unsat by z3"
    lines.should contain "derived: OpAssign + main.spk:7:7 has other queries in these sources"
    lines.should contain "proof: not shown"
    code.should eq 1
  end

  it "says when it cannot derive the proof with this sparkle" do
    package, cert, _ = certified
    copy = altered(cert, "older.cert.json", &.sub(%("sparkle": "#{Sparkle::Certificate::SPARKLE}"), %("sparkle": "0000000")))
    code, lines = verify(copy, package)
    lines.should contain "derived: not checked (certificate from sparkle 0000000, this is #{Sparkle::Certificate::SPARKLE})"
    lines.should contain "proof: the queries are unsat and the sources match; not derived"
    code.should eq 0
  end

  it "checks an SSH signature of the statement, and who made it" do
    package, cert, _ = certified
    key, signers = ssh_key("signer", "builder@example")
    signed = File.join(DIR, "signed.cert.json")
    FileUtils.cp(cert, signed)
    Sparkle::Certificate.sign(signed, key).should be_nil
    code, lines = verify(signed, package, signers: signers)
    lines.should contain "signature: ok, by builder@example"
    code.should eq 0

    stranger, strangers = ssh_key("stranger", "stranger@example")
    code, lines = verify(signed, package, signers: strangers)
    lines.should contain "signature: not by anyone in #{strangers}"
    code.should eq 1

    Sparkle::Driver.sign_cert(signed, stranger, IO::Memory.new).should eq 0
    JSON.parse(File.read(signed))["signatures"].size.should eq 2
    verify(signed, package, signers: signers)[1].should contain "signature: ok, by builder@example"
    verify(signed, package, signers: strangers)[1].should contain "signature: ok, by stranger@example"

    tampered = altered(signed, "tampered.cert.json", &.sub(%("--prove"), %("--prove", "--release")))
    code, lines = verify(tampered, package, signers: signers)
    lines.should contain "signature: does not match the statement"
    code.should eq 1
  end

  it "fails when signers are given and the certificate is not signed" do
    package, cert, _ = certified
    _, signers = ssh_key("unused", "builder@example")
    code, lines = verify(cert, package, signers: signers)
    lines.should contain "signature: none, though --signers was given"
    code.should eq 1
  end

  it "reads a GitHub attestation: JSON Lines of Sigstore bundles, the Sparkle one among them" do
    package, cert, binary = certified
    other = Base64.strict_encode(%({"_type": "https://in-toto.io/Statement/v1", "predicateType": "https://slsa.dev/provenance/v1", "predicate": {}, "subject": []}))
    provenance = {"dsseEnvelope" => {"payload" => other, "payloadType" => "application/vnd.in-toto+json", "signatures" => [{"sig" => "AAAA"}]}}
    ours = {"dsseEnvelope" => JSON.parse(File.read(cert))}
    downloaded = File.join(DIR, "sha256:attestations.jsonl")
    File.write(downloaded, [provenance.to_json, {"bundle" => ours}.to_json].join("\n") + "\n")
    code, lines = verify(downloaded, package, binary)
    lines.should contain "proof: these sources carry the certificate's proof"
    lines.should contain "signature: in a Sigstore bundle; check it with gh attestation verify"
    lines.should contain "binary: ok"
    code.should eq 0

    _, signers = ssh_key("bundled", "builder@example")
    verify(downloaded, package, signers: signers)[1].should contain "signature: in a Sigstore bundle, which --signers cannot check"
    Sparkle::Certificate.sign(downloaded, "unused").should eq "cannot sign: #{downloaded} is a Sigstore bundle"
  end
end
