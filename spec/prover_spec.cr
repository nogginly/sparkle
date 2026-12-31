require "file_utils"
require "./spec_helper"

include Sparkle

MAIN = <<-SPK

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
  dir = File.join(Dir.tempdir, "sparkle-prove-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "p.spk")
    File.write(path, source + MAIN)
    output = IO::Memory.new
    err = IO::Memory.new
    code = Driver.prove(path, output, err)
    err.to_s.should eq ""
    {code, output.to_s.lines.reject(&.starts_with?("contracts: "))}
  ensure
    FileUtils.rm_rf(dir)
  end
end

# The verdicts of the `guarantees` in `lines`, by the order of the methods
# that state them, two on one line together.
private def verdicts(lines : Array(String), names : Array(String)) : Hash(String, Array(String))
  found = lines.select(&.includes?(": guarantees ")).group_by(&.split(':')[1]).values
  names.zip(found.map(&.map(&.split("): ").last.split(',').first))).to_h
end

describe "sparkle prove" do
  it "finds the overflow in a deposit and proves a withdrawal" do
    code, lines = prove(<<-SPK)
      class Account
        maintains @balance >= 0

        @balance : Int64 = 0

        def ref deposit(amount : Int64)
          expects amount > 0
          @balance += amount
        end

        def ref withdraw(amount : Int64)
          expects amount > 0, amount <= @balance
          guarantees @balance == old(@balance) - amount
          @balance -= amount
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @balance >= 0 after Account.new: proved",
      "p.spk:2:13: maintains @balance >= 0 after Account.deposit: proved",
      "p.spk:2:13: maintains @balance >= 0 after Account.withdraw: proved",
      "p.spk:8:5: overflow: counterexample, when @balance = 9223372036854775807, amount = 1",
      "p.spk:13:16: guarantees @balance == old(@balance) - amount: proved",
      "p.spk:14:5: overflow: proved",
      "5 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "finds a constructor that does not establish maintains" do
    code, lines = prove(<<-SPK)
      class Bad
        maintains @balance >= 0
        @balance : Int64

        def self.new(balance : Int64)
          @balance = balance
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @balance >= 0 after Bad.new: counterexample, when balance = -1",
      "0 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "proves maintains after the default constructor of a type that has none" do
    code, lines = prove(<<-SPK)
      class Bad
        maintains @balance >= 1
        @balance : Int64 = 0
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @balance >= 1 after Bad.new: counterexample",
      "0 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "proves a setter's expects where an assignment calls it" do
    code, lines = prove(<<-SPK)
      class Gauge
        @limit : Int32 = 1

        def ref limit=(value : Int32)
          expects value > 0
          @limit = value
        end

        def ref reset(to : Int32)
          self.limit = to
        end
      end
      SPK
    lines.should eq [
      "p.spk:10:5: expects value > 0 of Gauge.limit=: counterexample, when to = 0",
      "0 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "checks division by zero and the overflow of the minimum divided by -1" do
    code, lines = prove(<<-SPK)
      class Div
        def free(a : Int32, b : Int32) : Int32
          a / b
        end

        def nonzero(a : Int32, b : Int32) : Int32
          expects b != 0
          a / b
        end

        def positive(a : Int32, b : Int32) : Int32
          expects b > 0
          a / b
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:5: division by zero: counterexample, when b = 0",
      "p.spk:3:5: overflow: counterexample, when a = -2147483648, b = -1",
      "p.spk:8:5: division by zero: proved",
      "p.spk:8:5: overflow: counterexample, when a = -2147483648, b = -1",
      "p.spk:13:5: division by zero: proved",
      "p.spk:13:5: overflow: proved",
      "3 proved, 0 proved assuming, 3 unproved (3 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "reads an integer type's min_value and max_value as its bounds, in clauses too" do
    code, lines = prove(<<-SPK)
      primitive Ratio
        def per(total : Int32, parts : Int32) : Int32
          expects parts != 0 && (parts != -1 || total != Int32.min_value)
          total / parts
        end

        def top : UInt8
          UInt8.max_value - 255
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:5: division by zero: proved",
      "p.spk:4:5: overflow: proved",
      "p.spk:8:5: overflow: proved",
      "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 0
  end

  it "checks a narrowing conversion against the target's range" do
    code, lines = prove(<<-SPK)
      class Narrow
        def free(x : Int32) : UInt8
          x.to_u8
        end

        def bounded(x : Int32) : UInt8
          expects x >= 0, x <= 255
          x.to_u8
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:5: overflow: counterexample, when x = -1",
      "p.spk:8:5: overflow: proved",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "checks the right side of && only where the left side is true" do
    code, lines = prove(<<-SPK)
      class Guard
        def f(a : Int32, b : Int32) : Bool
          ok = b != 0 && a / b > 1
          ok
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:20: division by zero: proved",
      "p.spk:3:20: overflow: counterexample, when a = -2147483648, b = -1",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "proves a block's maintains in each copy of a yielding method's yields" do
    code, lines = prove(<<-SPK)
      class C
        @total : Int32 = 0

        def twice
          yield 1
          yield 2
        end

        def ref m
          @total = 0
          twice do |x|
            maintains @total <= 2
            @total += x
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:12:17: maintains @total <= 2 at the start of a run of the block at 11:5, yield 1 of 2 in twice: proved",
      "p.spk:12:17: maintains @total <= 2 after a run of the block at 11:5, yield 1 of 2 in twice: proved",
      "p.spk:12:17: maintains @total <= 2 at the start of a run of the block at 11:5, yield 2 of 2 in twice: proved",
      "p.spk:12:17: maintains @total <= 2 after a run of the block at 11:5, yield 2 of 2 in twice: counterexample",
      "p.spk:13:7: overflow: proved",
      "p.spk:13:7: overflow: proved",
      "5 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "unrolls a block that runs a few fixed times, proving what an invariant cannot say" do
    _, lines = prove(<<-SPK)
      class C
        @total : Int32 = 0

        def ref m
          @total = 0
          5.times do |i|
            maintains @total <= 5
            @total += 1
          end
        end

        def ref n
          @total = 0
          (1..4).each do |i|
            maintains @total <= 10
            next if i == 2
            @total += i.to_i32
          end
        end

        def ref o : Int32
          guarantees result == 12
          @total = 0
          3.times do |i|
            @total += 4
          end
          @total
        end
      end
      SPK
    lines.should eq [
      "p.spk:7:17: maintains @total <= 5 at the start of a run of the block at 6:5: proved",
      "p.spk:7:17: maintains @total <= 5 after a run of the block at 6:5: proved",
      "p.spk:8:7: overflow: proved",
      "p.spk:15:17: maintains @total <= 10 at the start of a run of the block at 14:5: proved",
      "p.spk:15:17: maintains @total <= 10 after a run of the block at 14:5 (next at 16:7): proved",
      "p.spk:15:17: maintains @total <= 10 after a run of the block at 14:5: proved",
      "p.spk:17:7: overflow: proved",
      "p.spk:17:17: overflow: proved",
      "p.spk:22:16: guarantees result == 12: proved",
      "p.spk:25:7: overflow: proved",
      "10 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "knows a typed constant's value only when its type is an integer" do
    _, lines = prove(<<-SPK)
      class C
        MOST : USize = 100
        RATE : Float64 = 5

        def room(n : USize) : USize
          expects n <= MOST
          MOST - n
        end

        def half : Bool
          guarantees result
          RATE / 2 == 2.0
        end
      end
      SPK
    lines[0].should eq "p.spk:7:5: overflow: proved"
    lines[1].should contain "guarantees result: counterexample"
  end

  it "unrolls a count or range bound given by a constant" do
    _, lines = prove(<<-SPK)
      class Limits
        RUNS = 4
        MANY = 9
      end

      class C
        N = 5
        @total : Int32 = 0

        def ref m
          @total = 0
          N.to_usize.times do |i|
            maintains @total <= 5
            @total += 1
          end
          @total = 0
          Limits::RUNS.usize.times do |i|
            maintains @total <= 4
            @total += 1
          end
          @total = 0
          (0...N.to_usize).each do |i|
            maintains @total <= 5
            @total += 1
          end
          @total = 0
          Limits::MANY.to_usize.times do |i|
            maintains @total <= 9
            @total += 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:12:5: overflow: proved",
      "p.spk:13:17: maintains @total <= 5 at the start of a run of the block at 12:5: proved",
      "p.spk:13:17: maintains @total <= 5 after a run of the block at 12:5: proved",
      "p.spk:14:7: overflow: proved",
      "p.spk:17:5: wraps: .usize",
      "p.spk:18:17: maintains @total <= 4 at the start of a run of the block at 17:5: proved",
      "p.spk:18:17: maintains @total <= 4 after a run of the block at 17:5: proved",
      "p.spk:19:7: overflow: proved",
      "p.spk:22:10: overflow: proved",
      "p.spk:23:17: maintains @total <= 5 at the start of a run of the block at 22:5: proved",
      "p.spk:23:17: maintains @total <= 5 after a run of the block at 22:5: proved",
      "p.spk:24:7: overflow: proved",
      "p.spk:27:5: overflow: proved",
      "p.spk:28:17: maintains @total <= 9 at the start of a run of the block at 27:5: proved",
      "p.spk:28:17: maintains @total <= 9 after a run of the block at 27:5: counterexample, when @total in the loop = 9",
      "p.spk:29:7: overflow: proved",
      "14 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 1 wrapping",
    ]
  end

  it "keeps apart separate checks reported at one position" do
    _, lines = prove(<<-SPK)
      class C
        def m(a : Int32, b : Int32) : Int32
          3.times do |i|
            a * b + 1
          end
          a
        end
      end
      SPK
    lines.count(&.starts_with?("p.spk:4:7: overflow: counterexample")).should eq 2
  end

  it "names the unrolled run that breaks a clause, and unrolls a yielding method's loop" do
    _, lines = prove(<<-SPK)
      class C
        @total : Int32 = 0

        def many
          5.times do |i|
            yield 1
          end
        end

        def ref m
          @total = 0
          many do |x|
            maintains @total <= 2
            @total += x
          end
        end
      end
      SPK
    lines.should contain "p.spk:13:17: maintains @total <= 2 after a run of the block at 12:5: counterexample in run 3 of 5"
  end

  it "keeps the invariant for a block with a break, a count above 8, or a count not written out" do
    _, lines = prove(<<-SPK)
      class C
        @total : Int32 = 0

        def ref m(k : Int32)
          @total = 0
          9.times do |i|
            maintains @total <= 9
            @total += 1
          end
          @total = 0
          3.times do |i|
            maintains @total <= 3
            break if @total > 5
            @total += 1
          end
        end
      end
      SPK
    lines.should contain "p.spk:7:17: maintains @total <= 9 after a run of the block at 6:5: counterexample, when @total in the loop = 9"
    lines.should contain "p.spk:12:17: maintains @total <= 3 after a run of the block at 11:5: counterexample, when @total in the loop = 3"
  end

  it "finds a yielding method that breaks a block's maintains between yields" do
    _, lines = prove(<<-SPK)
      class C
        @total : Int32 = 0

        def ref meddle
          yield 1
          reset
          yield 2
        end

        def ref reset
          @total = -5
        end

        def ref m
          @total = 0
          meddle do |x|
            maintains @total >= 0
            @total += x
          end
        end
      end
      SPK
    lines.should contain "p.spk:17:17: maintains @total >= 0 at the start of a run of the block at 16:5, yield 2 of 2 in meddle: counterexample"
  end

  it "keeps a block's maintains between the runs in a yielding method's loop" do
    _, lines = prove(<<-SPK)
      class C
        def b(xs : Array(Int32)) : Array(Int32)
          count : Int32 = 0
          xs.map do |x|
            maintains count >= 0, count < 1000
            count += 1 if count < 999
            x
          end
        end

        def c(xs : Array(Int32)) : Int32
          guarantees result >= 0
          seen = 0
          xs.find do |x|
            maintains seen >= 0
            next false if x < 0
            seen = x
            x > 10
          end
          seen
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:17: maintains count >= 0 at the start of a run of the block at 4:5: proved",
      "p.spk:5:17: maintains count >= 0 after a run of the block at 4:5: proved",
      "p.spk:5:17: maintains count >= 0 between runs of the block at 4:5: proved",
      "p.spk:5:29: maintains count < 1000 at the start of a run of the block at 4:5: proved",
      "p.spk:5:29: maintains count < 1000 after a run of the block at 4:5: proved",
      "p.spk:5:29: maintains count < 1000 between runs of the block at 4:5: proved",
      "p.spk:6:7: overflow: proved",
      "p.spk:12:16: guarantees result >= 0: proved",
      "p.spk:15:17: maintains seen >= 0 at the start of a run of the block at 14:5: proved",
      "p.spk:15:17: maintains seen >= 0 after a run of the block at 14:5 (next at 16:7): proved",
      "p.spk:15:17: maintains seen >= 0 after a run of the block at 14:5: proved",
      "p.spk:15:17: maintains seen >= 0 between runs of the block at 14:5: proved",
      "12 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves a loop's maintains on entry and after a pass, and assumes it after the loop" do
    _, lines = prove(<<-SPK)
      class C
        def m(n : Int32) : Int32
          expects n >= 0
          guarantees result == n
          i = 0
          while i < n
            maintains i <= n
            i += 1
          end
          i
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:16: guarantees result == n: proved",
      "p.spk:7:17: maintains i <= n on entry to the loop at 6:5: proved",
      "p.spk:7:17: maintains i <= n after a pass of the loop at 6:5: proved",
      "p.spk:8:7: overflow: proved",
      "4 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "finds a pass that breaks a loop's maintains" do
    _, lines = prove(<<-SPK)
      class C
        def m(n : Int32) : Int32
          expects n >= 0
          i = 0
          while i < n
            maintains i <= n
            i += 2
          end
          i
        end
      end
      SPK
    lines.should eq [
      "p.spk:6:17: maintains i <= n on entry to the loop at 5:5: proved",
      "p.spk:6:17: maintains i <= n after a pass of the loop at 5:5: counterexample, when i = -1, n = 0",
      "p.spk:7:7: overflow: counterexample, when i = 2147483646",
      "1 proved, 0 proved assuming, 2 unproved (2 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves maintains at next and merges each break with the loop's end" do
    _, lines = prove(<<-SPK)
      class C
        def m(n : Int32) : Int32
          expects n >= 0
          guarantees result == n
          i = 0
          loop do
            maintains 0 <= i && i <= n
            if i < n
              i += 1
              next
            end
            break
          end
          i
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:16: guarantees result == n: proved",
      "p.spk:7:17: maintains 0 <= i && i <= n on entry to the loop at 6:5: proved",
      "p.spk:7:17: maintains 0 <= i && i <= n after a pass of the loop at 6:5 (next at 10:9): proved",
      "p.spk:9:9: overflow: proved",
      "4 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "forgets what a loop changes and keeps what it does not" do
    _, lines = prove(<<-SPK)
      class C
        @n : Int32 = 0
        @items : Array(Int32) = [] of Int32

        def ref m(k : Int32)
          expects k < 10
          @n = 5
          while @items.size < 3
            @items << k + 1
            @n += 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:9:17: overflow: proved",
      "p.spk:10:7: overflow: counterexample, when @n in the loop = 2147483647",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves a times block's maintains at the start and end of a run, with its index below the count" do
    _, lines = prove(<<-SPK)
      class C
        def m(n : USize) : USize
          guarantees result <= 100
          best : USize = 100
          n.times do |i|
            maintains best <= 100
            q = 100 / (n - i)
            best = q if q < best
          end
          best
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result <= 100: proved",
      "p.spk:6:17: maintains best <= 100 at the start of a run of the block at 5:5: proved",
      "p.spk:6:17: maintains best <= 100 after a run of the block at 5:5: proved",
      "p.spk:7:11: division by zero: proved",
      "p.spk:7:11: overflow: proved",
      "p.spk:7:18: overflow: proved",
      "6 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves a block's maintains at the start of a run only when a run happens" do
    _, lines = prove(<<-SPK)
      class C
        def m(xs : Array(Int32)) : Int32
          seen = 0
          xs.each do |x|
            maintains xs.size > 0
            seen = x
          end
          seen
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:17: maintains xs.size > 0 at the start of a run of the block at 4:5: proved",
      "p.spk:5:17: maintains xs.size > 0 after a run of the block at 4:5: proved",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves a block's maintains at next, and joins each break with the state after the call" do
    _, lines = prove(<<-SPK)
      class C
        def m(xs : Array(Int32)) : Int32
          guarantees result >= 0
          found = 0
          xs.each do |x|
            maintains found >= 0
            next if x < 0
            if x > 10
              found = x
              break
            end
            found = 1
          end
          found
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result >= 0: proved",
      "p.spk:6:17: maintains found >= 0 at the start of a run of the block at 5:5: proved",
      "p.spk:6:17: maintains found >= 0 after a run of the block at 5:5 (next at 7:7): proved",
      "p.spk:6:17: maintains found >= 0 after a run of the block at 5:5: proved",
      "4 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "walks a block without maintains, keeping what it does not change" do
    _, lines = prove(<<-SPK)
      class C
        maintains @n <= 10

        @n : Int32 = 0
        @items : Array(Int32) = [] of Int32

        def ref fill(k : USize)
          k.times do |i|
            @items << 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @n <= 10 after C.new: proved",
      "p.spk:2:13: maintains @n <= 10 after C.fill: proved",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "walks a loop from its checkpoint, and knows after it that the last pass reached it" do
    _, lines = prove(<<-SPK)
      class C
        def m(n : Int32) : Int32
          expects n >= 0, n < 1000
          guarantees result == 2 * n
          i = 0
          total = 0
          while i < n
            i += 1
            total += 2
            maintains total == 2 * i, i <= n
          end
          total
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:16: guarantees result == 2 * n: proved",
      "p.spk:8:7: overflow: proved",
      "p.spk:9:7: overflow: proved",
      "p.spk:10:17: maintains total == 2 * i on first reaching it in the loop at 7:5: proved",
      "p.spk:10:17: maintains total == 2 * i on reaching it again in the loop at 7:5: proved",
      "p.spk:10:33: maintains i <= n on first reaching it in the loop at 7:5: proved",
      "p.spk:10:33: maintains i <= n on reaching it again in the loop at 7:5: proved",
      "7 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "finds the first pass or a later one that breaks a checkpoint" do
    _, lines = prove(<<-SPK)
      class C
        def m(n : Int32)
          expects n > 0, n < 100
          i = 0
          until i >= n
            i += 2
            maintains i <= n
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:6:7: overflow: proved",
      "p.spk:7:17: maintains i <= n on first reaching it in the loop at 5:5: counterexample, when n = 1",
      "p.spk:7:17: maintains i <= n on reaching it again in the loop at 5:5: counterexample, when i = 0, n = 1",
      "1 proved, 0 proved assuming, 2 unproved (2 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "steps a times block's index from its checkpoint, so the last run gives the count" do
    _, lines = prove(<<-SPK)
      class C
        maintains @items.size == @count

        @items : Array(Bool)
        @count : USize

        def self.new(count : USize)
          @items = [] of Bool
          @count = count
          count.times do |i|
            @items << false
            maintains @items.size == i + 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @items.size == @count after C.new: proved",
      "p.spk:12:17: maintains @items.size == i + 1 on first reaching it in the block at 10:5: proved",
      "p.spk:12:17: maintains @items.size == i + 1 on reaching it again in the block at 10:5: proved",
      "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "steps each_with_index's index from its checkpoint, and joins each next and break" do
    _, lines = prove(<<-SPK)
      class C
        def m(xs : Array(U8)) : USize
          count : USize = 0
          xs.each_with_index do |x, j|
            break if x == 9
            count += 1
            maintains count == j + 1
            next if x == 0
            count += 0
          end
          count
        end
      end
      SPK
    lines.should eq [
      "p.spk:6:7: overflow: proved",
      "p.spk:7:17: maintains count == j + 1 on first reaching it in the block at 4:5: proved",
      "p.spk:7:17: maintains count == j + 1 on reaching it again in the block at 4:5: proved",
      "p.spk:9:7: overflow: proved",
      "4 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves a checkpoint in a yielding method's copy where it stands" do
    _, lines = prove(<<-SPK)
      class C
        def twice(&block : Int32 -> None)
          yield 1
          yield 2
        end

        def m
          total = 0
          twice do |v|
            total += v
            maintains total <= 3
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:10:7: overflow: proved",
      "p.spk:10:7: overflow: proved",
      "p.spk:11:17: maintains total <= 3 at the checkpoint: proved",
      "p.spk:11:17: maintains total <= 3 at the checkpoint: proved",
      "4 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves each branch of an if under its condition" do
    _, lines = prove(<<-SPK)
      class C
        def m(a : UInt8) : UInt8
          if a < 255
            a + 1
          else
            a - 1
          end
        end

        def n(a : UInt8) : UInt8
          unless a == 0
            a - 1
          else
            a + 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:7: overflow: proved",
      "p.spk:6:7: overflow: proved",
      "p.spk:12:7: overflow: proved",
      "p.spk:14:7: overflow: proved",
      "4 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "joins the branches' values and fields after an if" do
    _, lines = prove(<<-SPK)
      class C
        @x : Int32 = 0

        def ref m(a : Int32) : Int32
          guarantees result >= 0, @x <= 10
          if a > 10
            @x = 10
          else
            @x = 0
          end
          b = a > 0 ? a : 0
          b
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:16: guarantees result >= 0: proved",
      "p.spk:5:29: guarantees @x <= 10: proved",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves guarantees at each early return" do
    _, lines = prove(<<-SPK)
      class C
        def m(a : Int32) : Int32
          guarantees result > 0
          return 1 if a < 1
          return 2 unless a < 100
          a
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result > 0 (return at 4:5): proved",
      "p.spk:3:16: guarantees result > 0 (return at 5:5): proved",
      "p.spk:3:16: guarantees result > 0: proved",
      "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "assumes what a path that raises does not reach" do
    _, lines = prove(<<-SPK)
      class C
        def m!(a : Int32) : Int32
          raise if a < 1
          a - 1
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:5: overflow: proved",
      "1 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "takes a case's when under its pattern and the else under none" do
    _, lines = prove(<<-SPK)
      class C
        def m(a : Int8) : Int8
          case a
          when -128 then 0
          when 127 then a - 1
          else a + 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:19: overflow: proved",
      "p.spk:6:10: overflow: proved",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "ends the walk when every branch returns" do
    _, lines = prove(<<-SPK)
      class C
        def m(a : Int32) : Int32
          guarantees result != 0
          if a > 0
            return a
          else
            return 1
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:16: guarantees result != 0 (return at 5:7): proved",
      "p.spk:3:16: guarantees result != 0 (return at 7:7): proved",
      "2 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves a callee's expects and assumes its guarantees" do
    _, lines = prove(<<-SPK)
      class C
        def half(a : Int32) : Int32
          expects a >= 0
          guarantees result >= 0, result <= a
          a / 2
        end

        def m(a : Int32) : Int32
          b = half(a)
          b + 1
        end

        def n(a : Int32) : Int32
          return 0 if a < 0
          b = half(a)
          a - b
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:16: guarantees result >= 0: proved",
      "p.spk:4:29: guarantees result <= a: proved",
      "p.spk:5:5: division by zero: proved",
      "p.spk:5:5: overflow: proved",
      "p.spk:9:9: expects a >= 0 of C.half: counterexample, when a = -1",
      "p.spk:10:5: overflow: counterexample",
      "p.spk:15:9: expects a >= 0 of C.half: proved",
      "p.spk:16:5: overflow: proved",
      "6 proved, 0 proved assuming, 2 unproved (2 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "keeps the size of an array of objects over a call that can reach no such array" do
    _, lines = prove(<<-SPK)
      class Item
        getter count : USize = 0
        @all : Array(Item)? = nil

        def ref add
          @count &+= 1
        end
      end

      class Part
        getter count : USize = 0

        def ref add
          @count &+= 1
        end
      end

      class Shop
        getter items : Array(Item) = [] of Item
        getter parts : Array(Part) = [] of Part

        def ref items_add
          guarantees @items.size == old(@items.size)
          if item = @items[0]?
            item.add
          end
        end

        def ref parts_add
          guarantees @parts.size == old(@parts.size)
          if part = @parts[0]?
            part.add
          end
        end
      end
      SPK
    lines.any?(&.starts_with?("p.spk:23:16: guarantees @items.size == old(@items.size): counterexample")).should be_true
    lines.should contain "p.spk:30:16: guarantees @parts.size == old(@parts.size): proved"
  end

  it "reads an array's size after the argument it is given, which may change it" do
    _, lines = prove(<<-SPK)
      class Shop
        getter items : Array(USize) = [] of USize

        def ref empty : USize
          guarantees @items.size == 0
          @items.clear
          0
        end

        def ref push
          guarantees @items.size == old(@items.size) + 1
          @items.push(empty)
        end

        def ref unshift
          guarantees @items.size == 1
          @items.unshift(empty)
        end
      end
      SPK
    lines.any?(&.starts_with?("p.spk:11:16: guarantees @items.size == old(@items.size) + 1: counterexample")).should be_true
    lines.should contain "p.spk:16:16: guarantees @items.size == 1: proved"
  end

  it "forgets what an operator or an index that runs a method may change" do
    code, lines = prove(<<-SPK)
      class Keeper
        @xs : Array(USize)

        def self.new(xs : Array(USize))
          @xs = xs
        end

        def ref <<(n : USize) : USize
          @xs.clear
          n
        end

        def ref ^(n : USize) : USize
          @xs.clear
          n
        end

        def ref [](n : USize) : USize
          @xs.clear
          n
        end

        def ref ==(k : box Keeper) : Bool
          @xs.clear
          true
        end
      end

      primitive P
        def push(k : Keeper, xs : Array(USize)) : USize
          guarantees result == old(xs.size)
          k << 1
          xs.size
        end

        def bits(k : Keeper, xs : Array(USize)) : USize
          guarantees result == old(xs.size)
          k ^ 1
          xs.size
        end

        def index(k : Keeper, xs : Array(USize)) : USize
          guarantees result == old(xs.size)
          k[1]
          xs.size
        end

        def equal(k : Keeper, xs : Array(USize)) : USize
          guarantees result == old(xs.size)
          k == k
          xs.size
        end

        def loop(k : Keeper, xs : Array(USize)) : USize
          guarantees result == old(xs.size)
          3.times { k << 1 }
          xs.size
        end

        def other(k : Keeper, names : Array(String), n : USize) : USize
          guarantees result == old(names.size)
          k << (n & 3)
          names.size
        end
      end
      SPK
    lines.count(&.includes?("guarantees result == old(xs.size): counterexample")).should eq 5
    lines.any?(&.ends_with?("guarantees result == old(names.size): proved")).should be_true
    code.should eq 1
  end

  it "follows an insertion" do
    _, lines = prove(<<-SPK)
      class Row
        @xs : Array(Int64) = [] of Int64

        def ref put(i : USize, x : Int64)
          expects i <= @xs.size
          guarantees @xs.size == old(@xs.size) + 1, @xs[i]? == x
          guarantees i == 0 || @xs[i &- 1]? == old(@xs[i &- 1]?)
          guarantees i == old(@xs.size) || @xs[i + 1]? == old(@xs[i]?)
          @xs.insert!(i, x) rescue unreachable
        end

        def ref small(i : USize)
          expects @xs.all? { |x| x < 10 }
          guarantees @xs.all? { |x| x < 10 }
          @xs.insert!(i, 3) rescue nil
        end

        def ref past(i : USize)
          guarantees @xs.size == old(@xs.size) + 1
          @xs.insert!(i, 3) rescue nil
        end

        def ref unchecked(i : USize)
          @xs.insert!(i, 30) rescue unreachable
        end
      end
      SPK
    lines.count(&.ends_with?(": proved")).should eq 6
    lines.any?(&.starts_with?("p.spk:19:16: guarantees @xs.size == old(@xs.size) + 1: counterexample")).should be_true
    lines.any?(&.starts_with?("p.spk:24:31: unreachable: counterexample")).should be_true
  end

  it "asks for what an old value needs whatever is tested before it" do
    _, lines = prove(<<-SPK)
      primitive P
        def share(n : USize, d : USize) : USize
          guarantees d == 0 || result == old(n / d)
          d == 0 ? 0 : n / d
        end

        def given(n : USize, d : USize) : USize
          expects d > 0
          guarantees d == 0 || result == old(n / d)
          n / d
        end
      end
      SPK
    lines.any?(&.starts_with?("p.spk:3:16: guarantees d == 0 || result == old(n / d): counterexample, or its `old(…)` stops the program: it is worked out on entry, whatever is tested before it, when d = 0")).should be_true
    lines.should contain "p.spk:9:16: guarantees d == 0 || result == old(n / d): proved"
  end

  it "no longer knows an array once an object given it is stored" do
    _, lines = prove(<<-SPK)
      class Item
        @all : Array(Item)

        def self.new(all : Array(Item))
          @all = all
        end
      end

      class Shop
        @items : Array(Item) = [] of Item

        def ref fill
          guarantees @items.size == old(@items.size) + 1
          @items << Item.new(@items)
        end
      end
      SPK
    lines.any?(&.starts_with?("p.spk:13:16: not covered: guarantees @items.size == old(@items.size) + 1")).should be_true
  end

  it "keeps a local array unshared that a block method is called on, unless the method gives it out" do
    _, lines = prove(<<-SPK)
      class Array(A)
        def seen(&block : A -> Bool) : Array(A)
          each { |x| yield x }
          self
        end
      end

      class Shelf
        @n : USize = 0

        def ref look
          @n &+= 1
        end
      end

      primitive P
        def first(xs : box Array(USize)) : USize
          expects xs.size > 0
          xs[0]! rescue 0
        end

        def kept(shelf : ref Shelf) : USize
          a = [2, 9] of USize
          shelf.look
          n = first(a)
          big = a.select { |x| x > 3 }
          n
        end

        def given(shelf : ref Shelf) : USize
          a = [2, 9] of USize
          b = a.seen { |x| x > 3 }
          b.clear
          first(a)
        end
      end
      SPK
    lines.should contain "p.spk:25:9: expects xs.size > 0 of P.first: proved"
    lines.any?(&.starts_with?("p.spk:34:5: expects xs.size > 0 of P.first: counterexample")).should be_true
  end

  it "keeps what each of several calls in a constructor promises" do
    code, lines = prove(<<-SPK)
      class Producer
        maintains @next >= 1, @next <= 10

        @next : USize = 1
        @in_flight : USize = 0

        def self.new
          5.times { _send_next }
          @in_flight -= 1
          _send_next
        end

        def ref _send_next
          expects @next < 10, @in_flight < 5
          guarantees @next == old(@next) + 1, @in_flight == old(@in_flight) + 1
          @next += 1
          @in_flight += 1
        end
      end
      SPK
    code.should eq 0
    lines.last.should contain " 0 unproved "
  end

  it "proves the expects of a call on another object and of a constructor" do
    _, lines = prove(<<-SPK)
      class Box
        @size : Int32 = 0

        def self.new(size : Int32)
          expects size > 0
          @size = size
        end

        def take(n : Int32) : Int32
          expects n > 0, n <= @size
          n
        end
      end

      class User
        def m(n : Int32) : Int32
          box = Box.new(n)
          box.take(1)
        end
      end
      SPK
    lines.should eq [
      "p.spk:17:11: expects size > 0 of Box.new: counterexample, when n = 0",
      "p.spk:18:5: expects n > 0 of Box.take: proved",
      "p.spk:18:5: expects n <= @size of Box.take: proved",
      "2 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves the expects of a message but assumes nothing of what it does" do
    _, lines = prove(<<-SPK)
      actor Counter
        @count : UInt8 = 0

        on add(n : UInt8)
          expects n < 10
          @count = n
        end

        on go(n : UInt8)
          self <~ add(n)
          @count + 1
        end
      end
      SPK
    lines.should eq [
      "p.spk:10:5: expects n < 10 of Counter.add: counterexample, when n = 10",
      "p.spk:11:5: overflow: counterexample, when @count = 255",
      "0 proved, 0 proved assuming, 2 unproved (2 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves maintains where a method raises" do
    code, lines = prove(<<-SPK)
      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref bad!(n : USize)
          @a = n
          raise if n == 3
          @b = n
        end

        def ref index!(xs : val Array(USize), n : USize)
          @a = n
          x : USize = xs[n]!
          @a = x
          @b = x
        end

        def ref good!(n : USize)
          raise if n == 3
          @a = n
          @b = n
        end

        def ref mended!(n : USize)
          @a = n
          begin
            raise if n == 3
          rescue
            @a = @b
            raise
          end
          @b = n
        end
      end
      SPK
    lines.should contain "p.spk:2:13: maintains @a == @b after T.bad!: proved, assuming T.bad!, T.index!"
    lines.should contain "p.spk:2:13: maintains @a == @b after T.bad! raises: counterexample, when @b = 0, n = 3"
    lines.count(&.starts_with?("p.spk:2:13: maintains @a == @b after T.index! raises: counterexample")).should eq 1
    lines.should contain "p.spk:2:13: maintains @a == @b after T.good! raises: proved, assuming T.bad!, T.index!"
    lines.should contain "p.spk:2:13: maintains @a == @b after T.mended! raises: proved, assuming T.bad!, T.index!"
    code.should eq 1
  end

  it "does not take an object's fields as they were before a call that raised" do
    code, lines = prove(<<-SPK)
      class Box
        @n : USize = 0

        def n : USize
          @n
        end

        def ref add!
          begin
            @n = 5
          ensure
            @n = 5
          end
          raise
        end
      end

      class User
        def ref take(n : USize)
          expects n == 0
        end

        def ref go
          b = Box.new
          begin
            b.add!
          rescue
            take(b.n)
          end
        end
      end
      SPK
    lines.should contain "p.spk:28:7: expects n == 0 of User.take: counterexample"
    code.should eq 1
  end

  it "does not let a helper take for granted a maintains its caller has broken" do
    code, lines = prove(<<-SPK)
      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref go
          expects @a < 10
          @a += 1
          _check
        end

        def ref _check
          guarantees @a == @b
        end
      end
      SPK
    lines.should contain "p.spk:2:13: maintains @a == @b after T.go: proved, assuming T._check"
    lines.should contain "p.spk:13:16: guarantees @a == @b: counterexample, when @a = 1, @b = 0"
    code.should eq 1
  end

  it "proves a helper that restores maintains, and its caller" do
    code, lines = prove(<<-SPK)
      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref go
          expects @a < 10
          @a += 1
          _fix
        end

        def ref _fix
          guarantees @a == @b, @a == old(@a)
          @b = @a
        end
      end
      SPK
    lines.should contain "p.spk:2:13: maintains @a == @b after T.go: proved"
    lines.should contain "p.spk:13:16: guarantees @a == @b: proved"
    code.should eq 0
  end

  it "does not let a method that only reads take a broken maintains for granted" do
    code, lines = prove(<<-SPK)
      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref go
          expects @a < 10
          @a += 1
          @b = same
        end

        def same : USize
          guarantees result == @a
          n = @b
          n
        end
      end
      SPK
    lines.should contain "p.spk:13:16: guarantees result == @a: counterexample, when @a = 0, @b = 1"
    code.should eq 1
  end

  it "passes on that maintains fails before a call on self" do
    code, lines = prove(<<-SPK)
      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref go
          expects @a < 10
          @a += 1
          touch
        end

        def ref touch
          guarantees @a == @b
          @b = @b
        end
      end
      SPK
    lines.should contain "p.spk:2:13: maintains @a == @b after T.touch: proved, assuming T.go"
    lines.should contain "p.spk:9:5: maintains @a == @b before T.touch: counterexample, when @a = 0, @b = 0"
    lines.should contain "p.spk:13:16: guarantees @a == @b: proved, assuming T.go"
    code.should eq 1
  end

  it "asks a helper that other objects call to keep maintains" do
    code, lines = prove(<<-SPK)
      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref _break
          expects @a < 10
          @a += 1
        end

        def ref touch
          guarantees @a == @b
          @a = @a
        end
      end

      primitive Use
        def run(t : T)
          t._break
          t.touch
        end
      end
      SPK
    lines.should contain "p.spk:2:13: maintains @a == @b after T._break: counterexample, when @a = 0, @b = 0"
    lines.should contain "p.spk:12:16: guarantees @a == @b: proved, assuming T._break"
    code.should eq 1
  end

  it "asks for maintains before a call that may call back" do
    code, lines = prove(<<-SPK)
      class Poker
        def poke(t : T) : USize
          t.same
        end
      end

      class T
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref go(p : Poker) : USize
          expects @a < 10
          @a += 1
          n = p.poke(self)
          @b = @a
          n
        end

        def same : USize
          guarantees result == @a
          n = @b
          n
        end
      end
      SPK
    lines.should contain "p.spk:15:9: maintains @a == @b before `poke`, which may call back into this `T`: counterexample, when @a = 0, @b = 0"
    lines.should contain "p.spk:21:16: guarantees result == @a: proved, assuming T.go"
    code.should eq 1
  end

  it "proves maintains before a call on self that assumes it" do
    _, lines = prove(<<-SPK)
      class C
        maintains @x >= 0

        @x : Int32 = 0

        def ref bump
          @x += 0
        end

        def ref m(a : Int32)
          @x = a
          bump
          @x = 0
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @x >= 0 after C.new: proved",
      "p.spk:2:13: maintains @x >= 0 after C.bump: proved, assuming C.m",
      "p.spk:2:13: maintains @x >= 0 after C.m: proved, assuming C.m",
      "p.spk:7:5: overflow: proved, assuming C.m",
      "p.spk:12:5: maintains @x >= 0 before C.bump: counterexample, when a = -1",
      "1 proved, 3 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "knows that a write to an index may fail, and what its `rescue` then does" do
    _, lines = prove(<<-SPK)
      primitive P
        def divide(xs : Array(USize)) : USize
          n : USize = 1
          begin
            xs[9]! = 5
          rescue
            n = 0
          end
          10 / n
        end

        def zero(xs : Array(USize), i : USize)
          expects i < xs.size
          xs[i]! = 0 rescue unreachable
          xs[i + 1]! = 0 rescue unreachable
        end
      end
      SPK
    lines.select(&.matches?(/zero|unreachable/)).map(&.sub(/, when.*/, "")).should eq [
      "p.spk:9:5: division by zero: counterexample",
      "p.spk:14:23: unreachable: proved",
      "p.spk:15:27: unreachable: counterexample",
    ]
  end

  it "keeps what it knows of an array through consume" do
    _, lines = prove(<<-SPK)
      class Bag
        maintains @items.size == @n

        @items : Array(Int64)
        @n : USize

        def self.new(n : USize, items : iso Array(Int64))
          expects items.size == n
          @n = n
          @items = consume items
        end

        def ref clear(i : USize)
          expects i < @n
          @items[i]! = 0 rescue unreachable
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @items.size == @n after Bag.new: proved",
      "p.spk:2:13: maintains @items.size == @n after Bag.clear: proved",
      "p.spk:15:27: unreachable: proved",
      "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "follows an array's size through push and pop!, and reads a one-line getter" do
    _, lines = prove(<<-SPK)
      class Stack
        maintains @items.size <= @limit

        @items : Array(USize) = [] of USize
        @limit : USize = 4

        def ref push(x : USize)
          expects size < @limit
          guarantees size == old(size) + 1
          @items.push(x)
        end

        def ref add(x : USize)
          @items << x
        end

        def ref pop! : USize
          guarantees size == old(size) - 1
          @items.pop!
        end

        def size : USize
          @items.size
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @items.size <= @limit after Stack.new: proved",
      "p.spk:2:13: maintains @items.size <= @limit after Stack.push: proved, assuming Stack.add",
      "p.spk:2:13: maintains @items.size <= @limit after Stack.add: counterexample, when @items.size = 4, @limit = 4",
      "p.spk:2:13: maintains @items.size <= @limit after Stack.pop!: proved, assuming Stack.add",
      "p.spk:2:13: maintains @items.size <= @limit after Stack.pop! raises: proved, assuming Stack.add",
      "p.spk:9:16: guarantees size == old(size) + 1: proved, assuming Stack.add",
      "p.spk:18:16: guarantees size == old(size) - 1: proved, assuming Stack.add",
      "1 proved, 5 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "knows an optional from shift? is present only when the array was not empty" do
    _, lines = prove(<<-SPK)
      class Queue
        maintains @items.size == @count

        @items : Array(USize) = [] of USize
        @count : USize = 0

        def ref take : USize
          if item = @items.shift?
            @count -= 1
            item
          else
            0
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @items.size == @count after Queue.new: proved",
      "p.spk:2:13: maintains @items.size == @count after Queue.take: proved",
      "p.spk:9:7: overflow: proved",
      "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "walks a rescue from each point in the body that may raise" do
    _, lines = prove(<<-SPK)
      class C
        @items : Array(USize) = [] of USize

        def ref drop(i : USize) : USize
          guarantees result <= 1
          begin
            raise if i > 5
            @items.pop!
            1
          rescue
            @items.size
          end
        end

        def ref pop : USize
          guarantees result <= 1
          begin
            @items.pop!
            1
          rescue
            @items.size
          end
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:16: guarantees result <= 1: counterexample, when @items.size = 2, i = 6",
      "p.spk:16:16: guarantees result <= 1: proved",
      "1 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "changes an array's size through every alias of it" do
    _, lines = prove(<<-SPK)
      class C
        @items : Array(USize) = [] of USize

        def ref m
          guarantees @items.size == old(@items.size) + 1
          other = @items
          other << 1
        end
      end
      SPK
    lines.should eq [
      "p.spk:5:16: guarantees @items.size == old(@items.size) + 1: proved",
      "1 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "proves under the assumption that a method not proved keeps its promises" do
    _, lines = prove(<<-SPK)
      class Counter
        maintains @n <= 10

        @n : Int32 = 0
        @items : Array(Int32) = [] of Int32

        def twice
          yield 1
          yield 2
        end

        def ref fill
          twice do |x|
            maintains @n >= 0
            @n += x
          end
        end

        def ref add
          expects @n < 10
          @n += 1
          fill
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @n <= 10 after Counter.new: proved",
      "p.spk:2:13: maintains @n <= 10 after Counter.fill: counterexample, when @n = 8",
      "p.spk:2:13: maintains @n <= 10 after Counter.add: proved, assuming Counter.fill",
      "p.spk:14:17: maintains @n >= 0 at the start of a run of the block at 13:5, yield 1 of 2 in twice: counterexample, when @n = -1",
      "p.spk:14:17: maintains @n >= 0 after a run of the block at 13:5, yield 1 of 2 in twice: proved, assuming Counter.fill",
      "p.spk:14:17: maintains @n >= 0 at the start of a run of the block at 13:5, yield 2 of 2 in twice: proved, assuming Counter.fill",
      "p.spk:14:17: maintains @n >= 0 after a run of the block at 13:5, yield 2 of 2 in twice: proved, assuming Counter.fill",
      "p.spk:15:7: overflow: proved, assuming Counter.fill",
      "p.spk:15:7: overflow: proved, assuming Counter.fill",
      "p.spk:21:5: overflow: proved, assuming Counter.fill",
      "p.spk:22:5: maintains @n <= 10 before Counter.fill: proved, assuming Counter.fill",
      "1 proved, 8 proved assuming, 2 unproved (2 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "names the method that breaks a promise, not those that rely on it" do
    _, lines = prove(<<-SPK)
      class Chain
        @x : Int32 = 0

        def ref grow
          guarantees @x >= 0
          begin
            @x = 0
          ensure
            @x = 1
          end
        end

        def ref fill
          guarantees @x >= 0
          grow
        end

        def ref take : Int32
          guarantees result >= 0
          fill
          @x
        end
      end
      SPK
    lines.should eq [
      "p.spk:6:5: not covered: an ensure; the rest of Chain.grow is not checked",
      "p.spk:14:16: guarantees @x >= 0: proved, assuming Chain.grow",
      "p.spk:19:16: guarantees result >= 0: proved, assuming Chain.grow",
      "0 proved, 2 proved assuming, 1 unproved (0 counterexample, 0 unknown, 1 not covered), 0 wrapping",
    ]
  end

  it "groups the counters, and keeps a sum apart" do
    _, lines = prove(<<-SPK)
      actor Tally
        @count : USize = 0
        @sum : USize = 0

        on add(x : USize)
          @count += 1
          @sum += x
        end
      end
      SPK
    lines.should eq [
      "p.spk:7:5: overflow: counterexample, when @sum = 18446744073709551615, x = 1",
      "unbounded counters (1): each overflows only after its type's largest number of steps",
      "  p.spk:6:5: @count += 1",
      "0 proved, 0 proved assuming, 2 unproved (1 counterexample, 1 unbounded counter, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "knows that Array(T).new is empty" do
    _, lines = prove(<<-SPK)
      class Bag
        maintains @items.size == @count
        @items : Array(Int32) = Array(Int32).new
        @count : USize = 0
      end

      class C
        def m
          xs = Array(Int32).new(8)
          xs.push(1)
          xs.pop! rescue unreachable
          xs.pop! rescue unreachable
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @items.size == @count after Bag.new: proved",
      "p.spk:11:20: unreachable: proved",
      "p.spk:12:20: unreachable: counterexample",
      "2 proved, 0 proved assuming, 1 unproved (1 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
  end

  it "does not cover a clause that calls a method" do
    code, lines = prove(<<-SPK)
      class C
        def size(x : Int32) : Int32
          x
        end

        def one : Int32
          guarantees size(1) == 1
          1
        end
      end
      SPK
    lines.should eq [
      "p.spk:7:16: not covered: guarantees size(1) == 1: it uses something the prover cannot model",
      "0 proved, 0 proved assuming, 1 unproved (0 counterexample, 0 unknown, 1 not covered), 0 wrapping",
    ]
    code.should eq 0
  end

  it "lists wrapping operations" do
    code, lines = prove(<<-SPK)
      class Wrap
        def hash(h : UInt32, x : Int32) : UInt32
          y = x.u8
          h &* 31
        end
      end
      SPK
    lines.should eq [
      "p.spk:3:9: wraps: .u8",
      "p.spk:4:5: wraps: &*",
      "0 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 2 wrapping",
    ]
    code.should eq 0
  end

  it "exits 0 when everything is proved" do
    code, lines = prove(<<-SPK)
      class Ok
        def f(x : Int32) : Int32
          expects x > 0, x < 100
          x + 1
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:5: overflow: proved",
      "1 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 0
  end

  it "assumes nothing from a clause it cannot model" do
    code, lines = prove(<<-SPK)
      class Box
        @lines : Array(String) = ["a", "b"]

        def odd(n : Int64, s : String) : Int64
          expects n == 0 || s.contains("x")
          guarantees result != 0
          n
        end

        def quotient(n : Int64, s : String) : Int64
          expects n != 0 && s.contains("x")
          100 / n
        end

        def ref drop(word : String) : String?
          guarantees result.nil? || word.contains("x")
          modifies @lines
          @lines.clear
          nil
        end

        def ref go : String?
          all(@lines)
        end

        def ref all(words : box Array(String)) : String?
          modifies @lines
          i : USize = 0
          while i < words.size
            maintains i <= words.size
            message = drop("x")
            return message if message
            i += 1
          end
          nil
        end
      end
      SPK
    lines.should contain "p.spk:6:16: guarantees result != 0: counterexample, when n = 0"
    lines.should contain "p.spk:12:5: division by zero: counterexample, when n = 0"
    lines.should contain "p.spk:30:17: maintains i <= words.size after a pass of the loop at 29:5: counterexample, when i = 0"
    code.should eq 1
  end

  it "keeps an actor's field across a call on another object, but not a class's" do
    code, lines = prove(<<-SPK)
      class Holder
        maintains @n < 100
        @n : Int64 = 0
        @items : Array(Holder) = [] of Holder

        def ref bump
          expects @n < 99
          @items.reserve(1)
          @n += 1
        end
      end

      actor Keeper
        maintains @n < 100
        @n : Int64 = 0
        @items : Array(Holder) = [] of Holder

        on bump
          expects @n < 99
          @items.reserve(1)
          @n += 1
        end
      end
      SPK
    lines.should eq [
      "p.spk:2:13: maintains @n < 100 after Holder.new: proved",
      "p.spk:2:13: maintains @n < 100 after Holder.bump: counterexample",
      "p.spk:9:5: overflow: counterexample",
      "p.spk:14:13: maintains @n < 100 after Keeper.new: proved",
      "p.spk:14:13: maintains @n < 100 after Keeper.bump: proved",
      "p.spk:21:5: overflow: proved",
      "4 proved, 0 proved assuming, 2 unproved (2 counterexample, 0 unknown, 0 not covered), 0 wrapping",
    ]
    code.should eq 1
  end

  it "keeps a field across a call on an array of plain values" do
    _, lines = prove(<<-SPK)
      class Holder
        maintains @n < 100
        @n : Int64 = 0
        @items : Array(Int64) = [] of Int64

        def ref bump
          expects @n < 99
          @items.reserve(1)
          @n += 1
        end
      end
      SPK
    lines.last.should eq "3 proved, 0 proved assuming, 0 unproved (0 counterexample, 0 unknown, 0 not covered), 0 wrapping"
  end

  it "keeps the value of an integer through a Pony conversion that fits, and wraps one that may not" do
    _, lines = prove(<<-SPK)
      primitive Digits
        def last(x : UInt64) : UInt8
          (x % 10).u8 + 240
        end

        def low(x : UInt64) : UInt8
          x.u8 + 1
        end

        def picked(x : UInt64, big : Bool) : USize
          d = big ? x % 100 : 0
          d.usize + 1
        end
      end
      SPK
    lines.should contain "p.spk:3:5: overflow: proved"
    lines.should contain "p.spk:7:5: overflow: counterexample, when x = 255"
    lines.should contain "p.spk:12:5: overflow: proved"
  end

  it "knows the fields a new object's constructor set from its arguments" do
    _, lines = prove(<<-SPK)
      actor Worker
        @n : USize
        @label : USize

        def self.new(n : USize, label : USize)
          @n = n
          @label = label
        end

        on work(i : USize)
          expects i < @n
          None
        end

        on relabel(label : USize)
          @label = label
        end
      end

      primitive Start
        def go(n : USize)
          expects n > 3
          Worker.new(n, 7) <~ work(3)
        end

        def stray(n : USize)
          Worker.new(n, 7) <~ work(n)
        end
      end
      SPK
    lines.should contain "p.spk:23:5: expects i < @n of Worker.work: proved"
    lines.should contain "p.spk:27:5: expects i < @n of Worker.work: counterexample, when n = 0"
  end

  it "keeps what all? in a clause says of an array's elements through reads and changes" do
    _, lines = prove(<<-SPK)
      class Grid
        def read!(xs : val Array(U32), i : USize) : U32
          expects xs.all? { |c| c < 100 }
          xs[i]! + 1
        end

        def each_of(xs : val Array(U32)) : U32
          expects xs.size < 10, xs.all? { |c| c < 100 }
          last : U32 = 0
          xs.each do |c|
            last = c + 1
          end
          last
        end

        def written!(xs : ref Array(U32), i : USize) : U32
          expects xs.all? { |c| c < 100 }
          xs[i]! = 200
          xs[i]! + 1
        end

        def popped!(xs : ref Array(U32)) : U32
          expects xs.all? { |c| c < 100 }
          xs.pop!
          xs.pop! + 1
        end

        def built(x : U32) : U32
          xs = [] of U32
          xs.push(x % 50)
          xs << 7
          take(xs)
        end

        def stray(x : U32) : U32
          xs = [5] of U32
          xs.push(x)
          take(xs)
        end

        def take(xs : ref Array(U32)) : U32
          expects xs.all? { |c| c < 100 }
          0
        end

        def given!(xs : ref Array(U32), i : USize, x : U32) : U32
          expects xs.all? { |c| c < 100 }
          xs[i]! = x
          xs[i]! + 1
        end
      end
      SPK
    lines.should contain "p.spk:4:5: overflow: proved"
    lines.should contain "p.spk:11:14: overflow: proved"
    lines.should contain "p.spk:19:5: overflow: proved"
    lines.should contain "p.spk:25:5: overflow: proved"
    lines.should contain "p.spk:32:5: expects xs.all? { |c| c < 100 } of Grid.take: proved"
    lines.should contain "p.spk:38:5: expects xs.all? { |c| c < 100 } of Grid.take: counterexample, when x = 100"
    lines.join('\n').should match /^p\.spk:49:5: overflow: counterexample, when .*x = 4294967295/m
  end

  it "keeps what all? says through a loop that writes elements, and a read with a default" do
    _, lines = prove(<<-SPK)
      primitive Fixed
        def halve(a : Array(UInt64), b : val Array(UInt64))
          expects a.all? { |limb| limb < 1000 }, b.all? { |limb| limb < 1000 }
          i = a.size
          while i > 0
            maintains a.all? { |limb| limb < 1000 }
            i -= 1
            x = (a[i]? || 0) + (b[i]? || 0)
            begin
              a[i]! = x / 2
            rescue
            end
          end
        end

        def aliased(a : Array(UInt64), b : Array(UInt64))
          expects b.all? { |limb| limb < 1000 }
          begin
            a[0]! = 5_000
          rescue
          end
          x = (b[0]? || 0) + 1
        end
      end
      SPK
    lines.should contain "p.spk:6:17: maintains a.all? { |limb| limb < 1000 } after a pass of the loop at 5:5: proved"
    lines.should contain "p.spk:8:11: overflow: proved"
    lines.should contain "p.spk:22:9: overflow: counterexample, when a.size = 1, b.size = 1"
  end

  it "proves every check in the prelude's sort" do
    _, lines = prove("primitive S\n  def go(xs : Array(Int64)) : Array(Int64)\n    xs.sort\n  end\nend\n")
    lines.last.should match(/\A\d+ proved, 0 proved assuming, 0 unproved/)
  end

  it "gives a field that nothing assigns its default, from actor to actor" do
    _, lines = prove(<<-SPK)
      actor Producer
        @squarer : Squarer
        @total : USize = 100
        @sent : USize = 0

        def self.new(squarer : Squarer)
          @squarer = squarer
        end

        on start
          while @sent < @total
            @squarer <~ square(@sent + 1)
            @sent += 1
          end
        end
      end

      actor Squarer
        on square(n : USize)
          expects n <= 100
          n * n
        end
      end
      SPK
    lines.should contain "p.spk:12:7: expects n <= 100 of Squarer.square: proved"
    lines.last.should contain " 0 unproved"
  end

  it "keeps a field unknown that a method, a constructor or a setter assigns" do
    _, lines = prove(<<-SPK)
      class A
        @a : USize = 100
        @b : USize = 100
        property c : USize = 100
        @d : USize = 100

        def self.new
          @a = 1
        end

        def ref set
          @b = 1
        end

        def f(n : USize) : Bool
          expects n <= 100
          @a - n == @b - n
        end

        def g(n : USize) : Bool
          expects n <= 100
          @c - n == @d - n
        end
      end
      SPK
    lines.count(&.includes?("counterexample, when")).should eq 3
    lines.last.should start_with "1 proved"
  end

  it "bounds a side of a comparison by the type of the other" do
    _, lines = prove(<<-SPK)
      class C
        def count(s : String) : USize
          words = s.split(" ")
          i : USize = 0
          while i < words.size
            i += 1
          end
          i
        end

        def last(s : String, i : USize) : USize
          words = s.split(" ")
          i <= words.size ? i + 1 : 0
        end

        def end_of(s : String, i : USize) : USize
          i <= s.size ? i + 1 : 0
        end
      end
      SPK
    lines[0].should eq "p.spk:6:7: overflow: proved"
    lines[1].should contain "p.spk:13:23: overflow: counterexample"
    lines[2].should eq "p.spk:17:19: overflow: proved"
  end

  it "bounds a mask and a shift, and types a local as the value it copies" do
    _, lines = prove("actor S\n  on go(seed : UInt64, a : Int64, out : OutStream)\n    state = seed\n    x = (state % 4294967296).to_i64\n    y = (seed & 0xFF).to_i64 + 1\n    z = (seed >> 33).to_i64\n    w = (a >> 60) * 1000000000000000000\n    v = (seed >> 1).to_u32\n    out <~ print(\"\#{x} \#{y} \#{z} \#{w} \#{v}\")\n  end\nend\n")
    lines.count(&.includes?("counterexample")).should eq 2
    lines.should contain "p.spk:8:9: overflow: counterexample, when seed = 8589934592"
    lines.last.should start_with "7 proved"
  end

  it "knows what min and max give" do
    _, lines = prove("primitive S\n  def go(a : USize, b : USize) : USize\n    b - a.min(b)\n  end\n\n  def up(a : USize, b : USize) : USize\n    a.max(b) - a\n  end\n\n  def off(a : USize, b : USize) : USize\n    a - a.max(b)\n  end\nend\n")
    lines.should contain "p.spk:3:5: overflow: proved"
    lines.should contain "p.spk:7:5: overflow: proved"
    lines.count(&.includes?("counterexample, when")).should eq 1
  end

  it "proves guarantees result.all? and assumes it for the caller's array" do
    _, lines = prove(<<-SPK)
      primitive Digits
        def make(n : USize) : Array(U32)
          guarantees result.all? { |d| d < 10 }
          out = [] of U32
          n.times do |i|
            maintains out.all? { |d| d < 10 }
            out << (i % 10).u32
          end
          out
        end

        def wrong(n : USize) : Array(U32)
          guarantees result.all? { |d| d < 10 }
          out = [] of U32
          out << n.u32
          out
        end

        def first!(n : USize) : U32
          xs = make(n)
          xs[0]! + 1
        end
      end
      SPK
    lines.should contain "p.spk:3:16: guarantees result.all? { |d| d < 10 }: proved"
    lines.should contain "p.spk:13:16: guarantees result.all? { |d| d < 10 }: counterexample, when n = 10"
    lines.should contain "p.spk:21:5: overflow: proved"
  end

  it "proves `unreachable` where no path leads, and says when a call's failure is unknown" do
    _, lines = prove(<<-SPK)
      class Stack
        @items : Array(I32) = [] of I32

        def ref pop : I32
          expects @items.size > 0
          @items.pop! rescue unreachable
        end

        def ref wrong(n : I32) : I32
          expects n > 0
          @items.pop! rescue unreachable
        end

        def other(s : String) : I32
          s.i32! rescue unreachable
        end

        def parity(n : U32) : String
          case n % 2
          when 0 then "even"
          when 1 then "odd"
          else unreachable
          end
        end
      end
      SPK
    lines.should contain "p.spk:6:24: unreachable: proved"
    lines.count(&.starts_with?("p.spk:11:24: unreachable: counterexample")).should eq 1
    lines.should contain "p.spk:15:19: not covered: unreachable: the prover does not know when `i32!` fails"
    lines.should contain "p.spk:22:10: unreachable: proved"
  end

  it "follows the state of an object the method made" do
    _, lines = prove(<<-SPK)
      class Stack
        maintains @items.size <= 100
        @items : Array(Int32) = [] of Int32

        def ref push(x : Int32)
          expects size < 100
          @items.push(x)
        end

        def ref pop : Int32
          expects @items.size > 0
          @items.pop! rescue unreachable
        end

        def ref wipe(keep : Bool)
          return if keep
          @items.clear
        end

        def size : USize
          @items.size
        end
      end

      class User
        def m(b : Bool)
          s = Stack.new
          s.push(1)
          s.pop
          s.pop
        end

        def branch(b : Bool)
          s = Stack.new
          s.push(1) if b
          s.pop if b
        end

        def early(b : Bool)
          s = Stack.new
          s.push(1)
          s.wipe(b)
          s.pop if b
          s.pop
        end

        def aliased
          s = Stack.new
          t = s
          t.push(1)
          s.pop
          t.pop
        end
      end
      SPK
    calls = lines.select(&.includes?(" of Stack."))
    verdicts = calls.to_h { |line| {line.split(':')[1].to_i, line} }
    verdicts[29].should contain ": proved"
    verdicts[30].should contain "counterexample"
    verdicts[36].should contain ": proved"
    verdicts[43].should contain ": proved"
    verdicts[44].should contain "counterexample"
    verdicts[51].should contain ": proved"
    verdicts[52].should contain "counterexample"
  end

  it "stops following an object that something else may keep" do
    _, lines = prove(<<-SPK)
      class Stack
        maintains @items.size <= 100
        @items : Array(Int32) = [] of Int32

        def ref push(x : Int32)
          expects size < 100
          @items.push(x)
        end

        def ref pop : Int32
          expects @items.size > 0
          @items.pop! rescue unreachable
        end

        def ref wipe(keep : Bool)
          return if keep
          @items.clear
        end

        def size : USize
          @items.size
        end
      end

      class User
        @kept : Stack = Stack.new

        def ref store
          s = Stack.new
          s.push(1)
          @kept = s
          again
          s.pop
        end

        def ref again
          @kept.wipe(false)
        end

        def list
          s = Stack.new
          s.push(1)
          all = [s]
          s.pop
        end

        def either(b : Bool)
          s = Stack.new
          t = Stack.new
          u = b ? s : t
          u.push(1)
          s.pop
        end

        def given(s : ref Stack)
          s.pop
        end
      end
      SPK
    calls = lines.select(&.includes?(" of Stack."))
    verdicts = calls.to_h { |line| {line.split(':')[1].to_i, line} }
    verdicts[33].should contain "it lost track of `s` on line 31"
    verdicts[44].should contain "it lost track of `s` on line 43"
    verdicts[52].should contain "not covered"
    verdicts[56].should contain "does not know here"
  end

  it "follows an object through a primitive and a loop" do
    _, lines = prove(<<-SPK)
      class Stack
        maintains @items.size <= 100
        @items : Array(Int32) = [] of Int32

        def ref push(x : Int32)
          expects size < 100
          @items.push(x)
        end

        def ref pop : Int32
          expects @items.size > 0
          @items.pop! rescue unreachable
        end

        def ref wipe(keep : Bool)
          return if keep
          @items.clear
        end

        def size : USize
          @items.size
        end
      end

      primitive Help
        def made : ref Stack
          Stack.new
        end

        def add(s : ref Stack)
          s.push(2)
        end
      end

      class User
        def helped
          s = Help.made
          Help.add(s)
          s.pop
        end

        def counted
          s = Stack.new
          i : USize = 0
          while i < 3
            maintains i <= 3, s.size == i
            s.push(1)
            i += 1
          end
          s.pop
        end

        def uncounted(n : USize)
          s = Stack.new
          s.push(1)
          i : USize = 0
          while i < n
            s.wipe(false)
            i += 1
          end
          s.pop
        end
      end
      SPK
    calls = lines.select(&.includes?(" of Stack."))
    verdicts = calls.to_h { |line| {line.split(':')[1].to_i, line} }
    verdicts[39].should contain ": proved"
    verdicts[47].should contain ": proved"
    verdicts[50].should contain ": proved"
    verdicts[61].should contain "counterexample"
  end

  it "does not cover a clause that compares values with contents" do
    _, lines = prove(<<-SPK)
      class A
        def ref f(xs : Array(Int32), ys : Array(Int32)) : USize
          expects xs == ys, ys.size < 5
          guarantees xs == ys
          xs.push(1)
          ys.size + 1
        end
        def g(a : Int32, b : Int32) : Int32
          expects a == b
          guarantees result == b
          a
        end
      end
      SPK
    lines.should eq [
      "p.spk:4:16: not covered: guarantees xs == ys: it uses something the prover cannot model",
      "p.spk:6:5: overflow: proved",
      "p.spk:10:16: guarantees result == b: proved",
      "2 proved, 0 proved assuming, 1 unproved (0 counterexample, 0 unknown, 1 not covered), 0 wrapping",
    ]
  end

  it "keeps what a call on another object cannot reach, by its types" do
    lines = prove(<<-SPK)[1]
      class Pile
        @items : Array(Int64) = [] of Int64
        def ref keep(xs : Array(Int64))
          @items = xs
        end
        def ref push(v : Int64)
          @items.push(v)
        end
      end
      class Friend
        @owner : Owner? = nil
        def ref take(o : Owner)
          @owner = o
        end
        def ref poke
          if o = @owner
            o.add("x")
          end
        end
      end
      interface ref Adder
        abstract def ref add(s : String)
      end
      class Hidden
        @to : Adder? = nil
        def ref take(o : Adder)
          @to = o
        end
        def ref poke
          if o = @to
            o.add("y")
          end
        end
      end
      class Owner
        @pile : Pile = Pile.new
        @nums : Array(Int64) = [] of Int64
        @lines : Array(String) = [] of String
        @friend : Friend = Friend.new
        @hidden : Hidden = Hidden.new
        @n : Int64 = 0
        def ref wire
          @pile.keep(@nums)
          @friend.take(self)
          @hidden.take(self)
        end
        def ref add(s : String)
          @lines << s
          @n = 7
        end
        def nums : Array(Int64)
          [1]
        end
        def ref same_type
          guarantees @nums.size == old(@nums.size)
          @pile.push(1)
        end
        def ref other_type
          guarantees @lines.size == old(@lines.size), @n == old(@n)
          @pile.push(1)
        end
        def ref through_friend
          guarantees @lines.size == old(@lines.size)
          @friend.poke
        end
        def ref field_through_friend
          guarantees @n == old(@n)
          @friend.poke
        end
        def ref through_interface
          guarantees @n == old(@n)
          @hidden.poke
        end
        def ref in_loop
          guarantees @lines.size == old(@lines.size), @n == old(@n)
          3.times { |i| @pile.push(1) }
        end
        def ref in_loop_same
          guarantees @nums.size == old(@nums.size)
          3.times { |i| @pile.push(1) }
        end
      end
      actor Act
        @pile : Pile = Pile.new
        @nums : Array(Int64) = [] of Int64
        def ref wire
          @pile.keep(@nums)
        end
        def ref same
          guarantees @nums.size == old(@nums.size)
          @pile.push(1)
        end
      end
      SPK
    names = %w[same_type other_type through_friend field_through_friend through_interface in_loop in_loop_same same]
    verdicts(lines, names).should eq({
      "same_type"            => ["counterexample"],
      "other_type"           => ["proved", "proved"],
      "through_friend"       => ["counterexample"],
      "field_through_friend" => ["counterexample"],
      "through_interface"    => ["counterexample"],
      "in_loop"              => ["proved", "proved"],
      "in_loop_same"         => ["counterexample"],
      "same"                 => ["counterexample"],
    })
  end

  it "forgets the fields when a type's method is given an object that leads back" do
    lines = prove(<<-SPK)[1]
      class Friend
        @owner : Owner? = nil
        def ref take(o : Owner)
          @owner = o
        end
        def ref poke
          if o = @owner
            o.add("x")
          end
        end
      end
      primitive Util
        def poke(f : Friend)
          f.poke
        end
      end
      class Poker
        def self.new(f : Friend)
          f.poke
        end
        def through(f : Friend)
          f.poke
        end
      end
      class Owner
        @lines : Array(String) = [] of String
        @n : Int64 = 0
        @friend : Friend = Friend.new
        def ref wire
          @friend.take(self)
        end
        def ref add(s : String)
          @lines << s
          @n = @n + 1
        end
        def ref by_primitive
          guarantees @n == old(@n)
          Util.poke(@friend)
        end
        def ref by_constructor
          guarantees @n == old(@n)
          p = Poker.new(@friend)
        end
        def ref by_box
          guarantees @n == old(@n)
          p = Poker.new(Friend.new)
          p.through(@friend)
        end
      end
      SPK
    lines.count(&.includes?("guarantees @n == old(@n): counterexample")).should eq 3
  end

  it "keeps an array while a hash or a number is used" do
    lines = prove(<<-SPK)[1]
      class Book
        @lines : Array(String) = [] of String
        @pages : Hash(USize, val Array(Int64)) = {} of USize => val Array(Int64)

        def ref lines : Array(String)
          @lines
        end

        def ref note(n : USize, page : val Array(Int64), x : Int64)
          guarantees @lines.size == old(@lines.size)
          @pages[n] = page
          @pages.delete(n + 0)
          y, over = x.addc(1)
        end
      end
      SPK
    lines.should contain "p.spk:10:16: guarantees @lines.size == old(@lines.size): proved"
  end

  it "lists the expects of each type that may stand behind an interface" do
    lines = prove(<<-SPK)[1]
      interface tag Sink
        abstract on put(n : USize)
      end

      interface Meter
        abstract def ref add(n : USize)
      end

      actor Small
        @total : USize = 0
        on put(n : USize)
          expects n <= 10
          @total = n
        end
      end

      class Gauge
        @total : USize = 0
        def ref add(n : USize)
          expects n <= 10
          @total = n
        end
      end

      primitive Calls
        def run
          direct(Small.new)
          through(Small.new)
          call(Gauge.new)
        end

        def direct(s : Small)
          s <~ put(50)
        end

        def through(s : Sink)
          s <~ put(50)
        end

        def call(g : Meter)
          g.add(50)
        end
      end
      SPK
    lines.should contain "p.spk:33:5: expects n <= 10 of Small.put: counterexample"
    lines.should contain "p.spk:37:5: not covered: expects n <= 10 of Small.put: it can fail, if this `Sink` is a `Small`"
    lines.should contain "p.spk:41:5: not covered: expects n <= 10 of Gauge.add: it can fail, if this `Meter` is a `Gauge`"
  end

  it "proves an expects through an interface for every type it may be" do
    lines = prove(<<-SPK)[1]
      interface tag Sink
        abstract on put(n : USize)
      end

      interface Meter
        abstract def ref add(n : USize)
      end

      actor Small
        @total : USize = 0
        on put(n : USize)
          expects n <= 10
          @total = n
        end
      end

      class Gauge
        @total : USize = 0
        def ref add(n : USize)
          expects n <= 10
          @total = n
        end
      end

      primitive Calls
        def run
          direct(Small.new)
          through(Small.new)
          call(Gauge.new)
        end

        def direct(s : Small)
          s <~ put(5)
        end

        def through(s : Sink)
          s <~ put(5)
        end

        def call(g : Meter)
          g.add(5)
        end
      end
      SPK
    lines.count(&.ends_with?(": proved")).should eq 3
  end

  it "trusts no promise of a trait's method that a type overrides" do
    lines = prove(<<-SPK)[1]
      trait Shape
        def ref grow(n : USize) : USize
          guarantees result <= 10
          5
        end
      end

      class Round
        include Shape
        def ref grow(n : USize) : USize
          expects n <= 3
          900
        end
      end

      class Flat
        include Shape
      end

      class Box1
        def ref put(n : USize)
          expects n <= 10
        end
      end

      class Box2
        def ref put(n : USize)
          expects n <= 20
        end
      end

      primitive Calls
        def run
          by_trait(Round.new)
        end

        def by_trait(s : Shape) : USize
          guarantees result <= 10
          s.grow(50)
        end

        def by_union(s : Box1 | Box2)
          s.put(50)
        end
      end
      SPK
    lines.should contain "p.spk:38:16: guarantees result <= 10: proved, assuming Round.grow"
    lines.should contain "p.spk:39:5: not covered: expects n <= 3 of Round.grow: it can fail, if this `Shape` is a `Round`"
    lines.should contain "p.spk:43:5: expects n <= 10 of Box1.put: counterexample"
    lines.should contain "p.spk:43:5: expects n <= 20 of Box2.put: counterexample"
  end

  it "follows a call to a method that a type takes over from a trait" do
    lines = prove(<<-SPK)[1]
      trait Bumper
        abstract def ref bump_it

        def ref bump
          bump_it
        end

        def limit : USize
          3
        end

        def ref add(n : USize) : USize
          expects n <= 10
          guarantees result <= limit
          3
        end
      end

      class C
        include Bumper
        @n : USize = 0

        def limit : USize
          1
        end

        def ref bump_it
          @n = 7
        end

        def ref bare
          guarantees @n == old(@n)
          bump
        end

        def ref parens
          guarantees @n == old(@n)
          bump()
        end

        def ref inherited
          add(50)
        end
      end

      primitive Calls
        def run
          c = C.new
          c.add(60)
          given(c)
        end

        def given(c : C)
          c.add(70)
        end
      end
      SPK
    lines.should contain "p.spk:14:16: not covered: guarantees result <= limit: it uses something the prover cannot model"
    lines.count(&.includes?("guarantees @n == old(@n): counterexample")).should eq 2
    lines.count(&.includes?("expects n <= 10 of Bumper.add: counterexample")).should eq 3
  end

  it "reports a check of a bare call once, however often a block runs" do
    lines = prove(<<-SPK)[1]
      class C
        @n : USize = 0

        def ref start
          expects @n == 0
          5.times do
            step
          end
        end

        def ref step
          expects @n < 5
          guarantees @n == old(@n) + 1
          @n += 1
        end
      end
      SPK
    lines.count("p.spk:7:7: expects @n < 5 of C.step: proved").should eq 1
  end

  it "proves a call against the interface's expects, and each type's own once" do
    lines = prove(<<-SPK)[1]
      interface tag Sink
        abstract on put(count : USize)
          expects count <= 10
      end

      actor Same
        include Sink
        @n : USize = 0
        on put(n : USize)
          @n = n
        end
      end

      actor Small
        include Sink
        @n : USize = 0
        on put(n : USize)
          expects n <= 3, @n == 0
          @n = n
        end
      end

      actor Fits
        @n : USize = 0
        on put(n : USize)
          expects n <= 5
          @n = n
        end
      end

      actor More
        @n : USize = 0
        on put(n : USize)
          expects n <= 20
          @n = n
        end
      end

      primitive Use
        def send(sink : Sink, n : USize)
          sink <~ put(5)
          sink <~ put(n)
        end
      end
      SPK
    lines.should contain "p.spk:18:13: expects n <= 3 allows all that Sink.put does: counterexample, when n = 4"
    lines.should contain "p.spk:18:21: not covered: expects @n == 0 allows all that Sink.put does: it reads the object's state, which `Sink.put` says nothing of"
    lines.should contain "p.spk:26:13: not covered: expects n <= 5 allows all that Sink.put does: it can fail, if a `Fits` is used as `Sink`"
    lines.should contain "p.spk:34:13: expects n <= 20 allows all that Sink.put does: proved"
    lines.should contain "p.spk:41:5: expects count <= 10 of Sink.put: proved"
    lines.count(&.starts_with?("p.spk:42:5: expects count <= 10 of Sink.put: counterexample")).should eq 1
    lines.count(&.includes?(":41:5:")).should eq 1
  end

  it "compares an expects taken from one trait with another interface" do
    lines = prove(<<-SPK)[1]
      trait Bounded
        abstract def f(n : USize) : USize
          expects n <= 10
      end

      interface Loose
        abstract def f(n : USize) : USize
          expects n <= 50
      end

      class C
        include Bounded
        def f(k : USize) : USize
          k
        end
      end
      SPK
    lines.should contain "p.spk:3:13: not covered: expects n <= 10 of C.f allows all that Loose.f does: it can fail, if a `C` is used as `Loose`"
  end

  it "assumes a guarantee through a trait or an interface only by name" do
    lines = prove(<<-SPK)[1]
      trait Shape
        abstract def sides : USize
          guarantees result <= 100
      end

      class Square
        include Shape
        def sides : USize
          4
        end
      end

      trait Odd
        abstract def sides : USize
          guarantees result <= 7
      end

      class Bad
        include Odd
        def sides : USize
          9
        end
      end

      interface Sized
        abstract def length : USize
          guarantees result <= 100
      end

      primitive Use
        def kept(s : Shape) : USize
          guarantees result <= 100
          s.sides
        end

        def broken(s : Odd) : USize
          guarantees result <= 7
          s.sides
        end

        def unseen(s : Sized) : USize
          guarantees result <= 100
          s.length
        end
      end
      SPK
    lines.should contain "p.spk:3:16: guarantees result <= 100 in Square.sides: proved"
    lines.should contain "p.spk:15:16: guarantees result <= 7 in Bad.sides: counterexample"
    lines.should contain "p.spk:32:16: guarantees result <= 100: proved"
    lines.should contain "p.spk:37:16: guarantees result <= 7: proved, assuming Bad.sides"
    lines.should contain "p.spk:42:16: guarantees result <= 100: proved, assuming every other Sized.length"
  end
end

describe "sparkle prove, of a clause that may not stand" do
  it "refuses it as a build does" do
    RULE_HOME || pending!("ponyc not found")
    dir = File.tempname("refused")
    Dir.mkdir_p(dir)
    begin
      path = File.join(dir, "main.spk")
      File.write(path, "actor A\n  @n : Int32 = 0\n  on f\n    guarantees @n == 1\n    @n = 1\n  end\nend\n")
      err = IO::Memory.new
      Sparkle::Driver.prove(path, IO::Memory.new, err).should eq 1
      err.to_s.should contain "main.spk:4:16: a message handler cannot have `guarantees`: no caller sees its end"
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
