require "file_utils"
require "./spec_helper"

include Sparkle

# Asserts that `sparkle prove` gives each line of `source` that ends in
# `# proved`, `# counterexample` or `# not covered` that one verdict for
# the clause or check there. `run` is `Main`'s body.
private def judges(source : String, run : String = "None") : Nil
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.tempname("elements")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "p.spk")
    File.write(path, "#{source}\nactor Main\n  def self.new(env : Env)\n    #{run}\n  end\nend\n")
    output = IO::Memory.new
    err = IO::Memory.new
    Driver.prove(path, output, err)
    err.to_s.should eq ""
    found = verdicts(output.to_s)
    expected = source.lines.each_with_index.to_a.compact_map do |line, i|
      line[/# (proved|counterexample|not covered)\z/, 1]?.try { |verdict| {i + 1, [verdict]} }
    end
    expected.should_not be_empty
    expected.map { |line, _| {line, found[line]? || [] of String} }.should eq expected
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def verdicts(report : String) : Hash(Int32, Array(String))
  found = Hash(Int32, Array(String)).new { |hash, key| hash[key] = [] of String }
  report.each_line do |line|
    place = line[/\Ap\.spk:(\d+):/, 1]? || next
    next if line.includes?(" says nothing") || line.includes?(" already follows")
    verdict = line.includes?(": not covered: ") ? "not covered" : line[/: (proved|counterexample|unknown)(?:,.*)?\z/, 1]?
    found[place.to_i] |= [verdict] if verdict
  end
  found
end

describe "what the prover knows of an array's elements" do
  it "follows a ring's slots" do
    judges <<-SPK
      class Ring
        maintains @slots.size == 8, @head < 8, @tail < 8

        @slots : Array(Int64) = [0, 0, 0, 0, 0, 0, 0, 0]
        @head : USize = 0
        @tail : USize = 0

        def ref push(item : Int64)
          guarantees @slots[old(@tail)]? == item # proved
          @slots[@tail]! = item rescue unreachable
          @tail = (@tail &+ 1) % 8
        end

        def ref push_wrong(item : Int64)
          guarantees @slots[old(@tail)]? == item # counterexample
          @slots[@head]! = item rescue unreachable
          @tail = (@tail &+ 1) % 8
        end

        def ref pop : Int64
          guarantees result == old(@slots[@head]?) # proved
          item = @slots[@head]! rescue unreachable
          @head = (@head &+ 1) % 8
          item
        end

        def ref pop_wrong : Int64
          guarantees result == old(@slots[@head]?) # counterexample
          item = @slots[0]! rescue unreachable
          @head = (@head &+ 1) % 8
          item
        end
      end
      SPK
  end

  it "follows each change to an array" do
    judges <<-SPK
      class C
        @c : Array(Int32) = [1, 2, 3]

        def ref added(v : Int32)
          guarantees @c.last? == v # proved
          guarantees @c[old(@c.size)]? == v # proved
          guarantees @c.size == 1 || @c[0]? == old(@c[0]?) # proved
          @c << v
        end

        def ref fronted(v : Int32)
          guarantees @c.first? == v # proved
          guarantees @c[1]? == old(@c[0]?) # proved
          guarantees @c[1]? == old(@c[1]?) # counterexample
          @c.unshift(v)
        end

        def ref popped : Int32?
          guarantees result == old(@c.last?) # proved
          guarantees @c.size < 2 || @c[1]? == old(@c[1]?) # proved
          @c.pop?
        end

        def ref shifted : Int32?
          guarantees result == old(@c[0]?) # proved
          guarantees @c[0]? == old(@c[1]?) # proved
          guarantees @c[0]? == old(@c[0]?) # counterexample
          @c.shift?
        end

        def ref deleted
          guarantees old(@c.size) < 2 || @c[0]? == old(@c[0]?) # proved
          guarantees old(@c.size) < 2 || @c[1]? == old(@c[2]?) # proved
          guarantees @c[1]? == old(@c[1]?) # counterexample
          @c.delete_at!(1) rescue nil
        end

        def ref swapped(i : USize, j : USize)
          expects i < @c.size && j < @c.size
          guarantees @c[i]? == old(@c[j]?) # proved
          guarantees @c[j]? == old(@c[i]?) # proved
          x = @c[i]! rescue unreachable
          @c[i]! = (@c[j]! rescue unreachable) rescue unreachable
          @c[j]! = x rescue unreachable
        end

        def ref either(i : USize, v : Int32)
          guarantees @c[i]? == nil || @c[i]? == v || @c[i]? == old(@c[i]?) # proved
          guarantees v < 0 || i >= @c.size || @c[i]? == v # proved
          guarantees i >= @c.size || @c[i]? == v # counterexample
          if v >= 0
            @c[i]! = v rescue nil
          end
        end

        def ref cleared
          guarantees @c[0]? == nil # proved
          @c.clear
        end

        def ref bumped(i : USize)
          expects i < @c.size
          expects (@c[i]? || 0) < 100
          guarantees @c[i]? == (old(@c[i]?) || 0) + 1 # proved
          @c[i]! += 1 rescue unreachable # proved
        end
      end
      SPK
  end

  it "forgets what a loop or a call may change, but not what their clauses say" do
    judges <<-SPK
      class C
        @c : Array(Int32) = [1, 2, 3]

        def ref set(i : USize, v : Int32)
          guarantees i >= @c.size || @c[i]? == v # proved
          guarantees @c.size == old(@c.size) # proved
          @c[i]! = v rescue nil
        end

        def ref called
          guarantees @c.size == 0 || @c[0]? == 5 # proved
          guarantees @c[1]? == old(@c[1]?) # counterexample
          set(0, 5)
        end

        def ref filled(v : Int32)
          guarantees @c.size == 0 || @c[0]? == v # proved
          k : USize = 0
          while k < @c.size
            maintains k == 0 || @c[0]? == v # proved
            @c[k]! = v rescue unreachable
            k += 1
          end
        end

        def ref overwritten(v : Int32)
          guarantees @c[0]? == old(@c[0]?) # counterexample
          k : USize = 0
          while k < @c.size
            @c[k]! = v rescue unreachable
            k += 1
          end
        end

        def ref aliased(xs : ref Array(Int32), ys : ref Array(Int32))
          guarantees ys[0]? == old(ys[0]?) # counterexample
          xs[0]! = 7 rescue nil
        end
      end
      SPK
  end

  it "tells by `is` whether two values are one, where a type's values are themselves" do
    judges <<-SPK, "Ring(ref Point).new.add(Point.new); Bag(Float64).new.add(1.0)"
      class Point
        def self.new
        end

        def ==(other : box Point) : Bool
          false
        end
      end

      class Ring(T : ref)
        @s : Array(T) = [] of T

        def ref add(item : T)
          guarantees @s.last? is item # proved
          @s << item
        end

        def ref lost(item : T)
          guarantees @s.last? is item # counterexample
          @s.unshift(item)
        end
      end

      class Bag(T : val)
        @s : Array(T) = [] of T

        def ref add(item : T)
          guarantees @s.last? is item # not covered
          @s << item
        end
      end

      class Points
        @s : Array(Point) = [] of Point

        def ref add(item : ref Point)
          guarantees @s.last? is item # proved
          guarantees @s.last? == item # not covered
          @s << item
        end
      end

      primitive Nan
        def same(x : Float64) : Bool
          guarantees result # counterexample
          x is x
        end
      end
      SPK
  end

  it "compares strings by their letters, and by `is` as objects" do
    judges <<-SPK
      class Words
        @s : Array(String) = [] of String

        def ref add(word : String)
          guarantees @s.last? == word # proved
          guarantees @s.last? is word # proved
          @s << word
        end

        def equal(a : String, b : String)
          expects a == b
          guarantees a is b # counterexample
        end

        def name(long : Bool) : String
          guarantees result == (long ? "Sunday" : "Sun") # proved
          guarantees result != "Mon" # proved
          guarantees result == "Sun" # counterexample
          long ? "Sunday" : "Sun"
        end
      end
      SPK
  end

  it "reads optional elements, tuples and members of an enum" do
    judges <<-SPK
      enum Light
        Red
        Green
      end

      class Kinds
        @o : Array(Int32?) = [] of Int32?
        @t : Array({Int32, Bool}) = [] of {Int32, Bool}
        @l : Array(Light) = [] of Light

        def ref optional(v : Int32?)
          guarantees @o.last? == v # proved
          guarantees @o.last? != nil # counterexample
          @o << v
        end

        def ref tuple(n : Int32)
          guarantees @t.last? != nil # proved
          @t << {n, true}
        end

        def ref light
          guarantees @l.last? == Light::Green # proved
          guarantees @l.last? == Light::Red # counterexample
          @l << Light::Green
        end
      end
      SPK
  end

  it "knows an array filled with one value, and what holds of each optional element" do
    judges <<-SPK, "Slots.new(3).put(0, 5)"
      class Slots
        maintains @s.size > 0 # proved
        maintains @s.all? { |x| x.nil? || x <= 9 } # proved
        @s : Array(Int32?)

        def self.new(size : USize)
          expects size > 0
          @s = Array(Int32?).init(nil, size)
        end

        def ref put(i : USize, v : Int32)
          expects v <= 9
          guarantees i >= @s.size || @s[i]? == v # proved
          @s[i]! = v rescue nil
        end

        def ref double(i : USize) : Int32
          guarantees result <= 18 # proved
          guarantees result <= 17 # counterexample
          if x = @s[i]?
            x > 0 ? x * 2 : 0 # proved
          else
            0
          end
        end
      end

      primitive Filled
        def with(v : Int64, n : USize) : Array(Int64)
          guarantees result.size == n # proved
          guarantees n == 0 || result[n &- 1]? == v # proved
          guarantees result[0]? == v # counterexample
          Array(Int64).init(v, n)
        end

        def small(n : USize) : Array(Int64)
          guarantees result.all? { |x| x == 1 } # proved
          Array(Int64).init(1, n)
        end
      end
      SPK
  end

  it "does not hold a clause about every element against an empty array" do
    judges <<-SPK
      class Few
        maintains @c.all? { |x| x < 0 && x > 0 }
        @c : Array(Int32) = [] of Int32

        def first : Int32
          guarantees @c[0]? == nil || result == 1 # proved
          guarantees result == 1 # counterexample
          @c[0]? == nil ? 2 : 1
        end
      end
      SPK
  end
end

describe "a call on the object itself" do
  it "reads the old elements in what the method guarantees" do
    judges <<-SPK
      class C
        @s : Array(Int32) = [1, 2, 3]

        def ref take : Int32?
          guarantees result == old(@s[0]?) # proved
          @s[0]?
        end

        def ref go : Int32?
          expects @s.size == 3
          guarantees result == 9 # proved
          @s[0]! = 9 rescue unreachable
          take
        end
      end

      class Holder
        def f(c : ref C)
          c.go
        end
      end
      SPK
  end
end

describe "assignment to an element, with an operator" do
  it "lists the overflow of an element's and a setter's" do
    judges <<-SPK
      class Count
        property n : Int32 = 0

        def self.new
        end
      end

      class C
        @c : Array(Int32) = [0]

        def ref add(count : ref Count)
          @c[0]! += 1 rescue nil # counterexample
          count.n += 1 # counterexample
        end
      end
      SPK
  end
end

describe "the answer of an inlined method" do
  it "is not taken to be true" do
    judges <<-SPK
      class Row
        @xs : Array(Float64) = [] of Float64

        def ref some(x : Float64)
          guarantees @xs.size == 0 # counterexample
          @xs.clear if @xs.any? { |y| y > x }
        end

        def ref every(x : Float64)
          guarantees @xs.size == 0 # counterexample
          @xs.clear if @xs.all? { |y| y > x }
        end

        def ref held(x : Float64)
          guarantees @xs.size == 0 # counterexample
          @xs.clear if @xs.includes?(x)
        end
      end
      SPK
  end
end
