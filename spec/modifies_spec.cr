require "file_utils"
require "./spec_helper"

include Sparkle

# Yields the path of a package whose one file, `main.spk`, holds `source`
# and a `Main` that runs `body`.
private def package(source : String, body : String, &)
  RULE_HOME || pending!("ponyc not found")
  dir = File.tempname("modifies")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), "#{source}\nactor Main\n  def self.new(env : Env)\n    #{body}\n  end\nend\n")
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# Runs `body` after `source`; returns the exit code and what was written
# to standard error, the program's and the build's.
private def run(source : String, body : String, prove : Bool = false) : {Int32, String}
  package(source, body) do |dir|
    said = IO::Memory.new
    code, binary = Driver.build(dir, File.join(dir, "bin"), said, prove: prove)
    return {code, said.to_s} unless code == 0 && binary
    {Process.run(binary, error: said).exit_code, said.to_s}
  end
end

# What `sparkle prove` says of the clauses of `source`, less their places.
private def proves(source : String, word : String = "modifies") : Array(String)
  Process.find_executable("z3") || pending!("z3 not found")
  package(source, "None") do |dir|
    output = IO::Memory.new
    err = IO::Memory.new
    Driver.prove(dir, output, err)
    err.to_s.should eq ""
    output.to_s.lines.compact_map { |line| line[/\Amain\.spk:\d+:\d+: ((?:not covered: )?#{word} .*)\z/, 1]? }
  end
end

private def refused(source : String) : String
  program = Parser.parse(source)
  Contracts.validate(program, "main.spk")
  raise "expected an error"
rescue e : ParseError
  "#{e.line}:#{e.col}: #{e.message}"
end

# A ring whose `push` runs `extra` first.
private def ring(extra : String = "None") : String
  <<-SPK
    class Ring(T : val)
      maintains @slots.size > 0, @count <= @slots.size, @head < @slots.size
      maintains @tail == (@head + @count) % @slots.size

      @slots : Array(T?)
      @head : USize = 0
      @tail : USize = 0
      @count : USize = 0

      def self.new(size : USize)
        expects size > 0
        @slots = Array(T?).init(nil, size)
      end

      def ref push(item : T)
        expects @count < @slots.size
        guarantees @slots[old(@tail)]? is item, @count == old(@count) + 1
        modifies @slots[old(@tail)], @tail, @count
        #{extra}
        @slots[@tail]! = item rescue unreachable
        @tail = (@tail + 1) % @slots.size
        @count += 1
      end
    end
    SPK
end

private NEIGHBOUR = "@slots[(@tail + 1) % @slots.size]! = item rescue unreachable"

private KEEPER = <<-SPK
  class Box
    property n : Int32 = 0
  end

  class Keeper
    @a : Int32 = 0
    @nan : Float64
    @xs : Array(Float64)
    @maybe : Int32? = 3
    @pair : {Int32, String} = {1, "a"}
    @box : Box = Box.new

    def self.new
      @nan = 0.0 / 0.0
      @xs = [0.0 / 0.0, 1.0]
    end

    def ref idle
      modifies @a
      @a = 1
      @box.n = 1
    end

    def ref back
      modifies @a
      @xs[1]! = 2.0 rescue nil
      @xs[1]! = 1.0 rescue nil
    end

    def ref float
      modifies @a
      @nan = 1.0
    end

    def ref slot
      modifies @a
      @xs[0]! = 1.0 rescue nil
    end

    def ref array
      modifies @a
      @xs = [0.0 / 0.0, 1.0]
    end

    def ref maybe
      modifies @a
      @maybe = nil
    end

    def ref pair
      modifies @a
      @pair = {1, "b"}
    end

    def ref box
      modifies @a
      @box = Box.new
    end
  end
  SPK

private STACK = <<-SPK
  class Stack
    @items : Array(Int32) = [1, 2]

    def ref push(x : Int32)
      modifies @items[old(@items.size)]
      @items << x
    end

    def ref pop! : Int32
      modifies @items[@items.size]
      @items.pop!
    end

    def ref late(x : Int32)
      modifies @items[@items.size]
      @items << x
    end

    def ref put(at : USize, x : Int32) : USize
      expects at < @items.size
      modifies @items[result]
      @items[at]! = x rescue unreachable
      at
    end
  end
  SPK

describe "modifies" do
  describe "parsing" do
    it "is one clause, with the text of every line" do
      source = "class A\n  @n : Int32 = 0\n  def ref f(xs : ref Array(Int32), i : USize)\n    guarantees @n == 1\n    modifies xs[i],\n      xs[old(@n).usize]\n    modifies @n\n    @n = 1\n  end\nend\n"
      clauses = Parser.parse(source).items[0].as(TypeDecl).methods.find!(&.name.== "f").guarantees
      clauses.map { |clause| {clause.kind, clause.text, clause.line, clause.col} }.should eq [{"guarantees", "@n == 1", 4, 16}, {"modifies", "xs[i], xs[old(@n).usize], @n", 5, 14}]
      places = clauses[1].cond.as(Places)
      places.whole?("@n").should be_true
      places.whole?("xs").should be_false
      places.slots("xs").size.should eq 2
    end

    it "comes last, and lists places" do
      method = ->(clauses : String) { refused("class A\n  @s : Array(Int32) = [1]\n  def ref f(i : USize)\n    #{clauses}\n    i\n  end\nend\n") }
      method.call("modifies @s\n    guarantees i == 1").should eq "5:5: `guarantees` must come before `modifies`"
      method.call("modifies @s\n    expects i == 1").should eq "5:5: `expects` must come before `modifies`"
      method.call("i\n    modifies @s").should eq "5:5: `modifies` must open a `def` or an `on`, before its body"
      method.call("modifies @s[i]?").should eq "4:14: `modifies` lists fields, as `@count`, arrays, as `@slots` or the parameter `xs`, and slots, as `@slots[i]`, not `@s[i]?`; write the slot without `?`"
      method.call("modifies @s.size").should eq "4:14: `modifies` lists fields, as `@count`, arrays, as `@slots` or the parameter `xs`, and slots, as `@slots[i]`, not `@s.size`"
    end
  end

  it "refuses what is no field or array of the method's" do
    method = ->(place : String) { refused("class A\n  @n : Int32 = 0\n  def ref f(i : USize, b : box Array(Int32))\n    modifies #{place}\n    i\n  end\nend\n") }
    method.call("@m").should eq "4:14: `@m` is not a field of `A`"
    method.call("n").should eq "4:14: `n` is not a parameter; a field is written `@n`"
    method.call("i").should eq "4:14: `modifies` can list a parameter only when it is an `Array` that the method may change"
    method.call("b").should eq "4:14: `modifies` can list a parameter only when it is an `Array` that the method may change"
    method.call("@n[i]").should eq "4:14: `@n` is not an `Array`, so `modifies` cannot list a slot of it: write `@n`"
  end

  it "refuses to stand where there is nothing to compare" do
    refused("class A\n  @n : Int32\n  def self.new\n    modifies @n\n    @n = 1\n  end\nend\n").should eq "4:14: a constructor cannot have `modifies`: it gives every field its first value"
    refused("actor A\n  @n : Int32 = 0\n  on f\n    modifies @n\n    @n = 1\n  end\nend\n").should eq "4:14: a message handler cannot have `modifies`: no caller sees its end"
    refused("trait T\n  abstract def f(xs : ref Array(Int32))\n    modifies xs\nend\n").should eq "3:14: `modifies` cannot stand in a trait, which has no fields to list: state it in the types that define `f`"
  end

  describe "when it runs" do
    it "stops at the neighbour's slot" do
      pushes = "ring = Ring(String).new(3)\n    ring.push(\"a\")\n    ring.push(\"b\")\n    ring.push(\"c\")"
      run(ring, pushes).should eq({0, ""})
      run(ring(NEIGHBOUR), pushes).should eq({1, "main.spk:18:14: contract failed in Ring.push: modifies @slots[old(@tail)], @tail, @count: @slots[1] changed\n"})
      code, said = run(ring(NEIGHBOUR), pushes, prove: true)
      {code, said.lines.last}.should eq({1, "main.spk:18:14: contract failed in Ring.push: modifies @slots[old(@tail)], @tail, @count: @slots[1] changed"})
    end

    it "compares every field that is not listed, and knows a NaN" do
      run(KEEPER, "k = Keeper.new\n    k.idle\n    k.back").should eq({0, ""})
      {"float" => "@nan changed", "slot" => "@xs[0] changed", "array" => "@xs is another array", "maybe" => "@maybe changed", "pair" => "@pair changed", "box" => "@box changed"}.each do |name, change|
        code, said = run(KEEPER, "Keeper.new.#{name}")
        {code, said.gsub(/\Amain\.spk:\d+:14: /, "")}.should eq({1, "contract failed in Keeper.#{name}: modifies @a: #{change}\n"})
      end
    end

    it "reads an index at the end, so a size and a result can be named" do
      run(STACK, "s = Stack.new\n    s.push(3)\n    s.pop! rescue 0\n    s.put(1, 5)").should eq({0, ""})
      run(STACK, "Stack.new.late(3)").should eq({1, "main.spk:15:14: contract failed in Stack.late: modifies @items[@items.size]: @items[2] changed\n"})
    end
  end

  describe "in the method, as proved" do
    it "judges a ring and its neighbour bug" do
      proves(ring).should eq ["modifies @slots[old(@tail)], @tail, @count: proved"]
      proves(ring(NEIGHBOUR)).size.should eq 1
      proves(ring(NEIGHBOUR))[0].should start_with "modifies @slots[old(@tail)], @tail, @count: counterexample, @slots may change elsewhere, when "
    end

    it "judges each kind of field" do
      found = proves(KEEPER)
      found.map(&.gsub(/, when .*/, "")).should eq [
        "modifies @a: proved",
        "modifies @a: counterexample, @xs may change",
        "modifies @a: counterexample, @nan may change",
        "modifies @a: counterexample, @xs may change",
        "modifies @a: counterexample, @xs may be another array",
        "modifies @a: counterexample, @maybe may change",
        "modifies @a: counterexample, @pair may change",
        "modifies @a: counterexample, @box may change",
      ]
    end

    it "judges what grows and shrinks, and says when an index is read" do
      found = proves(STACK)
      [found[0], found[1], found[3]].should eq ["modifies @items[old(@items.size)]: proved", "modifies @items[@items.size]: proved", "modifies @items[result]: proved"]
      found[2].should start_with "modifies @items[@items.size]: counterexample, @items may change elsewhere (the index reads `@items` at the end: `old(…)` reads it at the start), when "
    end

    it "tells apart the arrays a method is given" do
      proves(<<-SPK).map(&.gsub(/, when .*/, "")).should eq ["modifies xs[i]: proved", "modifies xs: counterexample, ys may change"]
        primitive P
          def one(xs : ref Array(Int32), ys : ref Array(Int32), i : USize)
            modifies xs[i]
            xs[i]! = 7 rescue nil
          end

          def two(xs : ref Array(Int32), ys : ref Array(Int32))
            modifies xs
            ys[0]! = 1 rescue nil
          end
        end
        SPK
    end
  end

  describe "of arrays that may be one" do
    it "lists a slot of the array, by whichever name" do
      source = <<-SPK
        class C
          def ref one(xs : ref Array(Int32), ys : ref Array(Int32))
            modifies xs[0]
            xs[0]! = 7 rescue nil
          end

          def ref whole(xs : ref Array(Int32), ys : ref Array(Int32))
            modifies xs
            xs[1]! = 7 rescue nil
          end

          def ref other(xs : ref Array(Int32), ys : ref Array(Int32))
            modifies xs[0]
            ys[0]! = 7 rescue nil
          end
        end
        SPK
      proves(source).map(&.gsub(/, when .*/, "")).should eq ["modifies xs[0]: proved", "modifies xs: proved", "modifies xs[0]: counterexample, ys may change"]
      run(source, "a = [1, 2]\n    c = C.new\n    c.one(a, a)\n    c.whole(a, a)\n    a[0]! = 1 rescue nil\n    c.other(a, a)").should eq({0, ""})
      run(source, "C.new.other([1], [2])").should eq({1, "main.spk:13:14: contract failed in C.other: modifies xs[0]: ys[0] changed\n"})
    end

    it "keeps what a write to one cannot have changed in the other" do
      proves(<<-SPK, "guarantees").map(&.gsub(/, when .*/, "")).should eq ["guarantees ys[1]? == old(ys[1]?): proved", "guarantees ys[0]? == old(ys[0]?): counterexample"]
        class C
          def ref one(xs : ref Array(Int32), ys : ref Array(Int32))
            guarantees ys[1]? == old(ys[1]?)
            guarantees ys[0]? == old(ys[0]?)
            xs[0]! = 7 rescue nil
          end
        end
        SPK
    end
  end

  describe "after a call, as proved" do
    it "knows what is not listed, and only that" do
      proves(<<-SPK, "guarantees").map(&.gsub(/, (when|assuming) .*/, "")).should eq ["guarantees @s[2]? == old(@s[2]?): proved", "guarantees @s[1]? == old(@s[1]?): counterexample", "guarantees @s.size <= old(@s.size) + 1: proved", "guarantees @n == old(@n): proved", "guarantees @n == old(@n): counterexample"]
        class C
          @s : Array(Int32) = [1, 2, 3]
          @n : Int32 = 0

          def ref two(i : USize, j : USize)
            modifies @s[i], @s[j]
            @s[i]! = 1 rescue nil
            @s[j]! = 1 rescue nil
          end

          def ref count
            modifies @n
            @n = 1
          end

          def ref other
            guarantees @s[2]? == old(@s[2]?)
            guarantees @s[1]? == old(@s[1]?)
            guarantees @s.size <= old(@s.size) + 1
            guarantees @n == old(@n)
            two(0, 1)
          end

          def ref same
            guarantees @n == old(@n)
            count
          end
        end
        SPK
    end

    it "relies on what a method lists, in a loop too" do
      calls = <<-'SPK'
        class C
          @stack : Array(Int64) = [] of Int64
          @log : Array(String) = [] of String
          @defs : Hash(String, Array(String)) = {} of String => Array(String)

          def ref note(word : String)
            modifies @log
            @log << "error #{word}"
          end

          def ref once(words : Array(String))
            modifies @log
            note("x")
          end

          def ref often(words : Array(String))
            modifies @log
            i : USize = 0
            while i < words.size
              note(words[i]? || "")
              i += 1
            end
          end

          def ref wrong(words : Array(String))
            modifies @stack
            words.size.times { |i| note("x") }
          end

          def ref define(words : Array(String))
            modifies @defs
            body = [] of String
            words.each { |word| body << word }
            @defs["x"] = body.clone
          end

          def ref copy(word : String)
            modifies @defs
            if body = @defs[word]?
              @defs["y"] = body.clone
            end
          end
        end
        SPK
      proves(calls).map(&.gsub(/, when .*/, "")).should eq [
        "modifies @log: proved", "modifies @log: proved", "modifies @log: proved",
        "modifies @stack: counterexample, @log may change", "modifies @defs: proved", "modifies @defs: proved",
      ]
    end

    it "does not trust a method that reaches an array through what it holds" do
      hidden = <<-SPK
        class C
          @a : Int32 = 3
          @held : Hash(Int32, Array(Int32)) = {} of Int32 => Array(Int32)

          def ref hold(xs : Array(Int32))
            @held[0] = xs
          end

          def ref poke
            modifies @a
            if b = @held[0]?
              b[0]! = 9 rescue nil
            end
          end

          def ref once(xs : Array(Int32))
            guarantees xs[0]? == old(xs[0]?)
            poke
          end

          def ref twice(xs : Array(Int32))
            guarantees xs[0]? == old(xs[0]?)
            2.times { |i| poke }
          end
        end
        SPK
      proves(hidden, "guarantees").map(&.gsub(/, when .*/, "")).uniq!.should eq ["guarantees xs[0]? == old(xs[0]?): counterexample"]
      code, said = run(hidden, "xs = [1]\n    c = C.new\n    c.hold(xs)\n    c.once(xs)")
      code.should_not eq 0
      said.should contain "contract failed in C.once: guarantees xs[0]? == old(xs[0]?)"
    end

    it "knows that a copy holds the same" do
      proves(<<-SPK, "guarantees").map(&.gsub(/, when .*/, "")).should eq ["guarantees result < 5: proved", "guarantees result < 5: counterexample"]
        class C
          def same(xs : Array(Int32)) : Int32
            expects xs.size == 3, xs.all? { |x| x < 5 }
            guarantees result < 5
            ys = xs.clone
            ys[2]! rescue unreachable
          end

          def other(xs : Array(Int32)) : Int32
            expects xs.size == 3, xs.all? { |x| x < 5 }
            guarantees result < 5
            ys = xs.clone
            ys[2]! = 9 rescue unreachable
            ys[2]! rescue unreachable
          end
        end
        SPK
    end

    it "keeps an array that a loop only sums, and shows what the loop changes" do
      proves(<<-SPK, "maintains").should eq ["maintains @counts.size == 8 after C.new: proved", "maintains @counts.size == 8 after C.add: proved"]
        class C
          maintains @counts.size == 8
          @counts : Array(USize) = [0, 0, 0, 0, 0, 0, 0, 0]

          def ref add
            n : USize = 0
            while n < 8
              n += 1
              total = @counts.sum
            end
          end
        end
        SPK
      count = <<-SPK
        primitive P
          def count(first : USize, last : USize) : USize
            expects first >= 1, last >= first, last <= 1000
            guarantees result <= last - first + 1
            total : USize = 0
            n = first
            while n <= last
              maintains total <= n - firstEXTRA
              total += 1 if n % 7 == 3
              n += 1
            end
            total
          end
        end
        SPK
      proves(count.sub("EXTRA", ""), "guarantees").should eq ["guarantees result <= last - first + 1: counterexample, when first = 1, last = 1, n = 3, total = 2; the loop at 7:5 may change `total`, and all it maintains of it is `total <= n - first`"]
      proves(count.sub("EXTRA", ", n <= last + 1"), "guarantees").should eq ["guarantees result <= last - first + 1: proved"]
    end

    it "does not take the same object for the same contents" do
      proves(<<-SPK, "guarantees").map(&.gsub(/, (when|assuming) .*/, "")).uniq!.should eq ["guarantees result == 1: counterexample"]
        class C
          @maybe : Array(Int32)? = nil
          @pair : {Array(Int32), Int32} = {[1], 5}
          @a : Int32 = 0

          def ref deep
            modifies @a
            @pair[0][0]! = 9 rescue nil
            if xs = @maybe
              xs[0]! = 9 rescue nil
            end
          end

          def ref maybe : Int32
            guarantees result == 1
            @maybe = [1]
            deep
            (@maybe || [1])[0]! rescue 2
          end

          def ref pair : Int32
            guarantees result == 1
            @pair = {[1], 5}
            deep
            @pair[0][0]! rescue 2
          end
        end
        SPK
    end
  end
end
