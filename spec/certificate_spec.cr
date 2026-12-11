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

private def verify(cert : String, package : String, binary : String? = nil, solver : String = "z3") : {Int32, Array(String)}
  output = IO::Memory.new
  code = Sparkle::Driver.verify_cert(cert, package, binary, solver, output)
  {code, output.to_s.lines}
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
      "proof: these sources carry the certificate's proof",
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
end
