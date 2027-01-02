require "file_utils"
require "./spec_helper"
require "../src/sparkle/driver"

include Sparkle

# The lines of `prove`'s report on `source` that have a counterexample, each
# from its line number on.
private def failures(source : String) : Array(String)
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.tempname("unsaid")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "p.spk")
    File.write(path, "#{source}\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
    output, err = IO::Memory.new, IO::Memory.new
    Driver.prove(path, output, err)
    err.to_s.should eq ""
    output.to_s.lines.select(&.includes?(": counterexample")).map(&.lchop("p.spk:"))
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "a clause that fails after a loop" do
  it "names the loop that changes what it rests on and does not say how" do
    failures(<<-SPK).should eq [
      class Reader
        getter error : String = ""
        @at : USize = 0

        def ref silent
          guarantees @error == old(@error) || @error != ""
          modifies @at, @error
          while @at < 10
            @error = "late" if @at == 9
            @at += 1
          end
        end

        def ref says
          guarantees @error == ""
          modifies @at, @error
          while @at < 10
            maintains error.size <= 4
            @error = "late" if @at == 9
            @at += 1
          end
        end

        def ref block(words : Array(String)) : USize
          guarantees result <= words.size
          count : USize = 0
          words.each do |word|
            count += 1 if word == "a"
          end
          count
        end
      end
      SPK
      "6:16: guarantees @error == old(@error) || @error != \"\": counterexample; the loop at 8:5 may change `@error`, and no `maintains` there names it",
      "15:16: guarantees @error == \"\": counterexample; the loop at 17:5 may change `@error`, and all it maintains of it is `error.size <= 4`",
      "25:16: guarantees result <= words.size: counterexample, when count = 2, words.size = 1; the block at 27:5 may change `count`, and no `maintains` there names it",
      "28:7: overflow: counterexample, when count = 18446744073709551615",
    ]
  end

  it "shows what the loop says of it, where that is too little" do
    failures(<<-SPK).should eq [
      class Cursor
        @at : USize = 0

        def ref skip(text : String)
          expects @at <= text.size
          guarantees @at >= old(@at)
          modifies @at
          while @at < text.size
            maintains @at <= text.size
            break if text[@at]? != 32
            @at += 1
          end
        end

        def ref over(text : String)
          modifies @at
          while @at < text.size
            maintains @at <= 3
            @at += 1
          end
        end
      end
      SPK
      "6:16: guarantees @at >= old(@at): counterexample, when @at = 1, @at in the loop = 0; the loop at 8:5 may change `@at`, and all it maintains of it is `@at <= text.size`",
      "18:17: maintains @at <= 3 on entry to the loop at 17:5: counterexample, when @at = 4",
      "18:17: maintains @at <= 3 after a pass of the loop at 17:5: counterexample, when @at in the loop = 3",
    ]
  end

  it "leaves the loop of another method to that method's lines" do
    failures(<<-SPK).should eq [
      class Answer
        getter value : USize

        def self.new(value : USize)
          @value = value
        end
      end

      class Reader
        @at : USize = 0

        def ref outer : Answer
          guarantees @at >= old(@at)
          modifies @at
          inner
        end

        def ref inner : Answer
          guarantees @at <= 9
          modifies @at
          @at = 0
          while @at < 5
            @at += 1
          end
          Answer.new(@at)
        end
      end
      SPK
      "13:16: guarantees @at >= old(@at): counterexample, when @at = 6",
      "19:16: guarantees @at <= 9: counterexample, when @at in the loop = 10; the loop at 22:5 may change `@at`, and no `maintains` there names it",
    ]
  end
end
