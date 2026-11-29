require "./spec_helper"

include Sparkle

private PRINTING_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

private def main_source(body : String, extra : String = "") : String
  extra + "actor Main\n  def self.new(env : Env)\n" + body.lines(chomp: false).map { |line| "    #{line}" }.join + "  end\nend\n"
end

# Builds and runs `body` as the statements of `Main.new`, after `extra` declarations.
private def run_main(body : String, extra : String = "") : {Int32, String}
  dir = File.tempname("printing")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), main_source(body, extra))
  err = IO::Memory.new
  code, binary = Driver.build(dir, File.join(dir, "bin"), err)
  return {code, err.to_s} unless code == 0
  stdout = IO::Memory.new
  status = Process.run(binary || raise("no binary"), output: stdout, error: err)
  {status.exit_code, status.success? ? stdout.to_s : err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

private def prints(body : String, expected : String, extra : String = "") : Nil
  code, output = run_main(body, extra)
  code.should eq(0), output
  output.should eq expected
end

describe "printing collections" do
  if PRINTING_PONYC.nil?
    pending "prints collections (ponyc not found)"
  else
    it "prints an array of integers" do
      prints("xs = [1, 2]\nenv.out <~ print(\"\#{xs}\")\n", "[1, 2]\n")
    end

    it "prints an array of strings quoted" do
      prints("xs = [\"a\", \"b\"]\nenv.out <~ print(\"\#{xs}\")\n", "[\"a\", \"b\"]\n")
    end

    it "prints an array of optionals" do
      prints("xs : Array(Int32?) = [1, nil]\nenv.out <~ print(\"\#{xs}\")\n", "[1, nil]\n")
    end

    it "prints a nested array" do
      prints("xs : Array(Array(Int32)) = [[1], [2, 3]]\nenv.out <~ print(\"\#{xs}\")\n", "[[1], [2, 3]]\n")
    end

    it "prints a one-key hash" do
      prints("h = {\"a\" => 1}\nenv.out <~ print(\"\#{h}\")\n", "{\"a\" => 1}\n")
    end

    it "prints a tuple" do
      prints("t = {1, \"x\"}\nenv.out <~ print(\"\#{t}\")\n", "{1, \"x\"}\n")
    end

    it "prints an empty array and an empty hash" do
      prints("e = [] of Int32\neh = {} of String => Int32\nenv.out <~ print(\"\#{e} \#{eh}\")\n", "[] {}\n")
    end

    it "prints through string" do
      prints("xs = [1, 2]\nenv.out <~ print(xs.string)\n", "[1, 2]\n")
    end

    it "prints a nil optional array as nil" do
      prints("o : Array(String)? = nil\nenv.out <~ print(\"\#{o}\")\n", "nil\n")
    end

    it "evaluates an array returned by a call once" do
      extra = "class Box\n  def make(env : Env) : Array(Int32)\n    env.out <~ print(\"made\")\n    [1, 2]\n  end\nend\n"
      prints("b = Box.new\nenv.out <~ print(\"\#{b.make(env)}\")\n", "made\n[1, 2]\n", extra)
    end
  end
end
