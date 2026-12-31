require "./spec_helper"

include Sparkle

describe "the first message to an actor" do
  it "finds it as its constructor left it" do
    judges <<-SPK
      actor Plain
        @n : Int64 = 0

        on zero
          expects @n == 0
          @n = 1
        end
      end

      actor Counter
        @n : Int64
        @xs : Array(Int64) = [] of Int64

        def self.new(n : Int64)
          @n = n + 1
          @xs << n
        end

        on at(k : Int64)
          expects @n == k
          @n = 0
        end

        on any
          @n = 9
        end

        def tag kick
          self <~ any
        end
      end

      class Uses
        def first
          p = Plain.new
          p <~ zero # proved
          p <~ zero # not covered
        end

        def with_a_value(k : Int64)
          expects k < 100
          c = Counter.new(k)
          c <~ at(k + 1) # proved
        end

        def with_another(k : Int64)
          expects k < 100
          c = Counter.new(k)
          c <~ at(k) # counterexample
        end

        def renamed
          p = Plain.new
          q = p
          q <~ zero # proved
          p <~ zero # not covered
        end

        def in_a_loop(n : USize)
          n.times do |i|
            p = Plain.new
            p <~ zero # proved
          end
        end

        def unnamed
          Plain.new <~ zero # proved
          Counter.new(4) <~ at(5) # proved
        end
      end
      SPK
  end

  it "is not known to be first once another may have come" do
    judges <<-SPK
      actor Plain
        @n : Int64 = 0

        on zero
          expects @n == 0
          @n = 1
        end
      end

      actor Counter
        @n : Int64
        @xs : Array(Int64) = [] of Int64

        def self.new(n : Int64)
          @n = n + 1
          @xs << n
        end

        on at(k : Int64)
          expects @n == k
          @n = 0
        end

        on any
          @n = 9
        end

        def tag kick
          self <~ any
        end
      end

      actor Other
        on take(g : Giver)
          g <~ zero
        end

        on poke(p : Plain)
          p <~ zero
        end
      end

      actor Giver
        @n : Int64 = 0

        def self.new(o : Other)
          o <~ take(self)
        end

        on zero
          expects @n == 0
          @n = 1
        end
      end

      class Keeper
        @p : Plain

        def self.new(p : Plain)
          @p = p
        end
      end

      class Uses
        def second
          c = Counter.new(1)
          c <~ any
          c <~ at(2) # not covered
        end

        def kicked
          c = Counter.new(1)
          c.kick
          c <~ at(2) # not covered
        end

        def shown(b : Bool, o : Other)
          p = Plain.new
          o <~ poke(p) if b
          p <~ zero # not covered
        end

        def many(n : USize)
          p = Plain.new
          n.times { |i| p <~ zero }
          p <~ zero # not covered
        end

        def kept
          p = Plain.new
          k = Keeper.new(p)
          p <~ zero # not covered
        end

        def listed
          ps = [Plain.new, Plain.new]
          if p = ps[0]?
            p <~ zero # not covered
          end
        end
      end
      SPK
  end

  it "is not the first when its constructor lets one be sent" do
    judges <<-SPK
      actor Plain
        @n : Int64 = 0

        on zero
          expects @n == 0
          @n = 1
        end
      end

      actor Ticker
        @n : Int64 = 0

        def self.new
          self <~ tick
        end

        on tick
          @n += 1
        end

        on zero
          expects @n == 0
        end
      end

      actor Hidden
        @n : Int64 = 0

        def self.new
          begin_
        end

        def begin_
          tick_later
        end

        def tick_later
          self <~ tick
        end

        on tick
          @n += 1
        end

        on zero
          expects @n == 0
        end
      end

      actor Giver
        @n : Int64 = 0

        def self.new(o : Other)
          o <~ take(self)
        end

        on zero
          expects @n == 0
          @n = 1
        end
      end

      actor Other
        on take(g : Giver)
          g <~ zero
        end

        on poke(p : Plain)
          p <~ zero
        end
      end

      class Uses
        def met_before
          Ticker.new <~ zero # not covered
          t = Ticker.new
          t <~ zero # not covered
          h = Hidden.new
          h <~ zero # not covered
          g = Giver.new(Other.new)
          g <~ zero # not covered
        end
      end
      SPK
  end

  it "tells its sender nothing of what the constructor checks" do
    judges <<-SPK
      actor Stops
        @n : Int64 = 0

        def self.new(n : Int64)
          unreachable if n > 5
          @n = n
        end

        on small
          expects @n <= 5
        end
      end

      class Uses
        def not_yet_run(n : Int64) : Int64
          guarantees result <= 5 # counterexample
          s = Stops.new(n)
          s <~ small # proved
          n
        end
      end
      SPK
  end
end
