require "./spec_helper"

PONYC = Sparkle::Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

private def build_and_run(path : String) : {Int32, String, String}
  err = IO::Memory.new
  Dir.cd(ROOT) do
    code, binary = Sparkle::Driver.build(path, File.join(".sparkle", "bin"), err)
    return {code, "", err.to_s} unless code == 0
    stdout = IO::Memory.new
    status = Process.run(File.expand_path(binary || raise "build produced no binary"), output: stdout, error: err)
    {status.exit_code, stdout.to_s, err.to_s}
  end
end

# Builds `source` as a one-file package and runs it.
private def run_source(source : String, release : Bool = false) : {Int32, String, String}
  dir = File.join(Dir.tempdir, "sparkle-e2e-#{Process.pid}-#{source.hash}")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), source)
    err = IO::Memory.new
    code, binary = Sparkle::Driver.build(dir, File.join(dir, "bin"), err, release: release)
    return {code, "", err.to_s} unless code == 0
    stdout = IO::Memory.new
    status = Process.run(binary || raise("no binary"), output: stdout, error: err)
    {status.exit_code, stdout.to_s, err.to_s}
  ensure
    FileUtils.rm_rf(dir)
  end
end

private CONTRACTED = <<-SPK
  class Counter
    @n : Int32 = 0

    def ref add(by : Int32) : Int32
      expects by > 0
      guarantees result == 99

      @n += by
      @n
    end
  end

  actor Main
    def self.new(env : Env)
      c = Counter.new
      c.add(ARG)
    end
  end
  SPK

private def golden(path : String, actual : String) : Nil
  File.write(path, actual) if ENV["UPDATE_GOLDEN"]? == "1"
  actual.should eq File.read(path)
end

describe "end to end" do
  examples = Dir.glob(File.join(ROOT, "examples", "*", "main.spk")).sort
  if PONYC.nil?
    examples.each do |spk|
      pending "runs examples/#{File.basename(File.dirname(spk))} (ponyc not found)"
    end
    Dir.glob(File.join(ROOT, "bench", "savina", "*", "main.spk")).sort.each do |spk|
      pending "runs bench/savina/#{File.basename(File.dirname(spk))} (ponyc not found)"
    end
    pending "runs spike/tcp_echo (ponyc not found)"
    pending "reports errors at the Sparkle line (ponyc not found)"
  else
    examples.each do |spk|
      dir = File.dirname(spk)
      it "runs examples/#{File.basename(dir)}" do
        relative = File.join("examples", File.basename(dir), "main.spk")
        code, stdout, err = build_and_run(relative)
        code.should eq(0), err
        stdout.should eq File.read(File.join(dir, "expected.out"))

        tree_err = IO::Memory.new
        tree_code, tree = Dir.cd(ROOT) { Sparkle::Driver.tree_text(relative, tree_err) }
        tree_code.should eq(0), tree_err.to_s
        golden(File.join(dir, "expected.ast"), tree || "")
      end
    end

    (examples + Dir.glob(File.join(ROOT, "bench", "savina", "*", "main.spk")).sort).each do |spk|
      relative = Path[spk].relative_to(ROOT).to_s
      # Through `bin/sparkle`, as every build in this process keeps memory.
      it "runs #{File.dirname(relative)} the same with --prove" do
        Process.find_executable("z3") || pending!("z3 not found")
        stdout = IO::Memory.new
        err = IO::Memory.new
        status = Process.run(File.join(ROOT, "bin", "sparkle"), ["run", relative, "--prove"], output: stdout, error: err, chdir: ROOT)
        status.exit_code.should eq(0), err.to_s
        err.to_s.should contain "sparkle: dropped "
        stdout.to_s.should eq File.read(File.join(File.dirname(spk), "expected.out"))
      end
    end

    Dir.glob(File.join(ROOT, "bench", "savina", "*", "main.spk")).sort.each do |spk|
      dir = File.dirname(spk)
      it "runs bench/savina/#{File.basename(dir)}" do
        code, stdout, err = build_and_run(File.join("bench", "savina", File.basename(dir), "main.spk"))
        code.should eq(0), err
        stdout.should eq File.read(File.join(dir, "expected.out"))
      end
    end

    it "runs spike/tcp_echo, choosing the OpenSSL flag itself" do
      begin
        code, stdout, err = build_and_run(File.join("spike", "tcp_echo", "main.spk"))
      ensure
        Sparkle::Ponyc.defines = [] of String
      end
      code.should eq(0), err
      stdout.should eq File.read(File.join(ROOT, "spike", "tcp_echo", "expected.out"))
    end

    it "builds an example with optimised code when asked" do
      err = IO::Memory.new
      code, binary = Dir.cd(ROOT) { Sparkle::Driver.build("examples/ring/main.spk", File.join(".sparkle", "release"), err, release: true) }
      code.should eq(0), err.to_s
      stdout = IO::Memory.new
      Process.run(File.join(ROOT, binary || raise("no binary")), output: stdout).success?.should be_true
      stdout.to_s.should eq File.read(File.join(ROOT, "examples", "ring", "expected.out"))
    end

    it "checks an example without generating code" do
      Dir.cd(ROOT) { Sparkle::Driver.check("examples/ring/main.spk", IO::Memory.new) }.should eq 0
    end

    it "lists an example's wrapping operations after a check that passes" do
      listing = IO::Memory.new
      Dir.cd(ROOT) { Sparkle::Driver.check("examples/arithmetic", IO::Memory.new, wrapping: true, output: listing) }.should eq 0
      listing.to_s.should eq <<-TXT
        main.spk:38:15: wraps: &+
        main.spk:39:15: wraps: &*
        main.spk:41:13: wraps: &-
        main.spk:45:5: wraps: &+=
        main.spk:51:11: wraps: &*
        main.spk:51:16: wraps: .u32
        main.spk:66:25: wraps: .u8
        7 wrapping

        TXT
    end

    it "lists nothing when the check fails" do
      fixture = Dir.glob(File.join(ROOT, "spec", "fixtures", "*", "main.spk")).sort.first
      listing = IO::Memory.new
      Dir.cd(ROOT) { Sparkle::Driver.check(fixture, IO::Memory.new, wrapping: true, output: listing) }.should eq 1
      listing.to_s.should be_empty
    end

    Dir.glob(File.join(ROOT, "spec", "fixtures", "*", "main.spk")).sort.each do |spk|
      fixture = Path[spk].relative_to(ROOT).to_s
      it "reports the same errors for #{fixture} from check as from build" do
        built = IO::Memory.new
        checked = IO::Memory.new
        Dir.cd(ROOT) { Sparkle::Driver.build(fixture, File.join(".sparkle", "bin"), built) }
        Dir.cd(ROOT) { Sparkle::Driver.check(fixture, checked) }.should eq 1
        checked.to_s.should eq built.to_s
      end
    end

    it "reports errors at the Sparkle line" do
      err = IO::Memory.new
      code = Dir.cd(ROOT) { Sparkle::Driver.build("spec/fixtures/undefined_name/main.spk", File.join(".sparkle", "bin"), err)[0] }
      code.should_not eq 0
      text = err.to_s
      text.should contain "spec/fixtures/undefined_name/main.spk:4:"
      text.should contain "    env.out <~ print(missing_name)"
    end

    it "checks arithmetic and conversions in a program whose types are named T, S and D" do
      code, out, err = run_source(<<-'SPK')
        class T
        end

        class S
        end

        class D
          def add(x : U8, y : I32) : U8
            x + y.to_u8
          end

          def neg(x : I32) : I32
            -x
          end

          def whole(f : Float64) : U8
            f.to_u8
          end
        end

        actor Main
          def self.new(env : Env)
            env.out <~ print("#{D.new.add(1, 2)} #{D.new.neg(3)} #{D.new.whole(4.5)}")
          end
        end
        SPK
      err.should eq ""
      code.should eq 0
      out.should eq "3 -3 4\n"
    end

    it "stops at a failed contract, naming the clause and its place" do
      code, _, err = run_source(CONTRACTED.sub("ARG", "0"))
      code.should eq 1
      err.should eq "main.spk:5:13: contract failed in Counter.add: expects by > 0\n"
      code, _, err = run_source(CONTRACTED.sub("ARG", "1"))
      code.should eq 1
      err.should eq "main.spk:6:16: contract failed in Counter.add: guarantees result == 99\n"
    end

    it "checks a loop's maintains on entry and before each later test, in debug builds only" do
      source = <<-SPK
        actor Main
          def self.new(env : Env)
            i = START
            while i < 3
              maintains i <= 2
              i += 1
            end
            env.out <~ print(i.string)
          end
        end
        SPK
      code, _, err = run_source(source.sub("START", "5"))
      code.should eq 1
      err.should eq "main.spk:5:17: contract failed in Main.new: maintains i <= 2\n"
      code, _, err = run_source(source.sub("START", "0"))
      code.should eq 1
      err.should eq "main.spk:5:17: contract failed in Main.new: maintains i <= 2\n"
      code, out, _ = run_source(source.sub("START", "0"), release: true)
      code.should eq 0
      out.should eq "3\n"
    end

    it "checks a clause with a block against each element, in expects and in a loop's maintains" do
      source = <<-'SPK'
        primitive Grid
          def total(cells : val Array(USize), limit : USize) : USize
            expects cells.all? { |c| c < limit }
            sum : USize = 0
            cells.each { |c| sum = sum + c }
            sum
          end

          def fill(n : USize, value : USize) : USize
            xs = [] of USize
            while xs.size < n
              maintains xs.all? { |x| x < 10 }
              xs << value
            end
            xs.size
          end
        end

        actor Main
          def self.new(env : Env)
            cells = recover val do
              [1, 2, 3] of USize
            end
            env.out <~ print("#{Grid.total(cells, LIMIT)} #{Grid.fill(2, VALUE)}")
          end
        end
        SPK
      code, out, _ = run_source(source.sub("LIMIT", "10").sub("VALUE", "4"))
      code.should eq 0
      out.should eq "6 2\n"
      code, _, err = run_source(source.sub("LIMIT", "3").sub("VALUE", "4"))
      code.should eq 1
      err.should eq "main.spk:3:13: contract failed in Grid.total: expects cells.all? { |c| c < limit }\n"
      code, _, err = run_source(source.sub("LIMIT", "10").sub("VALUE", "40"))
      code.should eq 1
      err.should eq "main.spk:12:17: contract failed in Grid.fill: maintains xs.all? { |x| x < 10 }\n"
    end

    it "runs an if, an unless and a case with an empty branch" do
      source = <<-SPK
        actor Main
          def self.new(env : Env)
            a = env.args.size
            if a > 5
              env.out <~ print("more")
            else
            end
            unless a > 5
            end
            case a
            when 9
            else
            end
            env.out <~ print("done")
          end
        end
        SPK
      code, out, _ = run_source(source)
      code.should eq 0
      out.should eq "done\n"
    end

    it "runs a method with a block inside the index that an assignment writes" do
      source = <<-'SPK'
        actor Main
          def self.new(env : Env)
            xs = [1, 2, 3]
            ys = [1]
            xs[(ys.empty? ? 0 : 1)]! = 7 rescue nil
            xs[ys.count { |y| y > 5 }]! = 4 rescue nil
            xs[ys.count { |y| y > 0 } + 1]! += 5 rescue nil
            env.out <~ print("#{xs}")
          end
        end
        SPK
      code, out, _ = run_source(source)
      code.should eq 0
      out.should eq "[4, 7, 8]\n"
    end

    it "checks a clause with a block after a loop's statements" do
      source = <<-'SPK'
        primitive Grid
          def fill(n : USize, value : USize) : USize
            xs = [] of USize
            while xs.size < n
              xs << value
              maintains xs.all? { |x| x < 10 }, xs.sorted? { |x, y| x <= y }
            end
            xs.size
          end
        end

        actor Main
          def self.new(env : Env)
            env.out <~ print("#{Grid.fill(2, VALUE)}")
          end
        end
        SPK
      code, out, _ = run_source(source.sub("VALUE", "4"))
      code.should eq 0
      out.should eq "2\n"
      code, _, err = run_source(source.sub("VALUE", "40"))
      code.should eq 1
      err.should eq "main.spk:6:17: contract failed in Grid.fill: maintains xs.all? { |x| x < 10 }\n"
    end

    it "checks a block's maintains at both ends of each run, keeping the block's value" do
      source = <<-'SPK'
        actor Main
          def self.new(env : Env)
            total = 0
            ys = [1, 2, 3].map do |x|
              maintains total < LIMIT
              next 0 if x == 2
              total += x
              x * 10
            end
            env.out <~ print("#{total} #{ys}")
          end
        end
        SPK
      code, out, _ = run_source(source.sub("LIMIT", "10"))
      code.should eq 0
      out.should eq "4 [10, 0, 30]\n"
      code, _, err = run_source(source.sub("LIMIT", "3"))
      code.should eq 1
      err.should eq "main.spk:5:17: contract failed in Main.new: maintains total < 3\n"
      code, out, _ = run_source(source.sub("LIMIT", "3"), release: true)
      code.should eq 0
      out.should eq "4 [10, 0, 30]\n"
    end

    {
      "Int32 n + 1 at the maximum"       => {"n : Int32 = 2147483647", "m = n + 1", 9, "arithmetic overflow"},
      "UInt8 u += 1 at 255"              => {"u : UInt8 = 255", "u += 1", 5, "arithmetic overflow"},
      "USize 0 - 1"                      => {"z : USize = 0", "w = z - 1", 9, "arithmetic overflow"},
      "unary minus of the Int32 minimum" => {"m : Int32 = -2147483647 - 1", "k = -m", 9, "arithmetic overflow"},
      "division by a zero variable"      => {"d : Int32 = 0", "q = 10 / d", 9, "division by zero"},
      "remainder by a zero variable"     => {"d : Int32 = 0", "r = 10 % d", 9, "division by zero"},
      "Int32 300 to UInt8"               => {"x : Int32 = 300", "y = x.to_u8", 9, "arithmetic overflow"},
      "Int32 -1 to UInt64"               => {"x : Int32 = -1", "y = x.to_u64", 9, "arithmetic overflow"},
      "the UInt64 maximum to Int64"      => {"x : UInt64 = 18446744073709551615", "y = x.to_i64", 9, "arithmetic overflow"},
      "Float64 1e20 to Int32"            => {"x = 1e20", "y = x.to_i32", 9, "arithmetic overflow"},
      "NaN to Int32"                     => {"x = 0.0 / 0.0", "y = x.to_i", 9, "arithmetic overflow"},
    }.each do |name, (setup, statement, col, message)|
      it "stops on #{name}, naming the operation's place" do
        source = "actor Main\n  def self.new(env : Env)\n    #{setup}\n    #{statement}\n  end\nend\n"
        code, _, err = run_source(source)
        code.should eq 1
        err.should eq "main.spk:4:#{col}: #{message}\n"
      end
    end

    it "keeps the arithmetic checks in a release build" do
      source = "actor Main\n  def self.new(env : Env)\n    n : Int32 = 2147483647\n    m = n + 1\n  end\nend\n"
      code, _, err = run_source(source, release: true)
      code.should eq 1
      err.should eq "main.spk:4:9: arithmetic overflow\n"
    end

    it "checks only expects in a release build" do
      code, _, err = run_source(CONTRACTED.sub("ARG", "1"), release: true)
      code.should eq(0), err
    end

    it "reads constants of a type, Math's included, and keeps enum members apart" do
      source = <<-'SPK'
        enum Colour
          Red
          Green
        end

        class Circle
          SIDES = 0
          NAME = "circle"
          LIMIT = 100_u64
          @r : Float64

          def self.new(r : Float64)
            @r = r
          end

          def area : Float64
            Math::PI * @r * @r
          end
          def label : String
            "#{NAME} #{SIDES}"
          end
        end

        actor Main
          def self.new(env : Env)
            c = Circle.new(1.0)
            env.out <~ print("#{c.area == Math::PI} #{c.label} #{Circle::LIMIT} #{Math::E > 2.718} #{Colour::Red == Colour::Green}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "true circle 0 100 true false\n"
    end

    it "gives a constant its declared type" do
      source = <<-'SPK'
        class Limits
          MOST : USize = 5
          RATE : Float64 = 5
          LOW : Int64 = -7
          SMALL : Float32 = 2.5
          NAME : String = "hi"

          def room?(xs : Array(Int32)) : Bool
            xs.size < MOST
          end
        end

        actor Main
          def self.new(env : Env)
            xs = [1, 2, 3]
            env.out <~ print("#{Limits.new.room?(xs)} #{Limits::MOST - xs.size} #{Limits::RATE / 2} #{Limits::LOW} #{Limits::SMALL} #{Limits::NAME}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "true 2 2.5 -7 2.5 hi\n"
    end

    it "rejects a constant whose value does not fit its declared type" do
      {"300"      => "main.spk:2:18: Literal value is out of range for type UInt8",
       "2 * 3"    => "a constant's value must be a literal for now",
       "\"text\"" => "function body isn't the result type"}.each do |value, message|
        code, _, err = run_source("class Box\n  SIZE : UInt8 = #{value}\nend\n\nactor Main\n  def self.new(env : Env)\n    env.out <~ print(\"\#{Box::SIZE}\")\n  end\nend\n")
        code.should_not eq(0)
        err.should contain message
      end
    end

    it "rejects a negative literal where the type is unsigned" do
      source = <<-'SPK'
        class Box
          LOW : UInt8 = -1
          @b : USize = - 1

          def f(n : UInt8 = -2) : UInt8
            n
          end
        end

        actor Main
          def self.new(env : Env)
            signed = -1
            env.out <~ print("#{Box.new.f(-3)} #{signed} #{-2_i64}")
          end
        end
        SPK
      code, _, err = run_source(source)
      code.should_not eq(0)
      ["2:17", "3:16", "5:21", "13:35"].each { |position| err.should contain "main.spk:#{position}: a negative number does not fit" }
      err.scan("a negative number does not fit").size.should eq 4
      err.should contain "does not fit `USize`, which holds none below zero"
    end

    it "rejects a constant whose value is not a literal" do
      source = <<-'SPK'
        class Box
          SIZE = 2 * 3

          def size : Int32
            SIZE
          end
        end

        actor Main
          def self.new(env : Env)
            env.out <~ print("#{Box.new.size}")
          end
        end
        SPK
      code, _, err = run_source(source)
      code.should_not eq(0)
      err.should contain "a constant's value must be a literal for now"
    end

    it "computes the place of a compound assignment once" do
      source = <<-'SPK'
        class C
          property z : Int32 = 5
          @runs : Int32 = 0
          @i : USize = 0
          @c : Array(Int32) = [10, 20, 30]

          def self.new
          end

          def ref next_index : USize
            @runs += 1
            @runs.to_usize
          end

          def ref me : ref C
            @runs += 100
            self
          end

          def ref move : Int32
            @i = 2
            1
          end

          def ref go(out : tag OutStream)
            @c[next_index]! += 1 rescue nil
            @c[@i]! += move rescue nil
            me.z += 1
            out <~ print("#{@runs} #{@c[0]?} #{@c[1]?} #{@c[2]?} #{@z}")
          end
        end

        actor Main
          def self.new(env : Env)
            C.new.go(env.out)
          end
        end
        SPK
      code, out, err = run_source(source)
      err.should eq ""
      {code, out}.should eq({0, "101 11 21 30 6\n"})
    end

    it "compares an element with what `old` keeps of it" do
      source = <<-SPK
        class C
          @s : Array(Int32) = [1]

          def self.new
          end

          def ref add(v : Int32)
            guarantees @s[0]? == old(@s[0]?)
            guarantees @s.last? == old(@s.last?)
            @s << v
          end
        end

        actor Main
          def self.new(env : Env)
            C.new.add(1)
            env.out <~ print("kept")
            C.new.add(2)
          end
        end
        SPK
      code, _, err = run_source(source)
      code.should eq 1
      err.should contain "guarantees @s.last? == old(@s.last?)"
    end

    it "runs the parts of an interpolated string left to right" do
      source = <<-'SPK'
        class Log
          @text : String = ""

          def ref add(s : String) : String
            @text = @text + s
            s
          end

          def text : String
            @text
          end
        end

        actor Main
          def self.new(env : Env)
            log = Log.new
            env.out <~ print("#{log.add("a")}#{log.add("b")}#{log.add("c")} #{log.text}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "abc abc\n"
    end

    it "evaluates a receiver before the arguments, as Crystal does" do
      source = <<-SPK
        class Log
          @text : String = ""

          def ref add(s : String) : Log
            @text = @text + s
            self
          end

          def ref word(s : String) : String
            add(s)
            s
          end

          def text : String
            @text
          end
        end

        actor Main
          def self.new(env : Env)
            log = Log.new
            log.add("a").add("b").add(log.word("c") + log.word("d"))
            env.out <~ print(log.text)
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "abcdcd\n"
    end

    it "inlines the prelude's methods on Pony's types, and leaves a class's own alone" do
      source = <<-'SPK'
        class Tally
          @n : Int32 = 40

          def sum : Int32
            @n + 2
          end
        end

        actor Main
          def self.new(env : Env)
            xs = [1, 2, 3]
            doubled = xs.map { |x| x * 2 }
            env.out <~ print("#{xs.sum} #{doubled.sum} #{Tally.new.sum}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "6 12 42\n"
    end

    it "requires <~ for a message, and only for one" do
      err = IO::Memory.new
      Dir.cd(ROOT) { Sparkle::Driver.check("spec/fixtures/message_calls/main.spk", err) }.should eq 1
      err.to_s.lines.select(&.matches?(/\A\S+:\d+:\d+: /)).should eq [
        "spec/fixtures/message_calls/main.spk:13:13: `print` is a message: post it with `<~`",
        "spec/fixtures/message_calls/main.spk:17:7: `tick` is a message: post it with `self <~`",
        "spec/fixtures/message_calls/main.spk:19:13: `<~` posts a message, and `size` is a method: call it with `.`",
      ]
    end

    it "rejects a contract that would change state" do
      err = IO::Memory.new
      Dir.cd(ROOT) { Sparkle::Driver.check("spec/fixtures/contract_ref_call/main.spk", err) }.should eq 1
      text = err.to_s
      text.should contain "spec/fixtures/contract_ref_call/main.spk:5:20: receiver type is not a subtype of target type"
      text.should contain "receiver type: box Array(val String)"
    end

    it "prints types in ponyc messages in Sparkle syntax" do
      err = IO::Memory.new
      Dir.cd(ROOT) { Sparkle::Driver.build("spec/fixtures/iso_mismatch/main.spk", File.join(".sparkle", "bin"), err) }
      text = err.to_s
      text.should contain "spec/fixtures/iso_mismatch/main.spk:10:23: argument not assignable to parameter"
      text.should contain "argument type is ref Array(val String)"
      text.should contain "parameter type requires iso^ Array(val String)"
      text.should contain "spec/fixtures/iso_mismatch/main.spk:11:5: right side must be a subtype of left side"
      text.should_not contain "Array[String"
    end

    it "evaluates & | ^ >> and << with Crystal's precedence, as a shift on integers and a push on arrays" do
      source = <<-'SPK'
        actor Main
          def self.new(env : Env)
            a = 12_u64
            b = 10_u64
            env.out <~ print("#{a & b} #{a | b} #{a ^ b} #{a >> 2} #{a << 2}")
            env.out <~ print("#{a & b == 8} #{a | b ^ 3} #{a << 1 & 24} #{1 << 4}")
            c = a
            d = 5_u64
            env.out <~ print("#{a is c} #{a isnt d} #{a is d}")
            xs = [1, 2] of Int64
            xs << 3
            env.out <~ print("#{xs}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "8 14 6 3 48\ntrue 13 24 16\ntrue true false\n[1, 2, 3]\n"
    end

    it "compares an optional with ==, !=, and nil" do
      source = <<-'SPK'
        actor Main
          def self.new(env : Env)
            x : String? = nil
            env.out <~ print("#{x == "hello"} #{x != "hello"} #{x == nil} #{x != nil}")
            y : String? = "hello"
            env.out <~ print("#{y == "hello"} #{y != "hello"} #{"hello" == y} #{y == nil} #{y != nil}")
            b : Bool? = false
            env.out <~ print("#{b == false} #{b == true} #{b != true}")
            n : Int64? = 3
            env.out <~ print("#{3 == n} #{n != 3} #{4 == n}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "false true true false\ntrue false true false true\ntrue false true\ntrue false false\n"
    end

    it "has Math functions on Float64, and empty?, sort and a stable sort_by on Array" do
      source = <<-'SPK'
        actor Main
          def self.new(env : Env)
            env.out <~ print("#{Math.sqrt(16.0) == 4.0} #{(Math.cbrt(27.0) - 3.0).abs < 0.000001} #{Math.hypot(3.0, 4.0) == 5.0} #{Math.log2(8.0) == 3.0} #{Math.log10(1000.0) == 3.0}")
            env.out <~ print("#{Math.exp(0.0) == 1.0} #{Math.log(1.0) == 0.0} #{Math.sin(0.0) == 0.0} #{Math.cos(0.0) == 1.0} #{Math.tan(0.0) == 0.0}")
            env.out <~ print("#{Math.asin(0.0) == 0.0} #{Math.acos(1.0) == 0.0} #{Math.atan(0.0) == 0.0} #{Math.atan2(1.0, 1.0) * 4.0 == Math::PI} #{Math::PI > 3.14159 && Math::PI < 3.1416}")
            xs = [3, 1, 2] of Int64
            sorted = xs.sort
            env.out <~ print("#{sorted} #{xs} #{xs.empty?} #{([] of Int64).empty?}")
            ys = [5, 1, 4, 2, 3, 6] of Int64
            by_rest = ys.sort_by { |y| y % 3 }
            env.out <~ print("#{by_rest}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "true true true true true\ntrue true true true true\ntrue true true true true\n[1, 2, 3] [3, 1, 2] false true\n[3, 6, 1, 4, 5, 2]\n"
    end

    it "sorts by a tuple, item by item" do
      code, stdout, err = run_source(<<-'SPK')
        actor Main
          def self.new(env : Env)
            counts = {"b" => 2, "a" => 2, "c" => 5, "ab" => 2} of String => Int32
            env.out <~ print("#{counts.keys.sort_by { |w| {-(counts[w]? || 0), w} }}")
            nested = [{1, {2, "b"}}, {1, {2, "a"}}, {0, {9, "z"}}, {1, {1, "z"}}]
            env.out <~ print("#{nested.sort}")
          end
        end
        SPK
      code.should eq(0), err
      stdout.should eq "[\"c\", \"a\", \"ab\", \"b\"]\n[{0, {9, \"z\"}}, {1, {1, \"z\"}}, {1, {2, \"a\"}}, {1, {2, \"b\"}}]\n"
    end

    it "posts a message declared with abstract on to an actor typed as the interface" do
      source = <<-'SPK'
        interface tag Listener
          abstract on heard(n : USize)
        end

        actor Hearer
          @out : OutStream

          def self.new(out : OutStream)
            @out = out
          end

          on heard(n : USize)
            @out <~ print("heard #{n}")
          end
        end

        actor Main
          def self.new(env : Env)
            listener : Listener = Hearer.new(env.out)
            listener <~ heard(3)
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "heard 3\n"
    end

    it "inlines a method in a recover that is an argument of a call on a call, and as a posted message" do
      source = <<-'SPK'
        class Helper
          def show(xs : val Array(USize)) : String
            "#{xs}"
          end
        end

        actor Receiver
          @out : OutStream

          def self.new(out : OutStream)
            @out = out
          end

          on show(xs : val Array(USize))
            @out <~ print("posted #{xs}")
          end
        end

        actor Main
          def self.new(env : Env)
            data = recover val do [1, 2, 3] of USize end
            env.out <~ print(Helper.new.show(recover val do data.select { |x| x > 1 } end))
            Receiver.new(env.out) <~ show(recover val do data.select { |x| x > 1 } end)
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "[2, 3]\nposted [2, 3]\n"
    end

    it "inlines a method on a unique receiver, and one that is a method's last expression, keeping early returns" do
      source = <<-'SPK'
        class Check
          def zero?(a : box Array(UInt64)) : Bool
            a.all? { |x| x == 0 }
          end
        end

        actor Main
          def self.new(env : Env)
            ys = [4, 5, 6] of USize
            env.out <~ print("#{ys.clone.select { |x| x > 4 }} #{ys.clone.sum}")
            env.out <~ print("#{Check.new.zero?([0, 0] of UInt64)} #{Check.new.zero?([0, 1] of UInt64)}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "[5, 6] 15\ntrue false\n"
    end

    it "keeps inlining in a program with a try that posts" do
      source = <<-'SPK'
        actor Peer
          @out : OutStream

          def self.new(out : OutStream)
            @out = out
          end

          on ping(n : USize)
            @out <~ print("ping #{n}")
          end
        end

        actor Main
          def self.new(env : Env)
            peers = [Peer.new(env.out)] of Peer
            peers[0]?.try { |peer| peer <~ ping(peers.size) }
            total = [1, 2, 3] of USize
            env.out <~ print("#{total.sum}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.lines.sort!.should eq ["6", "ping 1"]
    end

    it "narrows try || d, a jump in parentheses, and a loop condition with calls on both sides" do
      source = <<-'SPK'
        class Square
          def sq(n : Int64) : Int64
            n * n
          end
        end

        class Lookup
          @h : Hash(String, Int64)

          def self.new
            @h = {"a" => 1_i64}
          end

          def find(k : String) : Int64
            v = (@h[k]? || return -1)
            v + 10
          end

          def pick(rows : Array(Array(Float64)), i : USize, j : USize) : Float64
            rows[i]?.try { |row| row[j]? } || 0.5
          end
        end

        actor Main
          def self.new(env : Env)
            l = Lookup.new
            env.out <~ print("#{l.find("a")} #{l.find("z")}")
            rows = [[1.5, 2.5] of Float64, [3.5] of Float64] of Array(Float64)
            env.out <~ print("#{l.pick(rows, 0, 1)} #{l.pick(rows, 1, 1)} #{l.pick(rows, 7, 0)}")
            q = Square.new
            a = 3_i64
            at = 4_i64
            while at > 0 && q.sq(at) > q.sq(a)
              at -= 1
            end
            n = 0_i64
            while q.sq(n) < q.sq(5)
              n += 1
            end
            env.out <~ print("#{at} #{n}")
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "11 -1\n2.5 0.5 0.5\n3 5\n"
    end

    it "runs a range that ends below its start no times" do
      source = <<-'SPK'
        class Steps
          @n : USize = 0

          def ref up(by : USize) : USize
            @n += by
            @n
          end
        end

        primitive P
          def raw(n : USize) : String
            text = ""
            (2...n).each { |i| text += "#{i}," }
            text += "|"
            (2..n).each { |i| text += "#{i}," }
            text += "|"
            (n...3).each { |i| text += "#{i}," }
            text
          end

          def left(n : USize) : USize
            sum : USize = 0
            (3...n).each { |i| sum = n - i }
            sum
          end
        end

        actor Main
          def self.new(env : Env)
            5.times { |n| env.out <~ print(P.raw(n)) }
            env.out <~ print("#{P.left(1)}")
            (7..3).each { |i| env.out <~ print("no #{i}") }
            steps = Steps.new
            (steps.up(1)..steps.up(1)).each { |i| env.out <~ print("once #{i}") }
            top = USize.max_value
            (top - 1..top).each { |i| env.out <~ print("top #{top - i}") }
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "||0,1,2,\n||1,2,\n|2,|2,\n2,|2,3,|\n2,3,|2,3,4,|\n0\nonce 1\nonce 2\ntop 1\ntop 0\n"
    end

    it "runs a block whose value comes from calls with copies of their own" do
      source = <<-SPK
        actor Main
          def self.new(env : Env)
            xs = [3, 1, 2]
            ys = [5, 6]
            env.out <~ print(xs.map { |x| xs.sum + x }.join(","))
            env.out <~ print(xs.map { |x| ys.first? || 0 }.join(","))
            env.out <~ print(xs.map { |x| xs.index(x) || 9_usize }.join(","))
            env.out <~ print(xs.map { |x| xs.select { |y| y > x }.size }.join(","))
            env.out <~ print(xs.map { |x| ys.map { |y| [y, x].map { |z| z + ys.sum }.sum }.sum }.join(","))
            env.out <~ print(xs.sort_by { |x| ys.index(x + 4) || 7_usize }.join(","))
          end
        end
        SPK
      code, stdout, err = run_source(source)
      code.should eq(0), err
      stdout.should eq "9,7,8\n5,5,5\n0,1,2\n0,2,1\n61,57,59\n1,2,3\n"
    end
  end
end
