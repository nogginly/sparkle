require "./spec_helper"

include Sparkle

private INLINER_HOME = Driver.find_pony_home(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

# The lowered tree of `sparkle`, with its yielding methods inlined.
private def inlined(sparkle : String) : {Int32, String}
  dir = File.tempname("inliner")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), sparkle)
  err = IO::Memory.new
  code, text = Driver.tree_text(dir, err)
  {code, text || err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

# ponyc's parse of `pony`, as a package of its own.
private def parsed(pony : String, home : String) : String
  dir = File.tempname("inliner")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.pony"), pony)
  Ponyc.parse_text(dir, home)
ensure
  FileUtils.rm_rf(dir) if dir
end

private BAG = <<-SPK
  class Bag
    @items : Array(UInt32)

    def self.new
      @items = [] of UInt32
    end

    def each_item
      @items.each do |x|
        yield x
      end
    end
  end

  SPK

private MAIN_MAP = <<-SPK
  actor Main
    def self.new(env : Env)
      xs : Array(Int64) = [1, 2]
      ys = xs.map do |x|
        BODY
      end
    end
  end
  SPK

describe Inliner do
  if home = INLINER_HOME
    it "replaces a call with a block by a copy of the yielding method" do
      code, tree = inlined(BAG + <<-SPK)
        actor Main
          def self.new(env : Env)
            bag = Bag.new
            total : UInt32 = 0
            bag.each_item do |v|
              total += v
            end
            env.out.print(total.string)
          end
        end
        SPK
      code.should eq(0), tree
      tree.should eq parsed(<<-PONY + SUPPORT_USES + <<-PONY + SUPPORT + <<-PONY, home)
        use "spk_prelude"

        PONY
        class Bag
          var _items: Array[U32]

          new create() =>
            _items = Array[U32].create()

          fun spk_yf_items(): this->Array[U32] =>
            _items
        PONY

        actor Main
          new create(env: Env) =>
            var bag = Bag.create()
            var total: U32 = 0
            var y1_self = bag
            for y1_x in y1_self.spk_yf_items().values() do
              var y2_v = y1_x
              total = _SpkContract.add[U32 val](total, y2_v, "main.spk:19:7")
            end
            env.out.print(total.string())

        PONY
    end

    it "inlines a call on self, and leaves each on an Array a loop" do
      code, tree = inlined(BAG.sub("  def each_item", "  def size : USize\n    n : USize = 0\n    each_item do |x|\n      n += 1\n    end\n    n\n  end\n\n  def each_item") + <<-SPK)
        actor Main
          def self.new(env : Env)
            [1, 2].each do |n|
              n
            end
          end
        end
        SPK
      code.should eq(0), tree
      tree.should contain "(id y1_self)"
      tree.should contain "(id values)"
      tree.should_not contain "each_item"
    end

    it "refuses a yielding method that reaches itself" do
      code, out = inlined(<<-SPK)
        class Tree
          def walk
            walk do |x|
              yield x
            end
          end
        end

        actor Main
          def self.new(env : Env)
            Tree.new.walk do |x|
              x
            end
          end
        end
        SPK
      code.should eq 1
      out.should contain "`walk` reaches itself"
    end

    it "refuses a bare next where the block's value is used" do
      code, out = inlined(MAIN_MAP.sub("BODY", "next if x < 0\n      x"))
      code.should eq 1
      out.should contain "`next` needs a value here: `map` uses the block's value"
    end

    it "says break in a block whose yield value is used is not supported yet" do
      code, out = inlined(MAIN_MAP.sub("BODY", "break if x > 1\n      x"))
      code.should eq 1
      out.should contain "`break` in a block whose `yield` value is used is not supported yet"
      code, out = inlined(MAIN_MAP.sub("BODY", "break"))
      code.should eq 1
      out.should contain "`break` in a block whose `yield` value is used is not supported yet"
    end

    it "asks for the block's type where next gives a value to a used yield" do
      code, out = inlined(<<-SPK)
        class T
          def twice
            a = yield 1
            a + yield 2
          end
        end

        actor Main
          def self.new(env : Env)
            r = T.new.twice do |v|
              next v
            end
          end
        end
        SPK
      code.should eq 1
      out.should contain "`next` with a value needs `twice` to declare its block's type, as `&block : A -> T`"
    end

    it "asks for a return type where break or return gives a used call its value" do
      code, out = inlined(<<-SPK)
        class T
          def pick
            return 1 if yield 1
            2
          end
        end

        actor Main
          def self.new(env : Env)
            r = T.new.pick do |v|
              v > 0
            end
          end
        end
        SPK
      code.should eq 1
      out.should contain "`break` or `return` with a value, where the call's value is used, needs `pick` to declare its return type"
    end

    it "refuses next with a value outside a yielding method's block" do
      code, out = inlined(<<-SPK)
        actor Main
          def self.new(env : Env)
            x = 1
            next 5 if x > 0
          end
        end
        SPK
      code.should eq 1
      out.should contain "`next` takes a value only in a block passed to a yielding method"
    end

    it "gives a used yield the block's next value, with an unreachable else" do
      code, tree = inlined(MAIN_MAP.sub("BODY", "next 0 if x < 0\n      x"))
      code.should eq(0), tree
      tree.should contain "(id absurd)"
      tree.should contain "(. (reference (id _SpkContract)) (id absurd))"
    end

    it "gives a used call the value of return in the yielding method" do
      code, tree = inlined(<<-SPK)
        class Bag
          @items : Array(Int64)

          def self.new
            @items = [1_i64, -2_i64]
          end

          def find_item : Int64?
            @items.each do |x|
              return x if yield x
            end
            nil
          end
        end

        actor Main
          def self.new(env : Env)
            f = Bag.new.find_item { |v| v < 0 }
          end
        end
        SPK
      code.should eq(0), tree
      tree.should contain "(seq:scope (reference (id y1_out)))"
    end

    it "refuses a block with more parameters than yield passes" do
      code, out = inlined(BAG.sub("  def each_item", "  def pair_items\n    yield 1, 2\n  end\n\n  def each_item") + <<-SPK)
        actor Main
          def self.new(env : Env)
            Bag.new.pair_items do |v, w, z|
              v
            end
          end
        end
        SPK
      code.should eq 1
      out.should contain "the block takes 3 parameters, but `yield` passes 2"
    end

    it "reads a yielding method's constant from its own type, in any caller" do
      code, tree = inlined(<<-SPK)
        class D
          N = 3

          def each_n
            yield N
          end
        end

        class C
          N = 7

          def m(d : D) : Int32
            got = 0
            d.each_n { |x| got = x }
            got
          end
        end

        actor Main
          def self.new(env : Env)
          end
        end
        SPK
      code.should eq(0), tree
      tree.should contain "(call (. (reference (id SpkConstD)) (id const_n))"
      tree.should_not contain "(call (. (reference (id SpkConstC)) (id const_n))"
    end

    it "reports an error in the copy at the yielding method's line" do
      err = IO::Memory.new
      dir = File.tempname("inliner")
      Dir.mkdir_p(dir)
      begin
        File.write(File.join(dir, "main.spk"), BAG.sub("yield x", "yield x.nope") + "actor Main\n  def self.new(env : Env)\n    Bag.new.each_item do |v|\n      v\n    end\n  end\nend\n")
        Driver.check(dir, err).should eq 1
      ensure
        FileUtils.rm_rf(dir)
      end
      text = err.to_s
      text.should contain "main.spk:10:"
      text.should contain "in the copy inlined at"
    end
  else
    pending "inlines yield (ponyc not found)"
  end
end
