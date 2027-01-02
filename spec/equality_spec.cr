require "file_utils"
require "./spec_helper"

include Sparkle

private EQUALITY_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

private POINT = <<-SPK
  class Point
    getter x : Int32
    def self.new(x : Int32)
      @x = x
    end
    def ==(other : box Point) : Bool
      @x == other.x
    end
  end
  class Plain
  end

  SPK

private def in_main(body : String, extra : String) : String
  extra + "actor Main\n  def self.new(env : Env)\n" + body.lines(chomp: false).map { |line| "    #{line}" }.join + "\n  end\nend\n"
end

private def with_program(body : String, extra : String, & : String -> T) : T forall T
  dir = File.tempname("equality")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), in_main(body, extra))
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

# Runs a program that prints each of `checks`, a comparison => its value,
# after `setup`, and compares what it prints.
private def compares(setup : String, checks : Hash(String, Bool), extra : String = "") : Nil
  body = setup + checks.keys.map { |check| "env.out <~ print(\"\#{#{check}}\")\n" }.join
  with_program(body, extra) do |dir|
    err = IO::Memory.new
    code, binary = Driver.build(dir, File.join(dir, "bin"), err)
    code.should eq(0), err.to_s
    stdout = IO::Memory.new
    Process.run(binary || raise("no binary"), output: stdout, error: err).success?.should be_true, err.to_s
    checks.keys.zip(stdout.to_s.lines).to_h.should eq checks.transform_values(&.to_s)
  end
end

# The first error for `body` that is a message, without its position.
private def error_for(body : String, extra : String = "") : String
  with_program(body, extra) do |dir|
    err = IO::Memory.new
    Driver.check(dir, err).should eq 1
    err.to_s
  end
end

describe "comparing by value" do
  if EQUALITY_PONYC.nil?
    pending "compares collections (ponyc not found)"
  else
    it "compares arrays by size, order and elements" do
      compares("xs = [1, 2] of Int64\nys = [1, 2] of Int64\nnone = [] of Int64\nn = 2_i64\n", {
        "xs == ys"               => true,
        "xs != ys"               => false,
        "xs == [1, 2]"           => true,
        "[1, 2] == xs"           => true,
        "xs == [2, 1]"           => false,
        "xs == [1]"              => false,
        "xs == [1, 2, 3]"        => false,
        "xs == [1, n]"           => true,
        "xs == []"               => false,
        "none == []"             => true,
        "xs is ys"               => false,
        "xs.map { |x| x } == xs" => true,
      })
    end

    it "compares hashes in any order, and tuples member by member" do
      compares("h = {\"a\" => 1, \"b\" => 2}\ng = {\"b\" => 2, \"a\" => 1}\nt = {1, \"a\"}\nu = {1, \"a\"}\n", {
        "h == g"                        => true,
        "h != g"                        => false,
        "h == {\"a\" => 1}"             => false,
        "h == {\"a\" => 1, \"b\" => 3}" => false,
        "h == {\"a\" => 1, \"c\" => 2}" => false,
        "h == {}"                       => false,
        "t == u"                        => true,
        "t != {1, \"b\"}"               => true,
        "t == {2, \"a\"}"               => false,
      })
    end

    it "compares what collections hold by the same rules" do
      compares(<<-SPK + "\n", {
        nested = [[1], [2, 3]] of Array(Int32)
        gaps = [1, nil] of Int32?
        table = {"a" => [1]}
        pairs = [{1, [2]}] of {Int32, Array(Int32)}
        SPK
        "nested == [[1], [2, 3]]"    => true,
        "nested == [[1], [2]]"       => false,
        "gaps == [1, nil]"           => true,
        "gaps == [nil, 1]"           => false,
        "table == {\"a\" => [1]}"    => true,
        "table == {\"a\" => [1, 2]}" => false,
        "pairs == [{1, [2]}]"        => true,
      })
    end

    it "compares optional collections and optionals on both sides" do
      compares("some : Array(Int32)? = [1]\nnone : Array(Int32)? = nil\nxs = [1] of Int32\na : Int32? = 1\nb : Int32? = nil\n", {
        "some == [1]"  => true,
        "none == [1]"  => false,
        "none != [1]"  => true,
        "some == xs"   => true,
        "xs == some"   => true,
        "xs == none"   => false,
        "none == none" => true,
        "some == none" => false,
        "a == b"       => false,
        "b == b"       => true,
        "a == a"       => true,
        "a != b"       => true,
      })
    end

    it "compares a class through its own ==, which gives it != too" do
      compares("ps = [Point.new(1)]\n", {
        "ps == [Point.new(1)]"         => true,
        "ps == [Point.new(2)]"         => false,
        "Point.new(1) != Point.new(1)" => false,
        "Point.new(1) != Point.new(2)" => true,
      }, POINT)
    end

    it "compares fields in a method that only reads the object, and a generic's elements" do
      compares("a = Bag(String).new\na.add(\"x\")\nb = Bag(String).new\n", {
        "a.same?(a)" => true,
        "a.same?(b)" => false,
      }, <<-SPK)
        class Bag(T : val Equatable(T))
          @items : Array(T) = [] of T
          def ref add(item : T)
            @items.push(item)
          end
          def same?(other : box Bag(T)) : Bool
            @items == other.items
          end
          def items : box Array(T)
            @items
          end
        end

        SPK
    end

    it "compares a generic's optional element in a clause" do
      compares("a = Bag(String).new\na.add(\"x\")\n", {"a.size == 1" => true}, <<-SPK)
        class Bag(T : val Equatable(T))
          @items : Array(T) = [] of T
          def ref add(item : T)
            guarantees @items.last? == item, @items[old(@items.size)]? == item
            @items.push(item)
          end
          def size : USize
            @items.size
          end
        end

        SPK
    end

    it "compares optionals after another part of a condition, and a local that part narrows" do
      compares("one = Slot.new(1)\ntwo = Slot.new(2)\n", {
        "one.same?(one, 1)"    => true,
        "one.same?(two, 1)"    => false,
        "one.holds?(1, two)"   => true,
        "one.holds?(1, one)"   => false,
        "one.holds?(nil, two)" => false,
      }, <<-SPK)
        class Slot
          getter value : Int32?
          getter size : Int32
          def self.new(value : Int32)
            @value = value
            @size = value
          end
          def get : Int32?
            @value
          end
          def same?(other : box Slot, least : Int32) : Bool
            guarantees result == (@size >= least && @value == other.value)
            mine = get
            return true if @size >= least && mine == other.value
            false
          end
          def holds?(wanted : Int32?, other : box Slot) : Bool
            return true if wanted && other.size > 1 && @value == wanted
            false
          end
        end

        SPK
    end

    it "sees through an alias" do
      compares("xs : Names = [\"a\"]\np : Pair = {1, 2}\nh : Hash(String, Pair) = {\"a\" => {1, 2}}\n", {
        "xs == [\"a\"]"          => true,
        "p == {1, 2}"            => true,
        "h == {\"a\" => {1, 3}}" => false,
      }, "alias Names = Array(String)\nalias Pair = {Int32, Int32}\n")
    end

    it "evaluates each side once, the left first, whether or not the left is nil" do
      extra = <<-SPK
        class Log
          getter seen : Array(String) = [] of String
          def ref list(name : String) : Array(Int32)
            @seen.push(name)
            [1, 2]
          end
          def ref maybe(name : String) : Int32?
            @seen.push(name)
            nil
          end
          def ref number(name : String) : Int32
            @seen.push(name)
            1
          end
        end

        SPK
      compares("log = Log.new\n", {
        "log.list(\"a\") == log.list(\"b\")"                                   => true,
        "log.maybe(\"c\") == log.maybe(\"d\")"                                 => true,
        "log.maybe(\"e\") == log.number(\"f\")"                                => false,
        "log.number(\"g\") == log.maybe(\"h\")"                                => false,
        "log.seen == [\"a\", \"b\", \"c\", \"d\", \"e\", \"f\", \"g\", \"h\"]" => true,
      }, extra)
    end

    it "says that two kinds are never equal" do
      setup = "xs = [1] of Int64\nn = 3\n"
      error_for(setup + "b = xs == 3").should contain "`Array(Int64)` and this literal are never equal"
      error_for(setup + "b = xs == n").should contain "`Array(Int64)` and `Int32` are never equal"
      error_for(setup + "b = xs == {1, 2}").should contain "`Array(Int64)` and this literal are never equal"
    end

    it "says what a class without == needs" do
      error_for("b = [Plain.new] == [Plain.new]", POINT).should contain "`Plain` has no `==`: define `def ==(other : box Plain) : Bool` in it"
      error_for("xs = [1] of Int32\ncase xs\nwhen [1] then nil\nend").should contain "`when` cannot compare an `Array` or a `Hash`"
    end
  end
end
