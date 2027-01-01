require "./spec_helper"

include Sparkle

describe "what the prover knows of another object's getter" do
  it "takes a field that only the constructor sets for the same value each time" do
    judges <<-SPK
      enum Colour
        Red
        Blue
      end

      class val Job
        getter name : String
        getter cost : UInt8
        getter quick : Bool
        getter colour : Colour = Colour::Red

        def val self.new(name : String, cost : UInt8, quick : Bool)
          @name = name
          @cost = cost
          @quick = quick
        end
      end

      primitive Jobs
        def find(jobs : box Array(Job), name : String) : Job?
          guarantees result.nil? || result.name == name # proved
          jobs.each do |job|
            return job if job.name == name
          end
          nil
        end

        def wrong(job : Job, other : Job) : Job
          guarantees result.name == job.name # counterexample
          other
        end

        def size(job : Job) : USize
          guarantees result == job.name.size # proved
          job.name.size
        end

        def first(jobs : Array(Job)) : String
          expects jobs.size > 0
          guarantees result == jobs[0]!.name # proved
          jobs[0]!.name rescue unreachable
        end

        def same(a : Job, b : Job) : Bool
          guarantees result == (a.quick == b.quick) # proved
          a.quick == b.quick
        end

        def cost(job : Job) : UInt16
          guarantees result <= 510 # proved
          job.cost.to_u16 + job.cost.to_u16
        end

        def red(job : Job) : Bool
          guarantees result == (job.colour == Colour::Red) # proved
          job.colour.red?
        end
      end
      SPK
  end

  it "takes the block's parameter for an element of the array" do
    judges <<-SPK
      class val Job
        getter name : String

        def val self.new(name : String)
          @name = name
        end
      end

      primitive Jobs
        def show(jobs : box Array(Job), name : String)
          jobs.each do |job|
            if job.name == name
              both(job.name, name) # proved
              both(job.name, "b") # counterexample
            end
          end
        end

        def both(a : String, b : String)
          expects a == b
        end
      end
      SPK
  end

  it "says nothing of a field that may change" do
    judges <<-SPK
      class Shelf
        @seen : USize = 0

        def ref look(tag : Early)
          @seen = tag.name.size
        end
      end

      class Early
        getter name : String = "a"

        def self.new(shelf : Shelf)
          shelf.look(self)
          @name = "bc"
        end
      end

      class Tag
        getter size : USize = 0
        property note : String = ""

        def ref grow
          @size += 1 if @size < 10
        end
      end

      primitive Tags
        def early(tag : Early) : USize
          guarantees result == tag.name.size # not covered
          tag.name.size
        end

        def grown(tag : Tag) : Bool
          guarantees tag.size == old(tag.size) # not covered
          tag.grow
          true
        end

        def noted(tag : Tag) : Bool
          guarantees tag.note == old(tag.note) # not covered
          tag.note = "b"
          true
        end
      end
      SPK
  end
end

describe "what the prover knows of `s + t`" do
  it "knows its size, and that it is the same for the same two" do
    judges <<-SPK
      primitive Text
        def both(a : String, b : String) : String
          guarantees result.size == a.size + b.size # proved
          guarantees result == a + b # proved
          a + b
        end

        def swapped(a : String, b : String) : String
          guarantees result == b + a # counterexample
          a + b
        end

        def empty(a : String, b : String) : String
          guarantees result.size > 0 # counterexample
          a + b
        end

        def line(a : String, words : Array(String)) : String
          guarantees result.size >= a.size + 2 # proved
          a + ": " + words.join(", ")
        end

        def longer(a : String, words : Array(String)) : String
          guarantees result.size > a.size # counterexample
          a + words.join(", ")
        end

        def pushed(a : String) : USize
          guarantees result == a.size + 1 # counterexample
          s : ref String = a + "b"
          s.push(99)
          s.size
        end
      end
      SPK
  end
end
