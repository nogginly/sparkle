require "./spec_helper"

include Sparkle

private NARROWING_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

# Checks `body` as the statements of `Main.new`, after `extra` declarations.
private def check_main(body : String, extra : String = "") : {Int32, String}
  dir = File.tempname("narrowing")
  Dir.mkdir_p(dir)
  source = extra + "actor Main\n  def self.new(env : Env)\n" + body.lines(chomp: false).map { |line| "    #{line}" }.join + "  end\nend\n"
  File.write(File.join(dir, "main.spk"), source)
  err = IO::Memory.new
  {Driver.check(dir, err), err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

# Builds and runs `body` as the statements of `Main.new`.
private def run_main(body : String) : {Int32, String}
  dir = File.tempname("narrowing")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), "actor Main\n  def self.new(env : Env)\n" + body.lines(chomp: false).map { |line| "    #{line}" }.join + "  end\nend\n")
  err = IO::Memory.new
  code, binary = Driver.build(dir, File.join(dir, "bin"), err)
  return {code, err.to_s} unless code == 0
  stdout = IO::Memory.new
  status = Process.run(binary || raise("no binary"), output: stdout, error: err)
  {status.exit_code, status.success? ? stdout.to_s : err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Narrowing do
  if NARROWING_PONYC.nil?
    pending "narrows optionals (ponyc not found)"
  else
    it "rejects a condition that is neither a Bool nor an optional" do
      code, text = check_main("n : Int64 = 1\nif n\n  env.out <~ print(\"x\")\nend\n")
      code.should eq 1
      text.should contain "a condition needs a `Bool` or an optional, and `n` is `Int64`"
    end

    it "rejects a Bool? condition as ambiguous" do
      code, text = check_main("n : Bool? = true\nif n\n  env.out <~ print(\"x\")\nend\n")
      code.should eq 1
      text.should contain "a `Bool?` condition is ambiguous: compare it, as in `x == true`"
    end

    it "does not narrow a field tested with if @v" do
      code, text = check_main("env.out <~ print(\"\#{Box.new.get}\")\n", <<-SPK + "\n")
        class Box
          @v : Int64? = 3

          def get : Int64
            if @v
              @v + 1
            else
              0
            end
          end
        end
        SPK
      code.should eq 1
      text.should contain "couldn't find 'add' in 'Nil'"
    end

    it "ends narrowing when the narrowed local is assigned" do
      code, text = check_main("x : Int64? = 3\nif x\n  x = 10\n  env.out <~ print(\"\#{x + 1}\")\nend\n")
      code.should eq 1
      text.should contain "couldn't find 'add' in 'Nil'"
    end

    it "shows a narrowed name as written in an error" do
      code, text = check_main("x : Int64? = 3\nif x\n  x.no_such_method\nend\n")
      code.should eq 1
      text.should contain "x"
      text.should_not contain "spk_n"
    end

    it "narrows the rest of the block after a guard clause in block form" do
      code, text = run_main("x : Int64? = 3\nif x.nil?\n  env.out <~ print(\"none\")\n  return\nend\nenv.out <~ print(\"\#{x + 1}\")\n")
      code.should eq(0), text
      text.should eq "4\n"
    end

    it "accepts try with an & method argument" do
      code, text = run_main("x : Int64? = -5\nenv.out <~ print(\"\#{x.try(&.abs)}\")\n")
      code.should eq(0), text
      text.should eq "5\n"
    end
  end
end
