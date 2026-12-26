require "file_utils"
require "./spec_helper"

# Runs the program made of `files`, by name, and returns its exit code and
# what it wrote to standard output and standard error.
private def run_files(files : Hash(String, String)) : {Int32, String, String}
  RULE_HOME || pending!("ponyc not found")
  dir = File.join(Dir.tempdir, "sparkle-inherited-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  begin
    files.each { |name, source| File.write(File.join(dir, name), source) }
    err = IO::Memory.new
    code, binary = Sparkle::Driver.build(dir, File.join(dir, "bin"), err)
    return {code, "", err.to_s.gsub("#{File.realpath(dir)}/", "").gsub("#{dir}/", "")} unless code == 0 && binary
    said = IO::Memory.new
    status = Process.run(binary, output: said, error: err)
    {status.exit_code, said.to_s, err.to_s}
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def run_main(types : String, body : String) : {Int32, String, String}
  run_files({"main.spk" => "#{types}\nactor Main\n  def self.new(env : Env)\n    #{body}\n  end\nend\n"})
end

describe Sparkle::Inherited do
  it "checks a clause of another file's trait in the type that includes it" do
    code, _, err = run_files({
      "shapes.spk" => <<-SPK,
        trait Base
          abstract def ref fill(xs : ref Array(USize), top : USize) : USize
            expects xs.all? { |x| x <= top }
            guarantees xs.size == old(xs.size), result <= top
        end

        trait Mid
          include Base
        end
        SPK
      "main.spk" => <<-SPK,
        require "./shapes"

        class Impl
          include Mid
          def ref fill(
            ys : ref Array(USize),
            limit : USize
          ) : USize
            limit + 1
          end
        end

        actor Main
          def self.new(env : Env)
            Impl.new.fill([3, 4] of USize, 9)
          end
        end
        SPK
    })
    code.should eq 1
    err.should eq "shapes.spk:4:41: contract failed in Impl.fill: guarantees result <= top\n"
  end

  it "replaces a taken expects by the method's own, and adds its guarantees" do
    types = <<-SPK
      trait T
        def f(n : U8) : U8
          expects n <= 10
          guarantees result == n
          n
        end
      end

      class C
        include T
        def f(n : U8) : U8
          expects n <= 20
          guarantees result <= 14
          n
        end
      end

      class D
        include T
      end
      SPK
    run_main(types, "C.new.f(14)").should eq({0, "", ""})
    run_main(types, "C.new.f(15)")[2].should eq "main.spk:13:16: contract failed in C.f: guarantees result <= 14\n"
    run_main(types, "C.new.f(21)")[2].should eq "main.spk:12:13: contract failed in C.f: expects n <= 20\n"
    run_main(types, "D.new.f(14)")[2].should eq "main.spk:3:13: contract failed in T.f: expects n <= 10\n"
  end

  it "checks nothing in a type that only fits the interface" do
    types = <<-SPK
      interface Loose
        abstract def f(n : U8) : U8
          expects n <= 10
      end

      class C
        def f(n : U8) : U8
          n
        end
      end
      SPK
    run_main(types, "C.new.f(200)").should eq({0, "", ""})
  end

  it "reports a clause's type error where it is written" do
    code, _, err = run_main(<<-SPK, "None")
      trait T
        abstract def f(n : U8) : U8
          expects n.nope > 1
      end

      class C
        include T
        def f(k : U8) : U8
          k
        end
      end
      SPK
    code.should_not eq 0
    err.should contain "main.spk:3:15: couldn't find 'nope' in 'UInt8'"
    err.should contain "in the clause that is taken over by the method at main.spk:8:7"
  end

  it "rejects a parameter named after a method that the clause calls" do
    code, _, err = run_main(<<-SPK, "None")
      trait T
        abstract def size : U8
        abstract def f(n : U8) : U8
          expects n < size
      end

      class C
        include T
        def size : U8
          3
        end
        def f(size : U8) : U8
          size
        end
      end
      SPK
    code.should_not eq 0
    err.should contain "the parameter `size` has the name of a method that a clause of `T.f` calls: give it another name"
  end
end
