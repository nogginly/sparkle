require "./spec_helper"

include Sparkle

describe "what the prover knows of an object that a method gives" do
  it "knows what the constructor set, where no method changes it" do
    judges <<-SPK
      class Answer
        getter value : Int64
        getter error : String?
        getter next_one : Answer?
        property note : String? = nil

        def self.new(value : Int64, error : String?, following : Answer?)
          @value = value
          @error = error
          @next_one = following
        end
      end

      class Twice
        getter a : USize = 1

        def self.new(n : USize, c : Bool)
          @a = n
          if c
            @a = 7
          end
        end
      end

      primitive P
        def good(n : Int64) : Answer
          guarantees result.error.nil? || result.value == 0 # proved
          return Answer.new(0, "bad", nil) if n < 0
          Answer.new(n, nil, nil)
        end

        def bad(n : Int64) : Answer
          guarantees result.error.nil? || result.value == 0 # counterexample
          Answer.new(n, n < 0 ? "bad" : nil, nil)
        end

        def swapped(n : Int64) : Answer
          guarantees !result.error.nil? # counterexample
          Answer.new(n, nil, nil)
        end

        def linked(x : Answer) : Answer
          guarantees result.next_one is x # proved
          guarantees result.value == x.value # proved
          guarantees result.error == x.error # proved
          guarantees !result.next_one.nil? # proved
          guarantees result.next_one.nil? # counterexample
          Answer.new(x.value, x.error, x)
        end

        def looped(n : USize) : Answer
          guarantees result.error.nil? # counterexample
          found = Answer.new(0, nil, nil)
          i : USize = 0
          while i < n
            found = Answer.new(1, "x", found)
            i += 1
          end
          found
        end

        def looped2(n : USize) : Answer
          guarantees result.error.nil? || result.value == 1 # proved
          found = Answer.new(0, nil, nil)
          i : USize = 0
          while i < n
            maintains found.error.nil? || found.value == 1 # proved
            found = Answer.new(1, "x", found)
            i += 1
          end
          found
        end

        def chosen(c : Bool) : Answer
          guarantees result.value == (c ? 1 : 2) # proved
          guarantees result.value == 1 # counterexample
          c ? Answer.new(1, nil, nil) : Answer.new(2, nil, nil)
        end

        def twice(n : USize, c : Bool) : Twice
          guarantees result.a == (c ? 7 : n) # proved
          guarantees result.a == n # counterexample
          Twice.new(n, c)
        end
      end
      SPK
  end

  it "takes what its type maintains of such fields as given" do
    judges <<-SPK
      class Kept
        maintains @a < @b

        getter a : USize
        getter b : USize

        def self.new(a : USize, b : USize)
          expects a < b
          @a = a
          @b = b
        end
      end

      primitive P
        def gap(k : Kept) : USize
          guarantees result > 0 # proved
          k.b - k.a # proved
        end

        def gap2(k : Kept) : Bool
          guarantees result # proved
          k.a < k.b
        end

        def gap3(k : Kept) : Bool
          guarantees k.a == 0 # counterexample
          true
        end
      end
      SPK
  end

  it "says nothing of a field that may change, or is shown too early" do
    judges <<-SPK
      class Answer
        getter value : Int64
        getter error : String?
        getter next_one : Answer?
        property note : String? = nil

        def self.new(value : Int64, error : String?, following : Answer?)
          @value = value
          @error = error
          @next_one = following
        end
      end

      class Shown
        getter ok : String? = nil

        def self.new(seer : Seer)
          seer.see(self)
          @ok = "x"
        end
      end

      class Seer
        def see(s : Shown) : Bool
          guarantees !s.ok.nil? # not covered
          !s.ok.nil?
        end
      end

      primitive P
        def note(x : Answer) : Answer
          guarantees result.note.nil? # not covered
          x.note = "n"
          x
        end
      end
      SPK
  end
end

describe "what the prover knows of `env.args`" do
  it "takes it for one array, whose size stays" do
    judges <<-SPK
      primitive P
        def count(env : Env) : USize
          guarantees result == env.args.size # proved
          guarantees result < 5 # counterexample
          i : USize = 0
          while i < env.args.size
            maintains i <= env.args.size # proved
            argument = env.args[i]! rescue unreachable # proved
            env.out <~ print(argument)
            i += 1
          end
          i
        end
      end
      SPK
  end
end
