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
  dir = File.join(Dir.tempdir, "sparkle-wrapping-#{Process.pid}-#{Random.rand(1_000_000)}")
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

# A query for each pair of `values` and each of `+ - *`: wrapping the exact
# result into `type` gives what Crystal's wrapping operator gives.
private def wrap_queries(type : String, values : Array(T)) : Array(Smt::Query) forall T
  queries = [] of Smt::Query
  values.each do |a|
    values.each do |b|
      x = Smt.number(BigInt.new(a))
      y = Smt.number(BigInt.new(b))
      { {"+", a &+ b}, {"-", a &- b}, {"*", a &* b} }.each do |(op, expected)|
        claim = "(= #{Smt.wrap("(#{op} #{x} #{y})", type)} #{Smt.number(BigInt.new(expected))})"
        queries << Smt::Query.new([] of String, [] of String, claim, [] of String)
      end
    end
  end
  queries
end

describe "sparkle prove, of operations that wrap" do
  it "knows that a wrapped sum is an integer that cannot overflow a remainder" do
    code, lines = prove(<<-SPK)
      class Ring
        @n : USize = 0

        def ref slot : USize
          guarantees result < 6

          (@n &+ 1) % 6
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:16: guarantees result < 6: proved",
      "p.spk:7:5: division by zero: proved",
      "p.spk:7:5: overflow: proved",
      "p.spk:7:6: wraps: &+",
      "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 1 wrapping",
    ]
    code.should eq 0
  end

  it "gives the plain result in range, and another one out of it" do
    code, lines = prove(<<-SPK)
      primitive P
        def add(a : USize) : USize
          expects a < 100
          guarantees result == a + 1
          a &+ 1
        end

        def add_any(a : USize) : USize
          guarantees result == a + 1
          a &+ 1
        end

        def sub(a : USize) : USize
          expects a > 0
          guarantees result == a - 1
          a &- 1
        end

        def sub_any(a : USize) : USize
          guarantees result == a - 1
          a &- 1
        end

        def mul(a : USize) : USize
          expects a < 100
          guarantees result == a * 3
          a &* 3
        end

        def mul_any(a : USize) : USize
          guarantees result == a * 3
          a &* 3
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:16: guarantees result == a + 1: proved",
      "p.spk:5:5: wraps: &+",
      "p.spk:9:16: guarantees result == a + 1: counterexample, when a = 18446744073709551615",
      "p.spk:10:5: wraps: &+",
      "p.spk:15:16: guarantees result == a - 1: proved",
      "p.spk:16:5: wraps: &-",
      "p.spk:20:16: guarantees result == a - 1: counterexample, when a = 0",
      "p.spk:21:5: wraps: &-",
      "p.spk:26:16: guarantees result == a * 3: proved",
      "p.spk:27:5: wraps: &*",
      "p.spk:31:16: guarantees result == a * 3: counterexample, when a = 6148914691236517206",
      "p.spk:32:5: wraps: &*",
      "3 proved, 0 proved assuming, 3 unproved (3 counterexample, 0 unknown, 0 not covered), 6 wrapping",
    ]
    code.should eq 1
  end

  it "wraps a signed result" do
    code, lines = prove(<<-SPK)
      primitive Neg
        def same(a : I8) : I8
          guarantees result == 0_i8 &- a

          0_i8 &- a
        end

        def never(a : I8) : I8
          guarantees result != -128

          0_i8 &- a
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result == 0_i8 &- a: proved",
      "p.spk:3:26: wraps: &-",
      "p.spk:5:5: wraps: &-",
      "p.spk:9:16: guarantees result != -128: counterexample, when a = -128",
      "p.spk:11:5: wraps: &-",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 3 wrapping",
    ]
    code.should eq 1
  end

  it "wraps what a wrapping assignment leaves in a local or a field" do
    code, lines = prove(<<-SPK)
      primitive Steps
        def add : USize
          guarantees result == 1

          i = 0.usize
          i &+= 1
          i
        end

        def sub : USize
          guarantees result == USize.max_value

          i = 0.usize
          i &-= 1
          i
        end

        def mul : USize
          guarantees result == 6

          i = 2.usize
          i &*= 3
          i
        end
      end

      class Tick
        @t : UInt8 = 0

        def ref add
          expects @t == 255
          guarantees @t == 0

          @t &+= 1
        end

        def ref sub
          expects @t == 0
          guarantees @t == 255

          @t &-= 1
        end

        def ref mul
          expects @t == 100
          guarantees @t == 44

          @t &*= 3
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result == 1: proved",
      "p.spk:5:9: wraps: .usize",
      "p.spk:6:5: wraps: &+=",
      "p.spk:11:16: guarantees result == USize.max_value: proved",
      "p.spk:13:9: wraps: .usize",
      "p.spk:14:5: wraps: &-=",
      "p.spk:19:16: guarantees result == 6: proved",
      "p.spk:21:9: wraps: .usize",
      "p.spk:22:5: wraps: &*=",
      "p.spk:32:16: guarantees @t == 0: proved",
      "p.spk:34:5: wraps: &+=",
      "p.spk:39:16: guarantees @t == 255: proved",
      "p.spk:41:5: wraps: &-=",
      "p.spk:46:16: guarantees @t == 44: proved",
      "p.spk:48:5: wraps: &*=",
      "6 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 9 wrapping",
    ]
    code.should eq 0
  end

  it "reads a conversion in a clause" do
    code, lines = prove(<<-SPK)
      primitive Conv
        def low(n : USize) : UInt8
          guarantees result == n.u8

          n.u8
        end

        def whole(n : USize) : UInt8
          guarantees result.usize == n

          n.u8
        end

        def small(n : USize) : USize
          expects n.to_u8 >= 1, n <= 300

          n
        end

        def call : USize
          small(3)
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result == n.u8: proved",
      "p.spk:3:26: wraps: .u8",
      "p.spk:5:5: wraps: .u8",
      "p.spk:9:16: guarantees result.usize == n: counterexample, when n = 256",
      "p.spk:9:16: wraps: .usize",
      "p.spk:11:5: wraps: .u8",
      "p.spk:21:5: expects n.to_u8 >= 1 of Conv.small: proved",
      "p.spk:21:5: expects n <= 300 of Conv.small: proved",
      "3 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 4 wrapping",
      "p.spk:15:27: expects n <= 300 already follows from the types, maintains and the clauses before it",
    ]
    code.should eq 1
  end

  it "wraps a callee's clause in the callee's type, not the caller's" do
    code, lines = prove(<<-SPK)
      primitive W
        def wide(n : USize) : USize
          guarantees result == n &+ 1

          n &+ 1
        end
      end

      class C
        def bad(n : UInt8) : USize
          guarantees result <= 255

          W.wide(n.usize)
        end

        def good(n : UInt8) : USize
          guarantees result <= 256

          W.wide(n.usize)
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result == n &+ 1: proved",
      "p.spk:3:26: wraps: &+",
      "p.spk:5:5: wraps: &+",
      "p.spk:11:16: guarantees result <= 255: counterexample",
      "p.spk:13:12: wraps: .usize",
      "p.spk:17:16: guarantees result <= 256: proved",
      "p.spk:19:12: wraps: .usize",
      "2 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 4 wrapping",
    ]
    code.should eq 1
  end

  it "does not cover a float's conversion in a clause" do
    code, lines = prove(<<-SPK)
      primitive Cannot
        def float(x : Float64) : Float64
          guarantees result.u8 == 1

          x
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: not covered: guarantees result.u8 == 1: it uses something the prover cannot model",
      "p.spk:3:16: wraps: .u8",
      "0 proved, 0 proved assuming, 1 unproved (0 counterexample, 0 unknown, 1 not covered), 1 wrapping",
    ]
    code.should eq 0
  end

  it "reads a wrapping operation on a local in a loop's clause" do
    code, lines = prove(<<-SPK)
      primitive Loop
        def count(n : USize)
          i = 0.usize
          while i < n
            maintains i &+ 0 <= n
            i += 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:9: wraps: .usize",
      "p.spk:5:17: maintains i &+ 0 <= n on entry to the loop at 4:5: proved",
      "p.spk:5:17: maintains i &+ 0 <= n after a pass of the loop at 4:5: proved",
      "p.spk:5:17: wraps: &+",
      "p.spk:6:7: overflow: proved",
      "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 2 wrapping",
    ]
    code.should eq 0
  end

  it "wraps a sum, difference or product as the machine does" do
    Process.find_executable("z3") || pending!("z3 not found")
    queries = wrap_queries("U8", [0_u8, 1_u8, 2_u8, 100_u8, 127_u8, 128_u8, 255_u8]) +
              wrap_queries("I8", [-128_i8, -100_i8, -1_i8, 0_i8, 1_i8, 2_i8, 127_i8])
    answers = Smt.answer(queries)
    queries.zip(answers).reject { |_, answer| answer.verdict == :proved }.map(&.first.claim).should be_empty
  end
end
