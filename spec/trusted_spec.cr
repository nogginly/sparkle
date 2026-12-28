require "file_utils"
require "./spec_helper"
require "../src/sparkle/driver"

include Sparkle

private CUP = <<-SPK
  require "random"

  class Cup
    @rand : Rand = Rand.new(7, 0)

    trusted def ref roll : USize
      guarantees result >= 1, result <= 6
      @rand.int(6).usize + 1
    end
  end

  class Player
    def ref score(cup : Cup) : USize
      guarantees result <= 5
      cup.roll - 1
    end
  end
  SPK

private MAIN_TYPE = "\nactor Main\n  def self.new(env : Env)\n  end\nend\n"

private def in_package(source : String, & : String -> T) : T forall T
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.tempname("trusted")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), source)
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# What `prove` prints of `source`, without `main.spk:`, and its exit code.
private def prove(source : String, strict : Bool = false) : {Int32, Array(String)}
  in_package(source + MAIN_TYPE) do |dir|
    output, err = IO::Memory.new, IO::Memory.new
    code = Driver.prove(dir, output, err, strict: strict)
    err.to_s.should eq ""
    {code, output.to_s.lines.map(&.lchop("main.spk:"))}
  end
end

private def error(source : String) : String
  Parser.parse(source)
  raise "expected an error"
rescue e : ParseError
  "#{e.line}:#{e.col}: #{e.message}"
end

describe "a trusted method" do
  it "is taken at its word by its callers, and says so" do
    code, lines = prove(CUP, strict: true)
    lines.should eq [
      "7:16: guarantees result >= 1: trusted, checked when it runs",
      "7:29: guarantees result <= 6: trusted, checked when it runs",
      "8:5: overflow: trusted, checked when it runs",
      "8:5: wraps: .usize",
      "14:16: guarantees result <= 5: proved, trusting Cup.roll",
      "15:5: overflow: proved, trusting Cup.roll",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 3 trusted, 1 wrapping",
      "trusted: 1 method, Cup.roll",
      "contracts: 2 of 2 methods state one",
    ]
    code.should eq 0
  end

  it "is checked under --release --prove, which drops what rests on it" do
    source = CUP.sub(".usize + 1", ".usize") + <<-SPK

      actor Main
        def self.new(env : Env)
          cup = Cup.new
          player = Player.new
          100.times do |i|
            player.score(cup)
          end
          env.out <~ print("no zero")
        end
      end
      SPK
    in_package(source) do |dir|
      err = IO::Memory.new
      code, binary = Driver.build(dir, File.join(dir, "bin"), err, release: true, prove: true)
      code.should eq 0
      err.to_s.should contain "dropped 1 of 1 arithmetic checks and 0 of 2 contract checks"
      said = IO::Memory.new
      Process.run(binary.as(String), error: said).exit_code.should eq 1
      said.to_s.should contain "main.spk:7:16: contract failed in Cup.roll: guarantees result >= 1"
    end
  end

  it "lists its guarantees where the walk of its body stops, and what goes through an array" do
    code, lines = prove(<<-SPK)
      class Rolls
        trusted def all(n : USize) : Array(USize)
          guarantees result.all? { |x| x < 6 }
          out = [] of USize
          begin
            out << n
          ensure
            out << 1
          end
          out
        end

        def first(n : USize) : USize
          xs = all(n)
          6 - (xs[0]? || 0)
        end
      end
      SPK
    lines.should contain "3:16: guarantees result.all? { |x| x < 6 }: trusted, checked when it runs, by going through the whole array"
    lines.should contain "5:5: trusted, as the prover cannot follow it: an ensure; the rest of Rolls.all is checked only when it runs"
    lines.should contain "15:5: overflow: proved, trusting Rolls.all"
    code.should eq 0
  end

  it "is not trusted where no check runs: maintains before a call, or after a _ method" do
    code, lines = prove(<<-SPK)
      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        trusted def ref go(n : USize)
          guarantees @a == n
          @a = n
          touch
          @b = n
        end

        trusted def ref _set(n : USize)
          guarantees @a == n
          @a = n
        end

        def ref touch
          @a = @b
        end
      end

      class U
        def ref try_it(t : T)
          t._set(1)
        end
      end
      SPK
    lines.count(&.starts_with?("9:5: maintains @a == @b before T.touch: counterexample")).should eq 1
    lines.count(&.starts_with?("2:13: maintains @a == @b after T._set: counterexample")).should eq 1
    lines.should contain "2:13: maintains @a == @b after T.touch: proved, assuming T._set, T.go"
    code.should eq 1
  end

  it "is checked against maintains under --release, also when it raises" do
    source = "class T\n  maintains @n < 9\n  @n : U8 = 0\n  trusted def ref set!(n : U8)\n    guarantees @n == n\n    @n = n\n  end\n  def ref other(n : U8)\n    @n = n\n  end\nend\n"
    program = Parser.parse(source)
    Contracts.apply(program, "main.spk", all: false).should be_true
    calls = program.items[0].as(TypeDecl).methods.reject(&.name.starts_with?("_spk")).map do |method|
      count = 0
      (method.body || [] of Expr).each { |stmt| Walk.find(stmt) { |e| count += 1 if e.is_a?(Call) && e.name == "_spk_maintains"; false } }
      {method.name, count}
    end
    calls.to_h.should eq({"new" => 0, "set!" => 2, "other" => 0})
  end

  it "need not be one when all of it is proved, nor may it be the program's own code under --strict" do
    source = <<-SPK
      class T
        trusted def two : USize
          guarantees result == 2
          2
        end

        trusted def twice(n : USize) : USize
          guarantees result >= n
          n * 2
        end
      end
      SPK
    code, lines = prove(source)
    lines.should contain "2:11: T.two need not be `trusted`: all of it is proved"
    lines.join('\n').should_not contain "calls no library"
    code.should eq 0
    code, lines = prove(source, strict: true)
    lines.should contain "7:11: T.twice is `trusted`, but calls no library: `--strict` wants a proof of the program's own code"
    code.should eq 1
  end

  it "fails on guarantees that cannot all hold" do
    code, lines = prove(CUP.sub("result >= 1, result <= 6", "result >= 7, result <= 6"))
    lines.should contain "7:16: the guarantees of Cup.roll cannot all hold: it would always stop the program"
    code.should eq 1
  end

  it "needs a contract and a body, and leaves the word a name elsewhere" do
    error("class T\n  trusted def f : U8\n    1\n  end\nend\n").should eq "2:3: a `trusted` method needs a contract: say what it leaves true, as in `guarantees result <= 6`"
    error("actor T\n  trusted on f\n  end\nend\n").should start_with "2:3: a message handler cannot be `trusted`"
    error("trait T\n  trusted abstract def f : U8\nend\n").should start_with "2:3: an abstract method cannot be `trusted`"
    Parser.parse("class T\n  @trusted : U8 = 0\n  def trusted : U8\n    trusted = 1\n    trusted\n  end\nend\n")
  end

  it "is named by a certificate, which verify-cert prints and compares" do
    in_package(CUP + MAIN_TYPE) do |dir|
      err = IO::Memory.new
      cert = File.join(dir, "cup.cert.json")
      Driver.build(dir, File.join(dir, "bin"), err, certificate: cert)[0].should eq(0), err.to_s
      output = IO::Memory.new
      Driver.verify_cert(cert, dir, output: output).should eq(0), output.to_s
      output.to_s.lines.should contain "trusted: Cup.roll guarantees result >= 1, result <= 6"
      e = Certificate.read(cert)
      File.write(cert, Certificate.envelope(Certificate::Envelope.new(e.payload.sub(/"trusted": \[.*?\]/m, %("trusted": [])), e.signatures)))
      output.clear
      Driver.verify_cert(cert, dir, output: output).should eq 1
      output.to_s.should contain "derived: the sources trust other methods: Cup.roll guarantees result >= 1, result <= 6"
    end
  end
end
