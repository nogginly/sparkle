require "file_utils"
require "./spec_helper"
require "../src/sparkle/driver"

include Sparkle

EMPTY_MAIN = "\nactor Main\n  def self.new(env : Env)\n  end\nend\n"
FOLLOWS    = "already follows from the types, maintains and the clauses before it"
WHATEVER   = "says nothing: it holds whatever the body does"

# What `prove` prints of `source` after its totals, less the count of
# contracts, and the exit code. Pending when ponyc or z3 is not found.
private def after_totals(source : String, strict : Bool = false) : {Int32, Array(String)}
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.tempname("empty")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "p.spk")
    File.write(path, source + EMPTY_MAIN)
    output = IO::Memory.new
    err = IO::Memory.new
    code = Driver.prove(path, output, err, strict: strict)
    err.to_s.should eq ""
    {code, output.to_s.lines.skip_while { |line| !line.ends_with?(" wrapping") }.skip(1)}
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def empties(source : String) : Array(String)
  after_totals(source)[1].reject(&.starts_with?("contracts: ")).map(&.sub("p.spk:", ""))
end

describe "sparkle prove, of clauses that say nothing" do
  it "fails on expects that cannot all hold, and reports nothing else of the method" do
    code, lines = after_totals(<<-SPK)
      class Tank
        @level : USize = 0

        def ref fill(n : USize)
          expects n > 10, n < 5
          guarantees @level >= 0
          @level = n
        end
      end
      SPK
    lines.should eq ["p.spk:5:13: the expects of Tank.fill cannot all hold: what is proved of it means nothing", "contracts: 1 of 1 method states one"]
    code.should eq 1
  end

  it "fails on expects that cannot hold where maintains does, but not on a helper's" do
    empties(<<-SPK).should eq ["6:13: the expects of Tank.fill cannot all hold: what is proved of it means nothing"]
      class Tank
        maintains @level <= 10
        @level : USize = 0

        def ref fill
          expects @level > 10
          @level = 0
        end

        def ref drain
          expects @level < 5
          @level += 9
          _fix
        end

        def ref _fix
          expects @level <= 20
          @level = 0
        end
      end
      SPK
  end

  it "says when maintains always holds, and when it never does" do
    empties(<<-SPK).should eq ["2:13: maintains @n >= 0 of Tank says nothing: it always holds", "8:13: the maintains of Odd cannot all hold"]
      class Tank
        maintains @n >= 0
        maintains @n < 5
        @n : USize = 0
      end

      class Odd
        maintains @n < 5, @n > 10
        @n : USize = 0

        def ref go
          expects @n == 1
          guarantees @n == 1
          @n = 1
        end
      end
      SPK
  end

  it "lists an expects that already holds, and never fails for it" do
    code, lines = after_totals(<<-SPK, strict: true)
      class Tank
        maintains @level <= 100
        @level : USize = 0

        def ref fill(n : USize)
          expects n < 100, n < 200, @level <= 100
          guarantees @level == n
          @level = n
        end
      end
      SPK
    lines.should eq ["p.spk:6:22: expects n < 200 #{FOLLOWS}", "p.spk:6:31: expects @level <= 100 #{FOLLOWS}", "contracts: 1 of 1 method states one"]
    code.should eq 0
  end

  it "does not count an empty guarantees or maintains as a contract, and fails for one when strict" do
    source = <<-SPK
      class Tank
        @level : USize = 0

        def ref fill(n : USize)
          guarantees true
          @level = n
        end
      end

      actor Pump
        maintains @runs >= 0
        @runs : USize = 0

        on run
          @runs = 1
        end
      end
      SPK
    lines = ["p.spk:5:16: guarantees true of Tank.fill #{WHATEVER}", "p.spk:11:13: maintains @runs >= 0 of Pump says nothing: it always holds", "contracts: 0 of 2 methods state one"]
    after_totals(source).should eq({0, lines})
    after_totals(source, strict: true).should eq({1, lines + ["p.spk:4:11: Tank.fill states no contract", "p.spk:14:6: Pump.run states no contract"]})
  end

  it "judges a clause of an interface there, and for the types that take it over" do
    code, lines = after_totals(<<-SPK, strict: true)
      interface Meter
        abstract def read(n : USize) : USize
          expects n >= 0
          guarantees result >= 0
      end

      class Zero
        include Meter

        def read(n : USize) : USize
          n
        end
      end
      SPK
    lines.should eq ["p.spk:3:13: expects n >= 0 #{FOLLOWS}", "p.spk:4:16: guarantees result >= 0 of Meter.read #{WHATEVER}", "contracts: 1 of 1 method states one"]
    code.should eq 1
  end

  it "knows a body may change a field, a result, an array and an object it is given" do
    empties(<<-SPK).should be_empty
      class Box
        getter n : USize = 0

        def ref set(n : USize)
          guarantees @n == n
          @n = n
        end
      end

      class Tank
        @level : USize = 0
        @items : Array(USize) = [] of USize

        def ref field
          expects @level == 0
          guarantees @level == 0, @level == old(@level)
          @level = 0
        end

        def ref own_array
          expects @items.size == 1
          guarantees @items.size == 1
          @level = 0
        end

        def array(xs : Array(USize)) : USize
          expects xs.size == 1, xs.all? { |x| x < 5 }
          guarantees xs.size == 1, xs.all? { |x| x < 5 }, result == 0
          0
        end

        def made : Array(USize)
          guarantees result.size == 1
          [1]
        end

        def object(b : Box)
          expects b.n == 3
          guarantees b.n == 3
        end

        def through(t : Tank)
          expects @level == 0
          guarantees @level == 0
        end
      end

      class Pair
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def self.new(n : USize)
          guarantees @a == n
          @a = n
          @b = n
        end

        def ref _fix
          guarantees @a == @b
          @b = @a
        end
      end
      SPK
  end

  it "knows what a body cannot change" do
    empties(<<-SPK).should eq ["8:16: guarantees n < 5 of Pair.set #{WHATEVER}", "8:23: guarantees @a == @b of Pair.set #{WHATEVER}", "14:16: guarantees @a == old(@a) of Pair.sum #{WHATEVER}"]
      class Pair
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref set(n : USize)
          expects n < 5
          guarantees n < 5, @a == @b
          @a = n
          @b = n
        end

        def sum(n : USize) : USize
          guarantees @a == old(@a)
          n
        end
      end
      SPK
  end

  it "counts the check of a sum in a clause as something it says" do
    empties(<<-SPK).should eq ["7:24: expects @cap - @used >= 0 #{FOLLOWS}", "13:16: guarantees n + 1 > 0 of Tank.room #{WHATEVER}"]
      class Tank
        maintains @used <= @cap
        @used : USize = 0
        @cap : USize = 9

        def ref fill(n : USize, xs : Array(USize))
          expects n + 1 > 0, @cap - @used >= 0, 10 / n >= 0, xs.all? { |x| x + 1 > 0 }
          @used = 1
        end

        def ref room(n : USize)
          expects n < 100
          guarantees n + 1 > 0
          @used = 1
        end
      end
      SPK
  end
end
