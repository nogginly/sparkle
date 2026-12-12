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

Spec.after_suite { FileUtils.rm_rf(DIR) }

# Builds `SOURCE` once with `--certificate`; returns the package's
# directory, the certificate's, and the binary. Pending when ponyc or z3
# is not found.
private def certified : {String, String, String}
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  package, cert = File.join(DIR, "sum"), File.join(DIR, "cert")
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

# A copy of the certificate, changed by the block.
private def altered(cert : String, name : String, & : String -> Nil) : String
  copy = File.join(DIR, name)
  FileUtils.rm_rf(copy)
  FileUtils.cp_r(cert, copy)
  yield copy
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
  it "writes a manifest whose digest names it, with a query per dropped check" do
    _, cert, _ = certified
    manifest = File.read(File.join(cert, "manifest.json"))
    File.read(File.join(cert, "digest")).should eq Digest::SHA256.hexdigest(manifest) + "\n"
    check = JSON.parse(manifest)["checks"].as_a.first
    check["name"].as_s.should eq "OpAssign + main.spk:7:7"
    check["methods"].as_a.map(&.as_s).should eq ["C.sum_to"]
    query = File.read(File.join(cert, check["queries"][0]["path"].as_s))
    query.should start_with "(set-logic ALL)\n"
    query.should end_with "(check-sat)\n"
    JSON.parse(manifest)["sources"].as_a.map(&.["path"].as_s).should contain "main.spk"
  end

  it "verifies against the same sources and binary" do
    package, cert, binary = certified
    code, lines = verify(cert, package, binary)
    lines[1..].should eq [
      "sources: ok, #{JSON.parse(File.read(File.join(cert, "manifest.json")))["sources"].size} files",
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

  it "fails on a query that does not match the manifest" do
    package, cert, _ = certified
    copy = altered(cert, "tampered") { |dir| File.write(File.join(dir, "queries", "0001.smt2"), "(check-sat)\n") }
    code, lines = verify(copy, package)
    lines.should contain "manifest: queries/0001.smt2 does not match its hash"
    code.should eq 1
  end

  it "fails when the solver does not answer unsat" do
    package, cert, _ = certified
    solver = File.join(DIR, "liar.sh")
    File.write(solver, "#!/bin/sh\necho sat\n")
    File.chmod(solver, 0o755)
    code, lines = verify(cert, package, solver: solver)
    lines.should contain "queries: queries/0001.smt2: sat, not unsat"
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

  it "fails on a forged query that is unsat, with its hashes made to match" do
    package, cert, _ = certified
    copy = altered(cert, "forged") do |dir|
      File.write(File.join(dir, "queries", "0001.smt2"), "(set-logic ALL)\n(assert false)\n(check-sat)\n")
      manifest = File.read(File.join(dir, "manifest.json"))
      old = JSON.parse(manifest)["checks"][0]["queries"][0]["sha256"].as_s
      manifest = manifest.sub(old, Digest::SHA256.hexdigest(File.read(File.join(dir, "queries", "0001.smt2"))))
      File.write(File.join(dir, "manifest.json"), manifest)
      File.write(File.join(dir, "digest"), Digest::SHA256.hexdigest(manifest) + "\n")
    end
    code, lines = verify(copy, package)
    lines.should contain "queries: ok, 1 unsat by z3"
    lines.should contain "derived: OpAssign + main.spk:7:7 has other queries in these sources"
    lines.should contain "proof: not shown"
    code.should eq 1
  end

  it "says when it cannot derive the proof with this sparkle" do
    package, cert, _ = certified
    copy = altered(cert, "older") do |dir|
      manifest = File.read(File.join(dir, "manifest.json")).sub(%("sparkle": "#{Sparkle::Certificate::SPARKLE}"), %("sparkle": "0000000"))
      File.write(File.join(dir, "manifest.json"), manifest)
      File.write(File.join(dir, "digest"), Digest::SHA256.hexdigest(manifest) + "\n")
    end
    code, lines = verify(copy, package)
    lines.should contain "derived: not checked (certificate from sparkle 0000000, this is #{Sparkle::Certificate::SPARKLE})"
    lines.should contain "proof: the queries are unsat and the sources match; not derived"
    code.should eq 0
  end

  it "checks an SSH signature of the digest, and who made it" do
    package, cert, _ = certified
    key, signers = ssh_key("signer", "builder@example")
    copy = altered(cert, "signed") { |dir| Sparkle::Certificate.sign(dir, key).should be_nil }
    code, lines = verify(copy, package, signers: signers)
    lines.should contain "signature: ok, by builder@example"
    code.should eq 0

    _, strangers = ssh_key("stranger", "stranger@example")
    code, lines = verify(copy, package, signers: strangers)
    lines.should contain "signature: not by anyone in #{strangers}"
    code.should eq 1

    File.write(File.join(copy, "digest"), "0" * 64 + "\n")
    code, lines = verify(copy, package, signers: signers)
    lines.should contain "manifest: the digest does not match manifest.json"
    lines.should contain "signature: does not match the digest"
    code.should eq 1
  end

  it "fails when signers are given and the certificate is not signed" do
    package, cert, _ = certified
    _, signers = ssh_key("unused", "builder@example")
    code, lines = verify(cert, package, signers: signers)
    lines.should contain "signature: none, though --signers was given"
    code.should eq 1
  end
end
