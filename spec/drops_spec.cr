require "file_utils"
require "./spec_helper"

# Builds `source` with `--prove` as a one-file package whose `Main` runs
# `call`; returns the exit code, what the build said, the binary's bytes
# and the report. Pending when ponyc or z3 is not found.
private def build_proved(source : String, call : String = "None") : {Int32, String, String, String}
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.join(Dir.tempdir, "sparkle-drops-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), source + "\nactor Main\n  def self.new(env : Env)\n    #{call}\n  end\nend\n")
    err = IO::Memory.new
    code, binary = Sparkle::Driver.build(dir, File.join(dir, "bin"), err, prove: true)
    bytes = binary && File.exists?(binary) ? File.read(binary) : ""
    report = binary && File.exists?("#{binary}.prove.txt") ? File.read("#{binary}.prove.txt") : ""
    {code, err.to_s, bytes, report}
  ensure
    FileUtils.rm_rf(dir)
  end
end

describe "sparkle build --prove" do
  it "drops a proved check, and says so" do
    code, said, binary, report = build_proved(<<-SPK, "C.new.sum_to(10)")
      class C
        def sum_to(n : USize) : USize
          total : USize = 0
          i : USize = 0
          while i < n
            total &+= i
            i += 1
          end
          total
        end
      end
      SPK
    code.should eq 0
    said.should match /^sparkle: dropped 1 of 1 checks \(see .*\.prove\.txt\)$/
    report.should contain "main.spk:7:7: overflow: proved"
    binary.should_not contain "main.spk:7:7"
  end

  it "keeps a check with a counterexample" do
    code, said, binary, _ = build_proved(<<-SPK, "C.new.bump(1)")
      class C
        def bump(n : U8) : U8
          n + 1
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 0 of 1 checks"
    binary.should contain "main.spk:3:5"
  end

  it "keeps a check whose proof reads an array's size" do
    code, said, _, report = build_proved(<<-SPK)
      class C
        @items : Array(USize) = [] of USize

        def count : USize
          i : USize = 0
          while i < @items.size
            i += 1
          end
          i
        end
      end
      SPK
    code.should eq 0
    report.should contain "main.spk:7:7: overflow: proved"
    said.should contain "dropped 0 of 1 checks"
  end

  it "keeps the checks of a method the prover did not walk to the end" do
    code, said, _, report = build_proved(<<-SPK)
      class C
        def f(x : Float64, n : U8) : U8
          y = x.to_u8
          if n < 10
            n + 1
          else
            n
          end
        end
      end
      SPK
    code.should eq 0
    report.should contain "not covered"
    said.should contain "dropped 0 of 2 checks"
  end

  it "drops a proved check in a yielding method's copy" do
    code, said, binary, _ = build_proved(<<-SPK, "C.new.total")
      class C
        def upto(n : U8)
          i : U8 = 0
          while i < n
            yield i
            i += 1
          end
        end

        def total : U8
          s : U8 = 0
          upto(5) { |i| s &+= i }
          s
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 1 of 1 checks"
    binary.should_not contain "main.spk:12:"
  end

  it "drops both checks that share a position only when both are proved" do
    code, said, _, _ = build_proved(<<-SPK)
      class C
        def f(a : U8, b : U8) : U8
          expects a < 10, b < 10
          a + b + 1
        end

        def g(a : U8, b : U8) : U8
          expects a < 10
          a + b + 1
        end
      end
      SPK
    code.should eq 0
    said.should contain "dropped 2 of 4 checks"
  end
end
