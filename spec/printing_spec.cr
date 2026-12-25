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

    it "prints floats with the digits that tell them apart" do
      prints(<<-'SPK', "502579.5 1060825464.0 1.0 0.1 0.3333333333333333\n0.1 1.0e+16 0.0001 1.0e-5 5.0e-324 1.7976931348623157e+308\n-0.0 Infinity -Infinity NaN -2.5\n1.5 nil 3.25 [1.0, 2.5] {\"a\" => 1.0} {1, 0.5}\n")
        a = 502579.5
        env.out <~ print("#{a} #{1060825464.0} #{1.0} #{0.1} #{1.0 / 3.0}")
        f : Float32 = 0.1
        env.out <~ print("#{f} #{1.0e16} #{0.0001} #{0.00001} #{5.0e-324} #{1.7976931348623157e308}")
        env.out <~ print("#{-0.0} #{1.0 / 0.0} #{-1.0 / 0.0} #{0.0 / 0.0} #{(-2.5).string}")
        none : Float64? = nil
        some : Float64? = 3.25
        xs = [1.0, 2.5] of Float64
        h = {"a" => 1.0}
        t : {Int32, Float64} = {1, 0.5}
        env.out <~ print("#{1.5.string} #{none} #{some} #{xs} #{h} #{t}")
        SPK
    end

    it "takes a block's interpolated string as a String" do
      prints("xs = [1, 2] of Int32\nenv.out <~ print(xs.map { |x| \"<\#{x}>\" }.join(\",\"))\n", "<1>,<2>\n")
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

    it "prints collection fields read in a method that only reads the object" do
      extra = <<-'SPK' + "\n"
        class Holder
          @xs : Array(Int64) = [1]
          @h : Hash(String, Int32) = {"a" => 1}
          @t : {Int32, String} = {1, "a"}
          @o : Array(Int32)? = nil
          def show : String
            "#{@xs} #{@h} #{@t} #{@o}"
          end
        end
        SPK
      prints("env.out <~ print(Holder.new.show)\n", "[1] {\"a\" => 1} {1, \"a\"} nil\n", extra)
    end

    it "prints a value whose type is written as an alias or a Hash" do
      extra = "alias Names = Array(String)\nalias Pair = {Int32, Int32}\n"
      prints(<<-'SPK' + "\n", "[\"a\"] {1, 2} {\"a\" => 1} [{\"b\" => 2}]\n", extra)
        names : Names = ["a"]
        pair : Pair = {1, 2}
        h : Hash(String, Int64) = {"a" => 1}
        hs : Array(Hash(String, UInt8)) = [{"b" => 2}]
        env.out <~ print("#{names} #{pair} #{h} #{hs}")
        SPK
    end

    it "prints a hash whose values are arrays" do
      prints("h = {\"a\" => [1_i64]}\ng = h\nenv.out <~ print(\"\#{h} \#{g}\")\n", "{\"a\" => [1]} {\"a\" => [1]}\n")
    end

    it "gives literals inside another literal the types they would have alone" do
      prints(<<-'SPK' + "\n", "[[1], [2]] [[1.0, 2.5], [3.0, -4.0]] {[1], \"a\"} {\"a\" => [[1]]} [{1, \"a\"}, {2, \"b\"}] [{\"a\" => 1}] 1\n")
        a = [[1], [2]]
        b = [[1, 2.5], [3, -4]]
        c = {[1], "a"}
        d = {"a" => [[1]]}
        e = [{1, "a"}, {2, "b"}]
        f = [{"a" => 1}]
        n : Int32 = a[0]![0]! rescue 0
        env.out <~ print("#{a} #{b} #{c} #{d} #{e} #{f} #{n}")
        SPK
    end
  end
end
