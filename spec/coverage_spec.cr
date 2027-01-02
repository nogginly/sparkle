require "./spec_helper"
require "../src/sparkle/driver"

include Sparkle

private def coverage(source : String) : Array(Coverage::Entry)
  Coverage.entries("dir/p.spk", Parser.parse(source))
end

# The labels of the methods in `source` that count, `+` before those that
# state a contract and `-` before those that do not.
private def labels(source : String) : Array(String)
  coverage(source).map { |entry| "#{entry.stated? ? '+' : '-'}#{entry.label}" }
end

STACK = <<-SPK
  class Stack
    @items : Array(I32) = [] of I32

    def ref push(x : I32)
      guarantees @items.size == old(@items.size) + 1
      @items.push(x)
    end

    def ref clear
      @items.clear
    end
  end
  SPK

describe Coverage do
  it "counts a method that changes its object or returns a value" do
    labels(STACK).should eq ["+Stack.push", "-Stack.clear"]
    labels("primitive P\n  def double(n : I32) : I32\n    m = n\n    m * 2\n  end\nend\n").should eq ["-P.double"]
  end

  it "takes a clause of either kind as a contract" do
    labels("primitive P\n  def half(n : I32) : I32\n    expects n > 0\n    n / 2\n  end\nend\n").should eq ["+P.half"]
  end

  it "leaves out what has nothing to state" do
    labels(<<-SPK).should be_empty
      class Account
        property limit : Int64 = 0
        getter? open : Bool = true
        @balance : Int64 = 0

        def self.new(balance : Int64)
          @balance = balance
        end

        def balance : Int64
          @balance
        end

        def ref balance=(value : Int64)
          @balance = value
        end

        def show(env : Env)
          env.out <~ print("balance")
        end

        def label(n : Int64) : String
          text = "a"
          text
        end

        def twice(&block : Int64 -> None)
          yield @balance
          yield @balance
        end
      end

      interface Sized
        abstract def size : USize
      end

      actor Main
        def self.new(env : Env)
          x = 1
        end
      end
      SPK
  end

  it "counts a private method, and those of Main, as any other" do
    labels(<<-SPK).should eq ["-A._add", "+A._half", "-A._on", "-Main.add"]
      actor A
        maintains @n >= 0
        @n : Int32 = 0

        def ref _add(x : Int32)
          @n += x
        end

        def _half(x : Int32) : Int32
          expects x > 1
          y = x / 2
          y
        end

        on _on(x : Int32)
          @n = x
        end
      end

      actor Main
        def self.new(env : Env)
          x = 1
        end

        def ref add(n : Int64) : Int64
          m = n
          m
        end
      end
      SPK
  end

  it "takes a type's maintains for a handler, but not for a method" do
    body = <<-SPK
        @n : Int32 = 0

        on add(x : Int32)
          @n += x
        end

        def ref take(x : Int32)
          @n -= x
        end
      end
      SPK
    labels("actor A\n" + body).should eq ["-A.add", "-A.take"]
    labels("actor A\n  maintains @n >= 0\n" + body).should eq ["+A.add", "-A.take"]
  end

  it "takes the maintains of the type that a method returns" do
    source = <<-SPK
      class Level
        maintains @n <= 100
        @n : Int32 = 0
      end

      class Plain
        @n : Int32 = 0
      end

      alias Reading = Level?

      class Gauge
        @n : Int32 = 0

        def named(n : Int32) : Reading
          m = n
          nil
        end

        def read(n : Int32) : Level
          m = n
          Level.new
        end

        def find(n : Int32) : Level?
          m = n
          nil
        end

        def all(n : Int32) : Array(Level)
          m = n
          [Level.new]
        end

        def either(n : Int32) : Level | Plain
          m = n
          Level.new
        end

        def plain(n : Int32) : Plain
          m = n
          Plain.new
        end

        def ref move(n : Int32) : Level
          @n = n
          Level.new
        end
      end
      SPK
    labels(source).should eq ["+Gauge.named", "+Gauge.read", "+Gauge.find", "-Gauge.all", "-Gauge.either", "-Gauge.plain", "+Gauge.move"]
    entries = coverage(source)
    entries.last.gap.should eq "Gauge.move changes a field, and no `guarantees` says how"
    entries.first.without(entries.first.clauses).gap.should eq "Gauge.named states no contract"
  end

  it "counts a handler only when it changes a field" do
    labels(<<-'SPK').should eq ["+Stack.heap", "-A.fill", "-A.put", "-A.push", "-A.set", "-A.indirect", "-A._store"]
      class Stack
        @n : Int32 = 0
        def ref heap(x : Int32)
          expects x > 0
          @n += x
        end
      end

      actor A
        @items : Array(Int32) = [] of Int32
        @stack : Stack = Stack.new

        on fill(x : Int32)
          @items << x
        end

        on put(x : Int32)
          @stack.heap(x)
        end

        on push(x : Int32)
          @items.push(x)
        end

        on set(x : Int32)
          @items[0] = x
        end

        on indirect(x : Int32)
          _store(x)
        end

        on report(env : Env)
          env.out <~ print("size: #{@items.size}")
        end

        def ref _store(x : Int32)
          @items.push(x)
        end
      end
      SPK
  end

  it "asks a guarantees of a method that changes a field" do
    source = <<-SPK
      class Shop
        maintains @held <= 100

        property limit : Int32 = 9
        @held : Int32 = 0
        @items : Array(Int32) = [] of Int32

        def ref sell(n : Int32)
          expects n > 0
          @held -= n
        end

        def ref take(n : Int32) : Int32
          expects n > 0
          _store(n)
          n
        end

        def ref _store(n : Int32)
          guarantees @items.size == old(@items.size) + 1
          @items << n
        end

        def ref show(n : Int32)
          expects n > 0
          m = n
        end

        def half(n : Int32) : Int32
          expects n > 0
          m = n
          m / 2
        end

        def ref reset
          @held = 0
        end
      end

      actor A
        @n : Int32 = 0

        on add(n : Int32)
          expects n > 0
          @n = n
        end
      end
      SPK
    coverage(source).compact_map(&.gap).should eq [
      "Shop.sell changes a field, and no `guarantees` says how",
      "Shop.take changes a field, and no `guarantees` says how",
      "Shop.reset states no contract",
    ]
    stored = coverage(source).find! { |entry| entry.label == "Shop._store" }
    stored.without(stored.clauses).gap.should eq "Shop._store states no contract"
  end

  it "names each changed field that no clause names" do
    source = <<-SPK
      class Ring
        maintains @tail < 3

        @slots : Array(Int32) = [0, 0, 0]
        @tail : USize = 0
        @count : USize = 0
        @seen : Bool = false

        def size : USize
          @count
        end

        def ref push(item : Int32)
          guarantees size == old(size) + 1
          @slots[@tail]! = item rescue unreachable
          _advance
          @count += 1
        end

        def ref put(item : Int32)
          guarantees @count == old(@count) + 1
          modifies @slots[@tail], @count
          @slots[@tail]! = item rescue unreachable
          @tail = 0
          @count += 1
        end

        def ref mark
          guarantees @count == old(@count)
          @seen, @tail, @slots = true, 0, [1, 2, 3]
        end

        def ref tidy
          guarantees @slots.size == old(@slots.size)
          @slots.sort_in_place
        end

        def biggest : Int32
          expects @slots.size > 0
          sorted = @slots.sort
          sorted[0]? || 0
        end

        def ref _advance
          guarantees @tail == (old(@tail) + 1) % 3
          @tail = (@tail + 1) % 3
        end
      end
      SPK
    entries = coverage(source)
    entries.compact_map(&.gap).should eq [
      "Ring.push changes @slots and @tail, and no clause names them",
      "Ring.put changes @tail, and no clause names it",
      "Ring.mark changes @seen, @tail and @slots, and no clause names them",
    ]
    put = entries.find! { |entry| entry.label == "Ring.put" }
    put.without(put.promises.keys).gap.should eq "Ring.put changes a field, and no `guarantees` says how"
  end

  it "places each entry at the method's name" do
    entry = coverage(STACK)[1]
    {entry.file, entry.line, entry.col}.should eq({"p.spk", 9, 11})
  end

  it "sums up in a line" do
    Coverage.summary(coverage(STACK)).should eq "contracts: 1 of 2 methods state one"
    Coverage.summary(coverage(STACK).first(1)).should eq "contracts: 1 of 1 method states one"
    Coverage.summary([] of Coverage::Entry).should be_nil
  end

  it "is reported by prove, and fails it when strict" do
    RULE_HOME || pending!("ponyc not found")
    Process.find_executable("z3") || pending!("z3 not found")
    dir = File.tempname("coverage")
    Dir.mkdir_p(dir)
    begin
      path = File.join(dir, "p.spk")
      File.write(path, STACK + "\nactor Main\n  def self.new(env : Env)\n    Stack.new.clear\n  end\nend\n")
      results = {false, true}.map do |strict|
        output = IO::Memory.new
        code = Driver.prove(path, output, strict: strict)
        {code, output.to_s.lines.skip_while { |line| !line.starts_with?("contracts: ") }}
      end
      summary = "contracts: 1 of 2 methods state one"
      results[0].should eq({0, [summary]})
      results[1].should eq({1, [summary, "p.spk:9:11: Stack.clear states no contract"]})
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
