require "file_utils"
require "./spec_helper"

include Sparkle

# The verdict of each `guarantees`, `maintains` and check that `sparkle
# prove` reports for `source`, as `LINE verdict`, without its other words.
private def judged(source : String) : Array(String)
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.tempname("prover_values")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "p.spk")
    File.write(path, source + "\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
    output = IO::Memory.new
    err = IO::Memory.new
    Driver.prove(path, output, err)
    err.to_s.should eq ""
    output.to_s.lines.compact_map do |line|
      place = line[/\Ap\.spk:(\d+):/, 1]? || next
      next if line.includes?(" says nothing") || line.includes?(" already follows")
      next "#{place} not covered" if line.includes?(": not covered: ")
      line[/: (proved|counterexample|unknown)(?:[,;].*)?\z/, 1]?.try { |verdict| "#{place} #{verdict}" }
    end
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "what the prover knows of values" do
  it "tells when an optional is nil" do
    judged(<<-SPK).should eq ["3 proved", "7 proved", "8 proved", "12 counterexample", "13 counterexample", "17 proved", "21 proved", "25 counterexample"]
      primitive P
        def none : Int64?
          guarantees result == nil
          nil
        end
        def positive(n : Int64) : Int64?
          guarantees result.nil? || result > 0
          guarantees result.nil? == (n <= 0)
          n > 0 ? n : nil
        end
        def wrong(n : Int64) : Int64?
          guarantees result.nil? || result > 1
          guarantees result != nil
          n > 0 ? n : nil
        end
        def same(n : Int64) : Int64?
          guarantees result && result == n
          n
        end
        def given(n : Int64?) : Int64
          guarantees n.nil? || result == n
          n || 0
        end
        def given_wrong(n : Int64?) : Int64
          guarantees result == n
          n || 0
        end
      end
      SPK
  end

  it "forgets whether an optional is nil when a loop may change it" do
    judged(<<-SPK).should eq ["3 counterexample", "7 proved", "13 counterexample"]
      primitive P
        def flag(xs : Array(Int64)) : Bool
          guarantees result
          last : Bool? = true
          i : USize = 0
          while i < xs.size
            i += 1
            last = nil
          end
          last == true || last == false
        end
        def element(xs : Array(Int64?)) : Bool
          guarantees result == (xs.size > 0)
          if xs[0]?
            true
          else
            false
          end
        end
      end
      SPK
  end

  it "takes a method's word on an optional it returns" do
    judged(<<-SPK).should eq ["3 proved", "7 proved"]
      primitive P
        def positive(n : Int64) : Int64?
          guarantees result.nil? || result > 0
          n > 0 ? n : nil
        end
        def user(n : Int64) : Int64
          guarantees result >= 0
          v = positive(n)
          if v
            v
          else
            0
          end
        end
      end
      SPK
  end

  it "says so when it does not know whether a value is nil" do
    judged(<<-SPK).should eq ["3 not covered"]
      primitive P
        def first(t : String) : String?
          guarantees result == nil
          t.split(" ")[0]?.try { |w| w.upper }
        end
      end
      SPK
  end

  it "tells an enum's members apart" do
    judged(<<-SPK).should eq ["9 proved", "10 proved", "11 proved", "15 counterexample", "19 proved", "23 counterexample", "27 proved"]
      enum Door
        Open
        Shut
        Gone
      end

      primitive P
        def state(n : Int64) : Door
          guarantees result == Door::Open || result == Door::Shut
          guarantees result != Door::Gone
          guarantees (n > 0) == result.open?
          n > 0 ? Door::Open : Door::Shut
        end
        def wrong(n : Int64) : Door
          guarantees result == Door::Open
          n > 0 ? Door::Open : Door::Gone
        end
        def every(d : Door) : Bool
          guarantees result
          d == Door::Open || d == Door::Shut || d == Door::Gone
        end
        def most(d : Door) : Bool
          guarantees result
          d == Door::Open || d == Door::Shut
        end
        def pick(d : Door) : Int64
          guarantees result == (d.gone? ? 3 : 1)
          case d
          when Door::Gone then 3
          else                 1
          end
        end
      end
      SPK
  end

  it "keeps a type's rule about an enum field through a loop" do
    judged(<<-SPK).should eq ["7 proved", "7 proved", "11 proved", "15 proved", "15 proved", "15 proved", "15 proved", "17 proved"]
      enum Light
        Red
        Green
      end

      class Lamp
        maintains @light == Light::Green || !@done
        @light : Light = Light::Red
        @done : Bool = false
        def ref run(n : Int64)
          guarantees n <= 0 || @light.green?
          i : Int64 = 0
          while i < n
            # The first pass turns it green, and none turns it back.
            maintains i <= 0 || @light == Light::Green, @light == Light::Green || !@done
            @light = Light::Green
            i += 1
          end
        end
      end
      SPK
  end

  it "bounds a byte of a string, and the index it was read at" do
    judged(<<-SPK).should eq ["6 proved", "6 proved", "7 proved"]
      primitive P
        def last(t : String) : UInt64
          sum : UInt64 = 0
          i : USize = 0
          while byte = t[i]?
            sum = byte.to_u64 + 1
            i += 1
          end
          sum
        end
      end
      SPK
  end

  it "bounds a getter's value by the type of the check on it" do
    judged(<<-SPK).should eq ["7 proved", "7 proved", "7 proved", "10 counterexample"]
      class Item
        getter n : UInt32 = 0
      end

      class Shop
        def square(item : Item) : UInt64
          item.n.to_u64 * item.n.to_u64
        end
        def following(item : Item) : UInt32
          item.n + 1
        end
      end
      SPK
  end

  it "keeps an array's size through a loop that reads its elements, not one that hands it over" do
    judged(<<-SPK).should eq ["12 proved", "12 proved", "16 proved", "21 counterexample"]
      class Item
        getter name : String = "a"
        def ref grow(items : ref Array(Item))
          items << Item.new
        end
      end

      class Shop
        @items : Array(Item) = [] of Item

        def has(name : String) : Bool
          guarantees @items.size == old(@items.size)
          i : USize = 0
          while item = @items[i]?
            return true if item.name == name
            i += 1
          end
          false
        end
        def ref wrong
          guarantees @items.size == old(@items.size)
          while item = @items[0]?
            item.grow(@items)
            break
          end
        end
      end
      SPK
  end

  it "knows a tuple's parts, but not after a loop that assigns it" do
    judged(<<-SPK).should eq ["10 proved", "10 proved", "10 proved", "11 counterexample", "21 proved", "26 proved", "27 counterexample", "32 proved", "33 counterexample", "34 proved", "37 counterexample", "42 proved", "47 not covered"]
      enum Door
        Open
        Shut
      end

      class C
        @door : Door = Door::Open

        def ref swap(n : Int64) : {Int64, Bool, Door}
          guarantees result[0] == n, result[1] == (n > 0), result[2] == old(@door)
          guarantees result[2] == Door::Shut
          was = @door
          @door = Door::Shut
          if n > 0
            {n, true, was}
          else
            {n, false, was}
          end
        end
        def ref user(n : Int64) : Int64
          guarantees result == n
          t = swap(n)
          t[0]
        end
        def same(p : {Int64, Int64}) : {Int64, Int64}
          guarantees result == p
          guarantees result == {p[1], p[0]}
          p
        end
        def sum(p : {Int64, Int64}) : Int64
          expects p[0] < 100, p[1] < 100, p[0] > 0, p[1] > 0
          guarantees result < 200
          guarantees result < 150
          p[0] + p[1]
        end
        def looped(n : Int64) : Bool
          guarantees result
          t : {Int64, Door} = {n, Door::Open}
          i : Int64 = 0
          while i < 3
            t = {i, Door::Shut}
            i += 1
          end
          t[1] == Door::Open
        end
        def list : {Array(Int64), Int64}
          guarantees result[0].size == 0
          {[] of Int64, 1}
        end
      end
      SPK
  end

  it "knows whether addc and the like fit, and what they give when they do" do
    judged(<<-SPK).should eq ["3 proved", "3 proved", "9 counterexample", "13 proved", "18 proved", "19 proved", "24 counterexample"]
      class Till
        def add(n : Int32, k : Int32) : Int32
          guarantees k != 1 || n == Int32.max_value || result == n + k
          sum, over = n.addc(k)
          return 0 if over
          sum
        end
        def wrong(n : UInt8) : UInt8
          guarantees n == 0 || result == 0
          n.subc(1)[0]
        end
        def less(n : UInt8) : UInt8
          guarantees n == 0 ? result == 0 : result == n - 1
          d = n.subc(1)
          d[1] ? 0 : d[0]
        end
        def half(n : Int8, k : Int8) : Int8
          guarantees k != 0 || result == 0
          guarantees k != 2 || result == n / 2
          q, bad = n.divc(k)
          bad ? 0 : q
        end
        def fits(a : UInt64, b : UInt64) : Bool
          guarantees result
          !a.mulc(b)[1]
        end
      end
      SPK
  end

  it "reads what a compound assignment changes before the value" do
    judged(<<-SPK).should eq ["5 proved", "12 proved", "13 proved", "18 counterexample", "19 proved"]
      class C
        @n : Int32 = 1

        def ref ten : Int32
          guarantees @n == 10 && result == 1
          @n = 10
          1
        end

        def ref after
          expects @n == 1
          guarantees @n == 2
          @n += ten
        end

        def ref before
          expects @n == 1
          guarantees @n == 11
          @n += ten
        end
      end
      SPK
  end
end
