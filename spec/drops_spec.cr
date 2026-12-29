require "file_utils"
require "./spec_helper"

# Builds `source` with `--prove` as a one-file package whose `Main` runs
# `call`; returns the exit code, what the build said, the binary's bytes
# and the report. Pending when ponyc or z3 is not found.
private def build_proved(source : String, call : String = "None", release : Bool = false) : {Int32, String, String, String}
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.join(Dir.tempdir, "sparkle-drops-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), source + "\nactor Main\n  def self.new(env : Env)\n    #{call}\n  end\nend\n")
    err = IO::Memory.new
    code, binary = Sparkle::Driver.build(dir, File.join(dir, "bin"), err, release: release, prove: true)
    bytes = binary && File.exists?(binary) ? File.read(binary) : ""
    report = binary && File.exists?("#{binary}.prove.txt") ? File.read("#{binary}.prove.txt") : ""
    {code, err.to_s, bytes, report}
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "sparkle build --prove" do
  it "drops a proved check, and says so" do
    code, said, binary, report = build_proved(<<-SPK, "C.new.sum_to(10)")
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
      SPK
    code.should eq 0
    said.should match /^sparkle: dropped 1 of 1 arithmetic checks and 0 of 0 contract checks \(see .*\.prove\.txt\)$/
    report.should contain "main.spk:7:7: overflow: proved"
    binary.should_not contain "main.spk:7:7"
  end

  it "keeps a check with a counterexample" do
    code, said, binary, _ = build_proved(<<-SPK, "C.new.bump(1)")
      class C
        def bump(n : U8) : U8
          n + 1
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 0 of 1 arithmetic checks"
    binary.should contain "main.spk:3:5"
  end

  it "keeps a check whose proof reads the size of an array another reference may change" do
    code, said, _, report = build_proved(<<-SPK)
      class C
        @items : Array(USize) = [] of USize

        def count(clock : Clock) : USize
          i : USize = 0
          while i < @items.size
            i += 1
            clock.tick
          end
          i
        end

        def ref items : Array(USize)
          @items
        end
      end

      class Clock
        def ref tick
          None
        end
      end
      SPK
    code.should eq 0
    report.should contain "main.spk:7:7: overflow: proved"
    said.should contain "dropped 0 of 1 arithmetic checks"
  end

  it "drops a check whose proof reads the size of an array only its field holds" do
    code, said, _, report = build_proved(<<-SPK, "C.new.count")
      class C
        @items : Array(USize) = [] of USize

        def count : USize
          i : USize = 0
          while i < @items.size
            i += 1
            Clock.tick
          end
          i
        end

        def ref add(x : USize)
          @items << x
        end
      end

      primitive Clock
        def tick
          None
        end
      end
      SPK
    code.should eq 0
    report.should contain "main.spk:7:7: overflow: proved"
    said.should contain "dropped 1 of 1 arithmetic checks"
  end

  it "keeps the check when the field holds an array it was given" do
    _, said, _, _ = build_proved(<<-SPK)
      class C
        @items : Array(USize)

        def self.new(items : Array(USize))
          @items = items
        end

        def count(clock : Clock) : USize
          i : USize = 0
          while i < @items.size
            i += 1
            clock.tick
          end
          i
        end
      end

      class Clock
        def ref tick
          None
        end
      end
      SPK
    said.should contain "dropped 0 of 1 arithmetic checks"
  end

  it "keeps the check when a method holds the field's array in a local" do
    _, said, _, _ = build_proved(<<-SPK)
      class C
        @items : Array(USize) = [] of USize

        def count(clock : Clock) : USize
          i : USize = 0
          while i < @items.size
            i += 1
            clock.tick
          end
          i
        end

        def ref share(other : Keeper)
          xs = @items
          other.keep(xs)
        end
      end

      class Keeper
        @held : Array(USize) = [] of USize

        def ref keep(xs : Array(USize))
          @held = xs
        end
      end

      class Clock
        def ref tick
          None
        end
      end
      SPK
    said.should contain "dropped 0 of 1 arithmetic checks"
  end

  it "drops a check on a val or iso array, and keeps it on a ref one" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def frozen(xs : val Array(USize), clock : Clock) : USize
          i : USize = 0
          while i < xs.size
            i += 1
            clock.tick
          end
          i
        end

        def owned(xs : iso Array(USize), clock : Clock) : USize
          i : USize = 0
          while i < xs.size
            i += 1
            clock.tick
          end
          i
        end

        def shared(xs : Array(USize), clock : Clock) : USize
          i : USize = 0
          while i < xs.size
            i += 1
            clock.tick
          end
          i
        end
      end

      class Clock
        def ref tick
          None
        end
      end
      SPK
    report.should contain "main.spk:23:7: overflow: proved"
    said.should contain "dropped 2 of 3 arithmetic checks"
  end

  it "drops a check that rests on what all? says of a val array, and keeps it on a ref one once a call runs" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def frozen!(xs : val Array(U32), clock : Clock) : U32
          expects xs.all? { |c| c < 100 }
          clock.tick
          xs[0]! + 1
        end

        def shared!(xs : Array(U32), clock : Clock) : U32
          expects xs.all? { |c| c < 100 }
          clock.tick
          xs[0]! + 1
        end
      end

      class Clock
        @seen : Array(U32) = [] of U32

        def ref tick
          None
        end
      end
      SPK
    report.should contain "main.spk:11:5: overflow: counterexample"
    said.should contain "dropped 1 of 2 arithmetic checks"
  end

  it "keeps a returned array unshared while only the method can reach it" do
    _, said, _, report = build_proved(<<-SPK)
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

        def touch(xs : Array(U32), n : USize)
          expects xs.all? { |d| d < 10 }
          guarantees xs.all? { |d| d < 10 }
          None
        end

        def made!(n : USize) : U32
          xs = make(n)
          touch(xs, n)
          Clock.tick
          xs[0]! + 1
        end

        def recovered!(n : USize) : U32
          xs = recover val do
            make(n)
          end
          Clock.tick
          xs[0]! + 1
        end

        def kept!(n : USize) : U32
          xs = make(n)
          Keeper.keep(xs)
          Clock.tick
          xs[0]! + 1
        end
      end

      primitive Keeper
        def keep(xs : Array(U32)) : Array(U32)
          expects xs.all? { |d| d < 10 }
          guarantees xs.all? { |d| d < 10 }
          xs
        end
      end

      primitive Clock
        def tick
          None
        end
      end
      SPK
    report.should contain "main.spk:22:5: overflow: proved"
    report.should contain "main.spk:30:5: overflow: proved"
    report.should contain "main.spk:37:5: overflow: proved"
    said.should contain "dropped 3 of 4 arithmetic checks"
  end

  it "keeps the checks of a method the prover did not walk to the end" do
    code, said, _, report = build_proved(<<-SPK)
      class C
        def f(n : U8) : U8
          begin
            n
          ensure
            n
          end
          if n < 10
            n + 1
          else
            n
          end
        end
      end
      SPK
    code.should eq 0
    report.should contain "the rest of C.f is not checked"
    said.should contain "dropped 0 of 1 arithmetic checks"
  end

  it "keeps only the check the prover cannot model when it walks on past it" do
    code, said, _, report = build_proved(<<-SPK)
      class C
        def f(x : Float64, n : U8) : U8
          y = x.to_u8
          if n < 10
            n + 1
          else
            n
          end
        end
      end
      SPK
    code.should eq 0
    report.should contain "not covered: a conversion from a float"
    said.should contain "dropped 1 of 2 arithmetic checks"
  end

  it "drops a proved check in a yielding method's copy" do
    code, said, binary, _ = build_proved(<<-SPK, "C.new.total")
      class C
        def upto(n : U8)
          i : U8 = 0
          while i < n
            yield i
            i += 1
          end
        end

        def total : U8
          s : U8 = 0
          upto(5) { |i| s &+= i }
          s
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 1 of 1 arithmetic checks"
    binary.should_not contain "main.spk:12:"
  end

  it "drops both checks that share a position only when both are proved" do
    code, said, _, _ = build_proved(<<-SPK)
      class C
        def f(a : U8, b : U8) : U8
          expects a < 10, b < 10
          a + b + 1
        end

        def g(a : U8, b : U8) : U8
          expects a < 10
          a + b + 1
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 2 of 4 arithmetic checks"
  end

  it "drops a proved guarantees, and keeps one that may fail" do
    code, said, binary, _ = build_proved(<<-SPK, "C.new.twice(3); C.new.half(3)")
      class C
        def twice(n : U8) : U8
          expects n < 100
          guarantees result >= n
          n * 2
        end

        def half(n : U8) : U8
          guarantees result > 0
          n / 2
        end
      end
      SPK
    code.should eq 0
    said.should contain "1 of 2 contract checks"
    binary.should_not contain "guarantees result >= n"
    binary.should contain "guarantees result > 0"
  end

  it "drops a type's proved maintains after each method" do
    code, said, binary, _ = build_proved(<<-SPK, "c = C.new; c.up; c.reset")
      class C
        maintains @n >= 0
        maintains @n <= 10

        @n : Int32 = 0

        def ref up
          @n = @n < 10 ? @n + 1 : @n
        end

        def ref reset
          @n = 0
        end
      end
      SPK
    code.should eq 0
    said.should contain "3 of 3 contract checks"
    binary.should_not contain "maintains @n <= 10"
  end

  it "keeps a type's maintains after a method that breaks it and raises" do
    code, said, binary, _ = build_proved(<<-SPK, "begin; C.new.set!(3); rescue; None; end")
      class C
        maintains @a == @b
        @a : USize = 0
        @b : USize = 0

        def ref set!(n : USize)
          @a = n
          raise if n == 3
          @b = n
        end
      end
      SPK
    code.should eq 0
    said.should contain "1 of 2 contract checks"
    binary.should contain "maintains @a == @b"
  end

  it "leaves out a type's maintains, and the arithmetic in it, when no method checks it" do
    code, said, binary, _ = build_proved(<<-SPK, "c = C.new; c.reset")
      class C
        maintains @a + @b <= 10

        @a : UInt8 = 0
        @b : UInt8 = 0

        def ref reset
          @a = 0
          @b = 0
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 0 of 0 arithmetic checks and 2 of 2 contract checks"
    binary.should_not contain "maintains @a + @b <= 10"
  end

  it "leaves out a clause about an element only of an array no other reference can change" do
    code, said, binary, report = build_proved(<<-SPK, "k = Keeper.new; k.own(1); k.lent(k.share, 1)")
      class Keeper
        @own : Array(Int32) = [0]
        @lent : Array(Int32) = [0]

        def self.new
        end

        def ref share : ref Array(Int32)
          @lent
        end

        def ref own(v : Int32)
          guarantees @own.last? == v
          @own << v
        end

        def ref lent(xs : ref Array(Int32), v : Int32)
          guarantees @lent.last? == old(@lent.last?)
          xs << v
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 0 of 0 arithmetic checks and 1 of 2 contract checks"
    binary.should_not contain "guarantees @own.last? == v"
    binary.should contain "guarantees @lent.last? == old(@lent.last?)"
    report.should contain "guarantees @lent.last? == old(@lent.last?): proved"
  end

  it "keeps every maintains that rests on a method that may break it" do
    code, said, _, report = build_proved(<<-SPK, "c = C.new; c.up; c.wild(3)")
      class C
        maintains @n >= 0

        @n : Int32 = 0

        def ref up
          @n = @n < 10 ? @n + 1 : @n
        end

        def ref wild(x : Int32)
          @n = x
        end
      end
      SPK
    code.should eq 0
    report.should contain "maintains @n >= 0 after C.up: proved, assuming C.wild"
    said.should contain "1 of 3 contract checks"
  end

  it "drops a loop's proved maintains" do
    code, said, binary, _ = build_proved(<<-SPK, "C.new.count(5)")
      class C
        def count(n : USize) : USize
          i : USize = 0
          while i < n
            maintains i <= n
            i += 1
          end
          i
        end
      end
      SPK
    code.should eq 0
    said.should contain "1 of 1 arithmetic checks and 1 of 1 contract checks"
    binary.should_not contain "maintains i <= n"
  end

  it "keeps an unproved maintains of a loop with --release, as proofs rest on it" do
    code, said, binary, _ = build_proved(<<-SPK, "P.left(9); P.right(9)", release: true)
      primitive P
        def left(n : UInt8) : UInt8
          i : UInt8 = 0
          while i < n
            maintains i <= 5
            i += 1
          end
          5 - i
        end

        def right(n : UInt8) : UInt8
          i : UInt8 = 0
          while i < n
            maintains i <= n
            i += 1
          end
          n - i
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 4 of 4 arithmetic checks and 1 of 2 contract checks"
    binary.should contain "maintains i <= 5"
    binary.should_not contain "maintains i <= n"
  end

  it "drops a proved checkpoint" do
    code, said, binary, _ = build_proved(<<-SPK, "C.new(3).size")
      class C
        @items : Array(Bool) = [] of Bool

        def self.new(count : USize)
          count.times do |i|
            @items << false
            maintains @items.size == i + 1
          end
        end

        def size : USize
          @items.size
        end
      end
      SPK
    code.should eq 0
    said.should contain "1 of 1 contract checks"
    binary.should_not contain "maintains @items.size == i + 1"
  end

  it "keeps a field unshared from where a constructor's body assigns it a new array" do
    code, said, _, report = build_proved(<<-SPK, "C.new(3)")
      class C
        @items : Array(USize)

        def self.new(n : USize)
          @items = [] of USize
          i : USize = 0
          while i < n
            maintains @items.size == i
            @items << i
            i += 1
          end
        end
      end
      SPK
    code.should eq 0
    report.should contain "maintains @items.size == i after a pass of the loop at 7:5: proved"
    said.should contain "1 of 1 contract checks"
  end

  it "keeps a field only constructors assign through a call that may change the object" do
    _, said, _, report = build_proved(<<-SPK)
      class C
        @n : USize

        def self.new(n : USize)
          @n = n
        end

        def grow(other : Other) : USize
          expects @n <= 100
          other.poke
          @n + 1
        end
      end

      class Other
        def poke
        end
      end
      SPK
    report.should contain "main.spk:11:5: overflow: proved"
    said.should contain "dropped 1 of 1 arithmetic checks"
  end

  it "keeps a check that rests on a trait's promise when a type overrides the method" do
    _, said, binary, _ = build_proved(<<-SPK, "P.by_trait(Round.new)")
      trait Shape
        def ref grow : USize
          guarantees result <= 10
          5
        end
      end

      class Round
        include Shape
        def ref grow : USize
          900
        end
      end

      primitive P
        def by_trait(s : ref Shape) : USize
          guarantees result <= 10
          s.grow
        end
      end
      SPK
    said.should contain "1 of 3 contract checks"
    binary.should contain "main.spk:3:16: contract failed in Round.grow"
    binary.should contain "main.spk:17:16: contract failed in P.by_trait"
  end

  it "forgets a field another method assigns" do
    _, said, _, _ = build_proved(<<-SPK)
      class C
        @n : USize

        def self.new(n : USize)
          @n = n
        end

        def grow(other : Other) : USize
          expects @n <= 100
          other.poke
          @n + 1
        end

        def ref reset
          @n = 0
        end
      end

      class Other
        @held : C? = nil

        def ref poke
          if c = @held
            c.reset
          end
        end
      end
      SPK
    said.should contain "dropped 0 of 1 arithmetic checks"
  end

  it "drops a check beside a callee's expects that the prover cannot model" do
    _, said, _, report = build_proved(<<-SPK)
      class C
        def add(other : Other, x : U8) : U8
          expects x < 10
          other.take(3)
          x + 1
        end
      end

      class Other
        @limit : USize = 10

        def take(v : USize)
          expects v <= @limit
        end
      end
      SPK
    report.should contain "not covered: expects v <= @limit of Other.take"
    report.should contain "main.spk:5:5: overflow: proved"
    said.should contain "dropped 1 of 1 arithmetic checks"
  end

  it "keeps a clause whose proof reads the size of an array another reference may change" do
    code, said, _, report = build_proved(<<-SPK, "C.new.add(1)")
      class C
        @items : Array(USize) = [] of USize

        def ref add(x : USize)
          guarantees @items.size == old(@items.size) + 1
          @items.push(x)
        end

        def ref items : Array(USize)
          @items
        end
      end
      SPK
    code.should eq 0
    report.should contain "guarantees @items.size == old(@items.size) + 1: proved"
    said.should contain "0 of 1 contract checks"
  end

  it "drops a clause whose proof reads the size of an array only its field holds" do
    code, said, _, _ = build_proved(<<-SPK, "C.new.add(1)")
      class C
        @items : Array(USize) = [] of USize

        def ref add(x : USize)
          guarantees @items.size == old(@items.size) + 1
          @items.push(x)
        end

        def ref take : USize?
          @items.shift?
        end
      end
      SPK
    code.should eq 0
    said.should contain "1 of 1 contract checks"
  end

  it "drops a check on a shared array's size when nothing runs before it" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def last(xs : box Array(USize)) : USize
          return 0 if xs.size == 0
          xs.size - 1
        end
      end
      SPK
    report.should contain "main.spk:4:5: overflow: proved"
    said.should contain "dropped 1 of 1 arithmetic checks"
  end

  it "keeps a check on a shared array's size when a call runs before it" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def last(xs : box Array(USize), clock : Clock) : USize
          return 0 if xs.size == 0
          clock.tick
          xs.size - 1
        end
      end

      class Clock
        @seen : Array(USize) = [] of USize

        def ref tick
          None
        end
      end
      SPK
    report.should contain "main.spk:5:5: overflow: counterexample"
    said.should contain "dropped 0 of 1 arithmetic checks"
  end

  it "keeps a check in a loop whose later statement runs a call" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def count(xs : box Array(USize), clock : Clock) : USize
          i : USize = 0
          while i < xs.size
            i += 1
            clock.tick
          end
          i
        end
      end

      class Clock
        def ref tick
          None
        end
      end
      SPK
    report.should contain "main.spk:5:7: overflow: proved"
    said.should contain "dropped 0 of 1 arithmetic checks"
  end

  it "drops a check across a primitive's getter, and keeps it across a primitive call given an array that may alias" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def last(xs : Array(USize), ys : Array(USize)) : USize
          return 0 if xs.size == 0
          Trim.cut(ys)
          xs.size - 1
        end

        def quiet(xs : box Array(USize)) : USize
          return 0 if xs.size == 0
          Clock.tick
          xs.size - 1
        end
      end

      primitive Trim
        def cut(ys : Array(USize))
          ys.clear
        end
      end

      primitive Clock
        def tick
          None
        end
      end
      SPK
    report.should contain "main.spk:5:5: overflow: proved"
    report.should contain "main.spk:11:5: overflow: proved"
    said.should contain "dropped 1 of 2 arithmetic checks"
  end

  it "drops a check across a primitive call given only integers" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def last(xs : box Array(USize)) : USize
          return 0 if xs.size == 0
          Log.note(xs.size)
          xs.size - 1
        end
      end

      primitive Log
        def note(n : USize) : USize
          n + 0
        end
      end
      SPK
    report.should contain "main.spk:5:5: overflow: proved"
    said.should contain "dropped 2 of 2 arithmetic checks"
  end

  it "keeps a field unshared across a primitive call that can keep no reference, from the constructor on" do
    code, said, _, _ = build_proved(<<-'SPK', "Acc.new(2).put(3)")
      class Acc
        maintains @sum.all? { |x| x < 10 }

        @sum : Array(UInt64) = [] of UInt64

        def self.new(n : USize)
          n.times do |i|
            maintains @sum.all? { |x| x < 10 }
            @sum << 0
          end
        end

        def ref put(x : UInt64) : String
          expects x < 10
          @sum << x
          Show.text(@sum)
        end
      end

      primitive Show
        def text(a : box Array(UInt64)) : String
          "#{a.size}"
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 0 of 0 arithmetic checks and 3 of 3 contract checks"
  end

  it "keeps what it knows of a val array passed to a call, and forgets it of a ref one" do
    _, said, _, report = build_proved(<<-SPK)
      primitive P
        def frozen(xs : val Array(USize)) : USize
          return 0 if xs.size == 0
          Show.it(xs)
          xs.size - 1
        end

        def shared(xs : Array(USize)) : USize
          return 0 if xs.size == 0
          Show.poke(xs)
          xs.size - 1
        end
      end

      primitive Show
        def it(xs : box Array(USize)) : String
          "x"
        end

        def poke(xs : Array(USize)) : String
          "x"
        end
      end
      SPK
    report.should contain "main.spk:5:5: overflow: proved"
    report.should contain "main.spk:11:5: overflow: counterexample"
    said.should contain "dropped 1 of 2 arithmetic checks"
  end

  it "types the result of a call to a primitive's method by its return type" do
    _, said, _, report = build_proved(<<-SPK)
      primitive Mix
        def hash(x : U8) : U8
          x &* 7
        end
      end

      primitive P
        def bucket(x : U8) : U8
          Mix.hash(x) % 10
        end
      end
      SPK
    report.should contain "main.spk:9:5: overflow: proved"
    said.should contain "dropped 1 of 1 arithmetic checks"
  end

  it "keeps a check that rests on what an interface promises" do
    code, _, binary, report = build_proved(<<-SPK, "Calls.above(Big.new)")
      interface Sized
        abstract def length : U8
          guarantees result <= 100
      end

      class Big
        def length : U8
          255
        end
      end

      primitive Calls
        def above(s : Sized) : U8
          s.length + 1
        end
      end
      SPK
    code.should eq 0
    report.should contain "main.spk:14:5: overflow: proved, assuming every other Sized.length"
    binary.should contain "main.spk:14:5"
  end
end
