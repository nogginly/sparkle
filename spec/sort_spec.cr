require "file_utils"
require "./spec_helper"

include Sparkle

private SORT_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

# Yields the path of a package whose one file, `main.spk`, holds `source`.
private def package(source : String, &)
  SORT_PONYC || pending!("ponyc not found")
  dir = File.tempname("sort")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), source)
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def output(source : String) : String
  package(source) do |dir|
    err = IO::Memory.new
    code, binary = Driver.build(dir, File.join(dir, "bin"), err)
    code.should eq(0), err.to_s
    said = IO::Memory.new
    Process.run(binary || raise("no binary"), output: said, error: err).success?.should be_true, err.to_s
    said.to_s
  end
end

describe "sorting in place" do
  it "agrees with `sort` and `sort_by` on arrays of every size to 200" do
    output(<<-'SPK').should eq "0 wrong\n"
      require "random"

      actor Main
        def self.new(env : Env)
          r = Rand.new(7)
          wrong = 0
          200.usize.times do |n|
            xs = [] of Int32
            n.times { |i| xs << (r.next % 50).i32 - 20 }
            ys = xs.clone
            ys.sort_in_place
            pairs = [] of {Int32, USize}
            xs.each_with_index { |x, i| pairs << {x, i} }
            sorted = pairs.sort_by { |pair| pair[0] }
            pairs.sort_by_in_place { |pair| pair[0] }
            same = ys.size == n && pairs.size == n
            xs.sort.each_with_index { |x, i| same = false if ys[i]? != x }
            sorted.each_with_index do |pair, i|
              other = pairs[i]! rescue {0, n}
              same = false if other[0] != pair[0] || other[1] != pair[1]
            end
            wrong += 1 unless same
          end
          env.out <~ print("#{wrong} wrong")
        end
      end
      SPK
  end

  it "sorts a field of objects, by a tuple too, and an `iso` array" do
    output(<<-'SPK').should eq "dcab abcd\n[7, 3, 1] [1, 3, 7]\n"
      class Card
        getter name : String
        getter rank : Int32

        def self.new(name : String, rank : Int32)
          @name = name
          @rank = rank
        end
      end

      class Deck
        @cards : Array(Card) = [Card.new("d", 0), Card.new("a", 1), Card.new("c", 0), Card.new("b", 1)]

        def names : String
          @cards.map { |card| card.name }.join("")
        end

        def ref sorted : String
          @cards.sort_by_in_place { |card| card.rank }
          first = names
          @cards.sort_by_in_place { |card| {-card.rank, card.name} }
          first + " " + names
        end
      end

      actor Main
        def self.new(env : Env)
          env.out <~ print(Deck.new.sorted)
          xs = recover iso do
            [3, 1, 7]
          end
          xs.sort_by_in_place { |x| -x }
          down = recover iso do
            [3, 1, 7]
          end
          down.sort_in_place
          first : val Array(Int32) = consume xs
          second : val Array(Int32) = consume down
          env.out <~ print("#{first} #{second}")
        end
      end
      SPK
  end

  it "passes on a failure of the block, with the array as it was" do
    output(<<-'SPK').should eq "failed [2, 0, 1, 5]\n"
      actor Main
        def self.new(env : Env)
          keys = [7, 2, 1]
          xs = [2, 0, 1, 5] of USize
          begin
            xs.sort_by_in_place { |x| keys[x]! }
            env.out <~ print("sorted #{xs}")
          rescue
            env.out <~ print("failed #{xs}")
          end
        end
      end
      SPK
  end

  it "leaves the prover nothing unproved, and the size known" do
    Process.find_executable("z3") || pending!("z3 not found")
    source = <<-SPK
      actor Main
        def self.new(env : Env)
          xs = [3, 1, 2]
          xs.sort_in_place
          xs.sort_by_in_place { |x| x % 3 }
          last = xs[2]! rescue unreachable
        end
      end
      SPK
    package(source) do |dir|
      said = IO::Memory.new
      Driver.prove(dir, said, IO::Memory.new)
      said.to_s.should contain "main.spk:6:26: unreachable: proved"
      said.to_s.should contain " 0 unproved"
    end
  end
end
