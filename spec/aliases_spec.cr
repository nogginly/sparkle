require "./spec_helper"

include Sparkle

describe "the prover on alias types and results" do
  it "reads through an alias, also one of an alias" do
    judges <<-SPK
      alias Count = Int64
      alias Found = {Count?, Bool}
      alias Names = Array(String)

      class Box(A)
        @v : A

        def self.new(v : A)
          @v = consume v
        end
      end

      class K
        @names : Names = [] of String

        def made(x : Count) : Found
          guarantees result[0] == nil || result[1] # proved
          {x, true}
        end

        def passed(x : Count) : Found
          guarantees result[0] == nil || result[1] # proved
          a = made(x)
          {a[0], true}
        end

        def lost(x : Found) : Count?
          guarantees result != nil # counterexample
          x[0]
        end

        def ref add(s : String)
          guarantees @names.size == old(@names.size) + 1 # proved
          modifies @names
          @names << s
        end

        def size : USize
          guarantees result == 0 # counterexample
          @names.size
        end
      end
      SPK
  end

  it "knows that the result of addc is not nil" do
    judges <<-SPK
      class K
        def sum(x : Int64, y : Int64) : {Int64?, Bool}
          guarantees (result[0] == nil) == !result[1] # proved
          v, over = x.addc(y)
          if over
            {nil, false}
          else
            {v, true}
          end
        end
      end
      SPK
  end

  it "knows that a case naming every member of an enum needs no else" do
    judges <<-SPK
      enum Op
        Add
        Sub
      end

      class K
        @op : Op = Op::Add

        def f(x : Int64) : {Int64?, Bool}
          guarantees result[0] != nil # proved
          case @op
          when Op::Add then {x, true}
          when Op::Sub then {0_i64, false}
          end
        end

        def g(x : Int64) : Int64?
          guarantees result != nil # counterexample
          case @op
          when Op::Add then x
          end
        end
      end
      SPK
  end

  it "takes an optional before || in a clause as a test" do
    judges <<-SPK
      class P
        @error : String? = nil
        @at : Int64 = 9

        def ref reset(n : Int64)
          expects n >= 0
          guarantees @error || @at <= n # proved
          modifies @at
          @at = 0
        end

        def ref stay(n : Int64)
          guarantees @error || @at <= n # counterexample
          modifies @at
          @at = 5
        end
      end
      SPK
  end
end
