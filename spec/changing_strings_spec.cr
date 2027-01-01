require "./spec_helper"

include Sparkle

describe "what the prover knows of a string that can change" do
  it "knows nothing of a new string held where it can change" do
    judges <<-'SPK', run: %(Note.new.put("a"))
      class Note
        @text : ref String = String.new

        def self.new
        end

        def ref put(a : String) : USize
          guarantees result >= 1 # counterexample
          @text = "b#{a}"
          @text.clear
          @text.size
        end

        def ref local(a : String) : USize
          guarantees result >= 1 # counterexample
          s : ref String = "b#{a}"
          s.clear
          s.size
        end

        def ref later(a : String) : USize
          guarantees result >= 1 # counterexample
          s : ref String = String.new
          s = "b#{a}"
          s.clear
          s.size
        end

        def ref inferred(a : String) : USize
          guarantees result >= 1 # counterexample
          s = String.new
          s = "b#{a}"
          s.clear
          s.size
        end

        def ref optional(a : String) : USize
          guarantees result >= 1 # counterexample
          s : ref String? = "b#{a}"
          if s
            s.clear
            s.size
          else
            1
          end
        end

        def ref chosen(a : String, c : Bool) : USize
          guarantees result >= 1 # counterexample
          s : ref String = c ? "b#{a}" : "c#{a}"
          s.clear
          s.size
        end

        def ref passed(a : String) : USize
          guarantees false # counterexample
          Strings.grow("b#{a}")
          1
        end

        def ref kept(a : String) : USize
          guarantees result >= 1 # proved
          s : String = "b#{a}"
          t = s
          t.size
        end
      end

      primitive Strings
        def grow(s : ref String)
          guarantees s.size == old(s.size) + 1 # not covered
          s.push(99)
        end
      end
      SPK
  end
end
