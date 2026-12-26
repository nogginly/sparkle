require "file_utils"
require "./spec_helper"

include Sparkle

private SPECS_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

private CODE = <<-SPK
  class Stack
    @items : Array(Int64) = [] of Int64
    def ref push(n : Int64)
      @items.push(n)
    end
    def ref pop : Int64?
      @items.pop?
    end
    def take(n : Int64) : Int64
      expects n > 0
      n
    end
    def first! : Int64
      @items[0]!
    end
  end
  class Plain
  end
  actor Doubler
    on double(n : Int64, to : Check)
      to <~ got(n * 2)
    end
  end
  actor Check
    @done : Done
    @want : Int64
    def self.new(done : Done, want : Int64)
      @done = done
      @want = want
    end
    on got(n : Int64)
      n.should eq(@want)
      @done <~ ready
    end
  end
  actor Quiet
    on double(n : Int64, to : Check)
    end
  end
  actor Forever
    on go
      while true
      end
    end
  end
  actor Main
    def self.new(env : Env)
      env.out <~ print("the program itself")
    end
  end

  SPK

# The exit code, the report and the errors of running `examples`, in a
# project whose code is `CODE`.
private def run_specs(examples : String, paths = [] of String, name : String? = nil, timeout = 10.seconds) : {Int32, String, String}
  dir = File.tempname("specs")
  Dir.mkdir_p(File.join(dir, "src"))
  Dir.mkdir_p(File.join(dir, "spec"))
  File.write(File.join(dir, "src", "main.spk"), CODE)
  File.write(File.join(dir, "spec", "spec_helper.spk"), "require \"../src/main\"\n")
  File.write(File.join(dir, "spec", "a_spec.spk"), "require \"./spec_helper\"\n#{examples}")
  output, err = IO::Memory.new, IO::Memory.new
  code = inside(dir) { Driver.spec(paths, name, timeout, output, err) }
  {code, output.to_s, err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

# Each failure's name => what the report says of it, the output included.
private def failures(report : String) : Hash(String, String)
  body = report.split("\nFinished in")[0]
  body.split(/\n\n  \d+\) /)[1..].to_h do |entry|
    name, _, rest = entry.partition('\n')
    {name, rest.lines.map(&.strip).join('\n').strip}
  end
end

# The error for a spec file that does not parse.
private def spec_error(examples : String) : String
  specs = Specs.new
  specs.take(Parser.parse(examples), "a_spec.spk")
  "no error"
rescue e : ParseError
  e.message || ""
end

describe "sparkle spec" do
  if SPECS_PONYC.nil?
    pending "runs examples (ponyc not found)"
  else
    it "passes examples that hold, and counts the pending" do
      code, report, err = run_specs(<<-SPK)
        describe Stack do
          it "pops" do
            s = Stack.new
            s.push(3)
            s.pop.should eq(3)
            s.pop.should be_nil
            [1, 2].should eq([1, 2])
            [1, 2].should_not eq([])
            (0.1 + 0.2).should be_close(0.3, 0.001)
            [1, 2].each { |x| x.should_not eq(3) }
            "".empty?.should be_true
            "a".empty?.should be_false
          end
          context "failing" do
            it "stops" do
              expect_stop("expects n > 0") { Stack.new.take(0) }
            end
            it "stops in another actor" do |done|
              expect_stop("overflow") { Doubler.new <~ double(9223372036854775807, Check.new(done, 0)) }
            end
            it "raises" do
              expect_raises { Stack.new.first! }
            end
          end
          it "replies" do |done|
            Doubler.new <~ double(4, Check.new(done, 8))
          end
          pending "sorts"
        end
        SPK
      err.should eq ""
      report.should start_with ".....*\n"
      report.should contain "6 examples, 0 failures, 1 pending"
      code.should eq 0
    end

    it "says what went wrong in each example that fails" do
      code, report, err = run_specs(<<-SPK, timeout: 2.seconds)
        describe "f" do
          it "eq" do
            s = Stack.new
            s.push(4)
            s.pop.should eq(3)
          end
          it "array" { [1, 2].should eq([1, 3]) }
          it "string" { "a".should eq("b") }
          it "variable" do
            n = 3
            (n + 1).should eq(n)
          end
          it "not" { 3.should_not eq(3) }
          it "object" do
            x : Plain? = Plain.new
            x.should be_nil
          end
          it "true" { "a".empty?.should be_true }
          it "close" { 1.5.should be_close(1.0, 0.1) }
          it "raise" { Stack.new.first! }
          it "no raise" { expect_raises { Stack.new.pop } }
          it "contract" { Stack.new.take(0) }
          it "no stop" { expect_stop("n > 0") { Stack.new.take(1) } }
          it "other stop" { expect_stop("m > 0") { Stack.new.take(0) } }
          it "message" do |done|
            Doubler.new <~ double(4, Check.new(done, 9))
          end
          it "no reply" do |done|
            env.out <~ print("a note")
            Quiet.new <~ double(4, Check.new(done, 8))
          end
          it "endless" { Forever.new <~ go }
        end
        SPK
      err.should eq ""
      code.should eq 1
      report.should contain "16 examples, 16 failures"
      report.should contain "sparkle spec spec/a_spec.spk:3 # f eq"
      stopped = "main.spk:10:13: contract failed in Stack.take: expects n > 0"
      failures(report).should eq({
        "f eq"         => "spec/a_spec.spk:6:5: expected 3, got 4",
        "f array"      => "spec/a_spec.spk:8:16: expected [1, 3], got [1, 2]",
        "f string"     => "spec/a_spec.spk:9:17: expected \"b\", got \"a\"",
        "f variable"   => "spec/a_spec.spk:12:5: expected 3, got 4",
        "f not"        => "spec/a_spec.spk:14:14: expected anything but 3",
        "f object"     => "spec/a_spec.spk:17:5: expected nil, got Plain",
        "f true"       => "spec/a_spec.spk:19:15: expected true, got false",
        "f close"      => "spec/a_spec.spk:20:16: expected 1.0 within 0.1, got 1.5",
        "f raise"      => "spec/a_spec.spk:21:3: it raised, and nothing rescued it",
        "f no raise"   => "spec/a_spec.spk:22:19: expected the block to raise",
        "f contract"   => stopped,
        "f no stop"    => "expected the program to stop with \"n > 0\", but it did not stop",
        "f other stop" => "expected the program to stop with \"m > 0\", but it stopped with:\n#{stopped}",
        "f message"    => "src/main.spk:32:5: expected 9, got 8",
        "f no reply"   => "it ended before `done <~ ready` was posted\n\nIt printed:\na note",
        "f endless"    => "still running after 2.0 seconds",
      })
    end

    it "runs the examples a name or a line selects" do
      examples = "describe \"a\" do\n  it \"one\" { 1.should eq(1) }\n  it \"two\" do\n    2.should eq(3)\n  end\nend\nit \"three\" { 3.should eq(3) }\n"
      run_specs(examples, name: "a one")[1].should contain "1 example, 0 failures"
      run_specs(examples, ["spec/a_spec.spk:5"])[1].should contain "1 example, 1 failure"
      run_specs(examples, ["spec/a_spec.spk:8"])[1].should contain "1 example, 0 failures"
      run_specs(examples, name: "zzz").should eq({1, "", "sparkle: no example matches\n"})
      run_specs(examples, ["nope"]).should eq({1, "", "sparkle: nope: no such file or directory\n"})
    end

    it "reports a spec that does not compile" do
      code, _, err = run_specs("it \"x\" { 3.should eq(\"a\") }\n")
      code.should eq 1
      err.should contain "spec/a_spec.spk:2:"
    end
  end

  it "says what is written wrong" do
    spec_error("it \"x\" do\n  3.should be_big\nend\n").should contain "no matcher is named `be_big`: Sparkle has `eq`"
    spec_error("it \"x\" do\n  3.should eq 3\nend\n").should contain "a matcher's argument goes in parentheses: `eq(…)`"
    spec_error("it \"x\" do\n  3.should be_nil(3)\nend\n").should contain "`be_nil` takes no arguments"
    spec_error("it \"x\" do\n  expect_stop { f }\n  g\nend\n").should contain "`expect_stop` ends its example"
    spec_error("it \"x\" do\n  expect_raises(Foo) { f }\nend\n").should contain "`expect_raises` takes no type or message"
    spec_error("describe \"x\" do\n  a = 1\nend\n").should contain "a `describe` holds only `it` and `describe`"
    spec_error("it \"x\" do |a, b|\nend\n").should contain "an `it` takes one parameter at most"
  end

  it "leaves the words free in a program, and refuses its examples there" do
    Parser.parse("class A\n  def it(should : Int32)\n    describe = should\n    describe\n  end\nend\n").spec.should be_nil
    Parser.parse("it \"x\" { 3.should eq(3) }\n").spec.should_not be_nil
  end
end
