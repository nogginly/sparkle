require "file_utils"
require "./spec_helper"

include Sparkle

private EMPTY_MAIN = <<-SPK

  actor Main
    def self.new(env : Env)
    end
  end

  SPK

# Runs `sparkle prove` on `source` plus an `actor Main`; returns the exit
# code and the report's lines, less the one that counts contracts. Pending when ponyc or z3 is not found.
private def prove(source : String) : {Int32, Array(String)}
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.join(Dir.tempdir, "sparkle-clause-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "p.spk")
    File.write(path, source + EMPTY_MAIN)
    output = IO::Memory.new
    err = IO::Memory.new
    code = Driver.prove(path, output, err)
    err.to_s.should eq ""
    {code, output.to_s.lines.reject(&.starts_with?("contracts: "))}
  ensure
    FileUtils.rm_rf(dir)
  end
end

# Builds `source`, a whole package of one file, and runs it; returns what
# the program printed on standard error and whether it exited successfully.
# Pending when ponyc or z3 is not found.
private def run(source : String, prove : Bool) : {String, Bool}
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.join(Dir.tempdir, "sparkle-clause-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), source)
    err = IO::Memory.new
    code, binary = Driver.build(dir, File.join(dir, "bin"), err, prove: prove)
    code.should eq 0
    said = IO::Memory.new
    status = Process.run(binary.should_not(be_nil), error: said)
    {said.to_s, status.success?}
  ensure
    FileUtils.rm_rf(dir)
  end
end

private SAME = <<-SPK
  primitive P
    def same(n : UInt8) : UInt8
      guarantees result + 1 > 0

      n
    end
  end
  SPK

describe "sparkle prove, of a clause's own arithmetic" do
  it "finds the sum in a clause that does not fit" do
    code, lines = prove(SAME)
    lines.should eq [
      "p.spk:3:16: guarantees result + 1 > 0: counterexample, when n = 255",
      "0 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "proves it when a bound keeps the sum in range" do
    code, lines = prove(SAME.sub("guarantees", "expects n < 255\n    guarantees"))
    lines.should eq [
      "p.spk:4:16: guarantees result + 1 > 0: proved",
      "1 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 0
  end

  it "finds the checked conversion in a clause that does not fit" do
    code, lines = prove(<<-SPK)
      primitive P
        def same(n : USize) : USize
          guarantees result.to_u8 >= 0

          n
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result.to_u8 >= 0: counterexample, when n = 256",
      "0 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "knows a literal's conversion" do
    code, lines = prove(<<-SPK)
      class C
        @s : Array(Int32) = [1, 2]

        def first : Int32?
          guarantees result == @s[0.usize]?
          @s[0]?
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:16: guarantees result == @s[0.usize]?: proved",
      "p.spk:5:29: wraps: .usize",
      "1 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 1 wrapping",
    ]
    code.should eq 0
  end

  it "divides only where the clause is computed" do
    code, lines = prove(<<-SPK)
      primitive P
        def guarded(a : USize, b : USize) : USize
          guarantees b == 0 || a / b <= a

          a
        end

        def bare(a : USize, b : USize) : USize
          guarantees a / b <= a

          a
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees b == 0 || a / b <= a: proved",
      "p.spk:9:16: guarantees a / b <= a: counterexample, when a = 0, b = 0",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
      "p.spk:3:16: guarantees b == 0 || a / b <= a of P.guarded says nothing: it holds whatever the body does",
    ]
    code.should eq 1
  end

  it "checks a sum only where the clause is computed" do
    code, lines = prove(<<-SPK)
      primitive P
        def down(a : UInt8) : UInt8
          guarantees a == 0 || result + 1 == a

          a == 0 ? 0 : a - 1
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees a == 0 || result + 1 == a: proved",
      "p.spk:5:18: overflow: proved",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 0
  end

  it "reads a callee's sum in the callee's type, not the caller's" do
    code, lines = prove(<<-SPK)
      primitive W
        def wide(n : USize) : USize
          expects n + 1 > 0

          n
        end
      end

      class C
        def narrow(n : UInt8) : USize
          W.wide(n.usize)
        end

        def whole(m : USize) : USize
          W.wide(m)
        end
      end
      SPK
    lines.should eq [
      "p.spk:11:5: expects n + 1 > 0 of W.wide: proved",
      "p.spk:11:12: wraps: .usize",
      "p.spk:15:5: expects n + 1 > 0 of W.wide: counterexample, when m = 18446744073709551615",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 1 wrapping",
    ]
    code.should eq 1
  end

  # A caller's `all?` answers a callee's only when the two blocks say the same.
  it "carries an all? clause to a callee that states the same one" do
    code, lines = prove(<<-SPK)
      primitive P
        def low(xs : val Array(UInt8)) : USize
          expects xs.all? { |x| x + 1 < 100 }

          xs.size
        end

        def same(xs : val Array(UInt8)) : USize
          expects xs.all? { |x| x + 1 < 100 }

          low(xs)
        end

        def any(xs : val Array(UInt8)) : USize
          expects xs.all? { |x| x <= 255 }

          low(xs)
        end
      end
      SPK
    lines.should eq [
      "p.spk:11:5: expects xs.all? { |x| x + 1 < 100 } of P.low: proved",
      "p.spk:17:5: expects xs.all? { |x| x + 1 < 100 } of P.low: counterexample",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "checks the sum in an all? block for each element" do
    code, lines = prove(<<-SPK)
      primitive P
        def low(xs : val Array(UInt8)) : USize
          expects xs.all? { |x| x + 1 > 0 }

          xs.size
        end

        def one : USize
          low([1_u8, 2_u8])
        end

        def last : USize
          low([1_u8, 255_u8])
        end
      end
      SPK
    lines.should eq [
      "p.spk:9:5: expects xs.all? { |x| x + 1 > 0 } of P.low: proved",
      "p.spk:13:5: expects xs.all? { |x| x + 1 > 0 } of P.low: counterexample",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "takes an array's size to leave room for one more" do
    code, lines = prove(<<-SPK)
      class S
        @xs : Array(USize) = [] of USize

        def ref push(x : USize)
          guarantees @xs.size == old(@xs.size) + 1

          @xs << x
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:16: guarantees @xs.size == old(@xs.size) + 1: proved",
      "1 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 0
  end

  it "takes the type of a local in a loop's clause from its assignments" do
    code, lines = prove(<<-SPK)
      primitive P
        def five
          i = 0
          while i < 5
            maintains i + 1 <= 6
            i += 1
          end
        end

        def upto(n : UInt8)
          i = 0_u8
          while i < n
            maintains i + 1 <= n + 1
            i += 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:17: maintains i + 1 <= 6 on entry to the loop at 4:5: proved",
      "p.spk:5:17: maintains i + 1 <= 6 after a pass of the loop at 4:5: proved",
      "p.spk:6:7: overflow: proved",
      "p.spk:13:17: maintains i + 1 <= n + 1 on entry to the loop at 12:5: counterexample, when n = 255",
      "p.spk:13:17: maintains i + 1 <= n + 1 after a pass of the loop at 12:5: proved",
      "p.spk:14:7: overflow: proved",
      "5 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "finds the type of a sum in either result of a choice" do
    code, lines = prove(<<-SPK)
      class Ring
        maintains @cap > 0
        maintains @h + @n < @cap ? @t == @h + @n : @t == @h + @n - @cap
        @cap : USize
        @h : USize = 0
        @n : USize = 0
        @t : USize = 0

        def self.new(cap : USize)
          expects cap > 0
          @cap = cap
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @cap > 0 after Ring.new: proved",
      "p.spk:3:13: maintains @h + @n < @cap ? @t == @h + @n : @t == @h + @n - @cap after Ring.new: proved",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 0
  end

  it "agrees with the run, and --prove keeps the check" do
    source = SAME + <<-SPK


      actor Main
        def self.new(env : Env)
          P.same(255)
        end
      end
      SPK
    {false, true}.each do |proving|
      said, succeeded = run(source, prove: proving)
      said.should eq "main.spk:3:16: arithmetic overflow\n"
      succeeded.should be_false
    end
  end
end
