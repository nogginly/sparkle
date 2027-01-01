require "./spec_helper"

include Sparkle

describe "what the prover knows of calls that read an array" do
  it "knows the size of what they make, and where an index lies" do
    judges <<-SPK
      class Names
        @xs : Array(String) = ["b", "a"]

        def sorted : Array(String)
          guarantees result.size == @xs.size # proved
          @xs.sort
        end

        def sorted_wrong : String?
          guarantees result == @xs.first? # counterexample
          @xs.sort.first?
        end

        def backwards : Array(String)
          guarantees result.size == @xs.size # proved
          @xs.reverse
        end

        def sizes : Array(USize)
          guarantees result.size == @xs.size # proved
          @xs.map { |x| x.size }
        end

        def by_size : Array(String)
          guarantees result.size == @xs.size # proved
          @xs.sort_by { |x| x.size }
        end

        def short : Array(String)
          guarantees result.size <= @xs.size # proved
          @xs.select { |x| x.size < 3 }
        end

        def short_wrong : Array(String)
          guarantees result.size == @xs.size # counterexample
          @xs.select { |x| x.size < 3 }
        end

        def place(x : String) : USize?
          guarantees result.nil? || result < @xs.size # proved
          @xs.index(x)
        end

        def place_wrong(x : String) : USize?
          guarantees result.nil? || result < 2 # counterexample
          @xs.index(x)
        end

        def part(from : USize, to : USize) : Array(String)
          expects from <= to, to <= @xs.size
          guarantees result.size == to - from # proved
          @xs.slice(from, to)
        end

        def part_wrong(from : USize, to : USize) : Array(String)
          expects from <= to
          guarantees result.size == to - from # counterexample
          @xs.slice(from, to)
        end
      end
      SPK
  end

  it "claims no size when the block changes the array, or leaves with `break`" do
    judges <<-SPK
      class Numbers
        @xs : Array(Int32) = [3, 1, 2]

        def ref drop
          @xs.pop?
        end

        def ref shrinks : Array(Int32)
          guarantees result.size == old(@xs.size) # counterexample
          @xs.map { |x| @xs.pop! rescue 0; x }
        end

        def ref calls : Array(Int32)
          guarantees result.size == old(@xs.size) # counterexample
          @xs.map { |x| drop; x }
        end

        def leaves : Array(Int32)
          guarantees result.size == @xs.size # counterexample
          @xs.map { |x| x > 1 ? x : (break [] of Int32) }
        end
      end
      SPK
  end

  it "keeps what it knew of other arrays, in a loop too" do
    judges <<-SPK
      class Pair
        maintains @a.size == @b.size

        @a : Array(String) = ["a"]
        @b : Array(String) = ["b"]

        def text(words : box Array(String), ns : box Array(Int32)) : String
          guarantees @a.size == old(@a.size) # proved
          out = ""
          2.times do
            out = words.join(",") + ns.join(",") + words.sort.join("")
            out = "" if words.index("a").nil? || ns.sum == 0
          end
          out
        end

        def ref changes(words : ref Array(String))
          guarantees words.size == old(words.size) # counterexample
          words << words.join(",")
        end
      end
      SPK
  end

  it "knows that a string with an interpolation has the bytes around it" do
    judges <<-'SPK'
      primitive Label
        def short(n : Int32) : String
          guarantees result.size >= 3 # proved
          "#{n}ab\n"
        end

        def longer(n : Int32) : String
          guarantees result.size >= 4 # counterexample
          "#{n}ab\n"
        end
      end
      SPK
  end
end
