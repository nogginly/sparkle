require "./spec_helper"

include Sparkle

describe "what the prover knows of a `case` on an enum" do
  it "reads `.red?` as the member, and has no other way out where all are named" do
    judges <<-SPK
      enum Colour
        Red
        Green
        Blue
      end

      primitive Q
        def all(c : Colour) : Int64
          guarantees result >= 1 # proved
          case c
          in .red?   then 1
          in .green? then 2
          in .blue?  then 3
          end
        end

        def which(c : Colour) : Int64
          guarantees !c.green? || result == 2 # proved
          guarantees !c.blue? || result == 2 # counterexample
          case c
          in .red?   then 1
          in .green? then 2
          in .blue?  then 3
          end
        end

        def most(c : Colour) : Int64
          guarantees result >= 1 # counterexample
          guarantees !c.red? || result == 1 # proved
          case c
          when .red?   then 1
          when .green? then 2
          else 0
          end
        end

        def every(c : Colour) : Int64
          guarantees result >= 1 # proved
          case c
          when .red?           then 1
          when .green?, .blue? then 2
          end
        end

        def maybe(c : Colour?) : Int64
          guarantees result >= 1 # counterexample
          guarantees c.nil? || result >= 1 # proved
          guarantees !c.nil? || result == 0 # proved
          case c
          when .red?           then 1
          when .green?, .blue? then 2
          else 0
          end
        end

        def union(x : Int64 | Bool) : Int64
          guarantees result >= 1 # proved
          guarantees result == 1 # counterexample
          case x
          in n : Int64 then 1
          in b : Bool then 2
          end
        end

        def refs(c : Colour) : Int64
          guarantees result >= 1 # proved
          case c
          in Colour::Red   then 1
          in Colour::Green then 2
          in Colour::Blue  then 3
          end
        end
      end
      SPK
  end
end

describe "what the prover keeps over a method of a string" do
  it "keeps the fields when the arguments are strings or converted numbers" do
    judges <<-'SPK'
      class Page
        @text : String
        @at : USize = 0
        @error : String = ""

        def self.new(text : String)
          @text = text
        end

        def ref place(word : String)
          guarantees @error == old(@error) # proved
          modifies @at, @error
          k = @at.to_isize
          @text.substring(@at.to_isize, k)
          @text.contains(word)
        end

        def ref helped
          guarantees @error == old(@error) || @error != "" # proved
          modifies @error
          _fail(_what)
        end

        def _what : String
          "unexpected #{@text.substring(@at.to_isize, (@at + 1).to_isize)}"
        end

        def ref _fail(detail : String)
          guarantees @error == old(@error) || @error != "" # proved
          modifies @error
          @error = "error: #{detail}" if @error.empty?
        end
      end
      SPK
  end
end
