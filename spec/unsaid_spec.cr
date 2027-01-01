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
      "15:16: guarantees @error == \"\": counterexample",
      "25:16: guarantees result <= words.size: counterexample, when count = 2, words.size = 1; the block at 27:5 may change `count`, and no `maintains` there names it",
      "28:7: overflow: counterexample, when count = 18446744073709551615",
    ]
  end
end
