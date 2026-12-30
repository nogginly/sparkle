require "./spec_helper"

private def wraps(source : String) : Array(String)
  Sparkle::Audit.wrapping("dir/main.spk", Sparkle::Parser.parse(source)).map do |op|
    "#{op.file}:#{op.line}:#{op.col}: #{op.op}"
  end
end

describe Sparkle::Audit do
  it "lists the wrapping operators, their assignments and Pony's conversions" do
    wraps(<<-SPK).should eq ["main.spk:3:9: &*", "main.spk:4:5: &+=", "main.spk:5:5: &-", "main.spk:5:10: .u8"]
      class C
        def m(x : U32, n : I64) : U8
          h = x &* 3
          h &+= 1
          h &- n.u8
        end
      end
      SPK
  end

  it "leaves out the loop that checks a `modifies` clause" do
    wraps(<<-SPK).should be_empty
      class C
        @names : Array(String) = [] of String
        @counts : Array(U32) = [] of U32

        def ref add(name : String)
          modifies @names

          @names << name
        end
      end
      SPK
  end

  it "leaves out checked arithmetic, Crystal's conversions and calls with arguments" do
    wraps(<<-SPK).should be_empty
      class C
        def m(x : I32) : U8
          y = x + 1
          z = y.to_u8
          u8(z)
          z.u8(1)
          true && false
          z
        end
      end
      SPK
  end

  it "reads contracts, loop and block clauses, field defaults and constants" do
    wraps(<<-SPK).should eq ["main.spk:2:7: &+", "main.spk:3:13: &*", "main.spk:4:13: .u8", "main.spk:7:13: &-", "main.spk:9:17: &+", "main.spk:12:17: .i32"]
      class C
        K = 1 &+ 2
        maintains @n &* 2 >= 0
        @n : U8 = 300.u8

        def ref m(xs : Array(I32))
          expects @n &- 1 > 0
          while @n > 0
            maintains @n &+ 1 > 0
          end
          xs.each do |x|
            maintains @n.i32 >= 0
          end
        end
      end
      SPK
  end

  it "lists a yielding method's operation once, where it is written" do
    wraps(<<-SPK).should eq ["main.spk:3:11: &+"]
      class C
        def twice
          yield 1 &+ 1
        end

        def m
          twice { |x| x }
          twice { |x| x }
        end
      end
      SPK
  end
end
