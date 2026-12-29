require "file_utils"
require "./spec_helper"
require "../src/sparkle/lint_files"

include Sparkle

# What `lint` finds in the files of one program, `LINE:COL: TEXT`, with the
# file's number before it when there are several.
private def lint(*sources : String) : Array(String)
  files = sources.to_a.map_with_index { |source, i| {i.to_s, Parser.parse(source)} }
  Linter.lint(files).map { |found| "#{"#{found.file}:" if sources.size > 1}#{found.line}:#{found.col}: #{found.text}" }
end

# What it finds in the body of a method whose parameters are `params`.
private def body(text : String, params : String = "a : USize, b : Bool, xs : Array(USize)") : Array(String)
  lint("class T\ndef f(#{params})\n#{text}\nend\nend\n")
end

private def example(text : String, helpers : String = "") : Array(String)
  lint("describe \"x\" do\n#{text}\nend\n#{helpers}")
end

private def run(paths : Array(String)) : {Int32, String, String}
  output, err = IO::Memory.new, IO::Memory.new
  code = LintFiles.new(output, err).run(paths)
  {code, output.to_s, err.to_s}
end

describe "sparkle lint" do
  it "finds a local that is never read" do
    body("dead = 3").should eq ["3:1: `dead` is never read"]
    body("n = 1\nn = 2").should eq ["3:1: `n` is never read"]
    body("n = 1\nxs.each do |x|\nn += x\nend").should eq ["3:1: `n` is never read"]
  end

  it "knows the ways to read a local" do
    [
      "n = 1\ng(n)", "n = 1\n\"\#{n}\"", "n = 1\nn", "n = 1\nxs.each do |x|\ng(x + n)\nend",
      "n = 1\nm = (n += 1)\ng(m)", "n = 1\nxs.map { |x| n += x }", "n = 1\nwhile b\nmaintains n == 1\ng(a)\nend",
      "n = 1\nxs.each do |x|\nmaintains n == 1\ng(x)\nend", "n = 1\nxs.each do |x|\ng(x)\nmaintains n == 1\nend",
      "n = 1\nxs[n] = 2", "n = Box.new\nn.v = 2", "n = 1\ng(n: n)", "n = 1\ng(xs) { n }", "n = T.job { a }\nn()",
      "_n = 1", "a = 1", "n, m = xs.pair\ng(n)", "n = 1\nn = n + 1",
    ].each { |text| {text, body(text)}.should eq({text, [] of String}) }
  end

  it "finds a private method that is never called" do
    lint("class T\ndef _a : USize\n1\nend\ndef b : USize\n1\nend\nend\n").should eq ["2:5: `_a` is never called"]
    lint("class T\ndef _a(n : USize) : USize\n_a(n)\nend\nend\n").should eq ["2:5: `_a` is never called"]
  end

  it "knows the ways to call a private method, from any file" do
    source = "class T\ndef _a : USize\n1\nend\nend\n"
    ["_a", "t._a", "_a + 1", "\"\#{_a}\"", "g(&._a)"].each do |call|
      {call, lint(source, "class U\ndef f(t : T)\n#{call}\nend\nend\n")}.should eq({call, [] of String})
    end
    lint(source, "class U\ndef f(t : T)\nguarantees t._a == 1\nend\nend\n").should be_empty
    lint(source, "class U\n@n : USize = T.new._a\ndef f : USize\n@n\nend\nend\n").should be_empty
    lint(source, "describe \"x\" do\nit \"y\" do\nT.new._a.should eq(1)\nend\nend\n").should be_empty
    lint("class T\ndef ref _a=(n : USize)\ng(n)\nend\ndef ref f\nself._a = 1\nend\nend\n").should be_empty
  end

  it "leaves alone a private method that something unseen may call" do
    lint("class T\ndef _final\ng\nend\nend\n").should be_empty
    lint("class T\ninclude Elsewhere\ndef _a\ng\nend\nend\n").should be_empty
    lint("trait T\nabstract def _a : USize\nend\n").should be_empty
  end

  it "finds a field that is never read" do
    lint("class T\n@spare : USize = 1\nend\n").should eq ["2:1: `@spare` is never read"]
    lint("class T\n@n : USize = 1\ndef ref f\n@n += 1\n@n = 2\nend\nend\n").should eq ["2:1: `@n` is never read"]
  end

  it "reads the indices of a `modifies`, and not what it lists" do
    lint("class T\n@n : USize = 1\n@i : USize = 1\n@s : Array(USize) = [1]\ndef ref f\nmodifies @n, @s[@i]\n@n = 2\nend\nend\n").should eq ["2:1: `@n` is never read", "4:1: `@s` is never read"]
  end

  it "knows the ways to read a field" do
    [
      "def f : USize\n@n\nend", "def ref f : USize\n@n += 1\nend", "def ref f\ng(@n += 1)\nend",
      "def f\nguarantees @n == 1\nend", "def f(t : T) : USize\nt.@n\nend",
    ].each { |method| {method, lint("class T\n@n : USize = 1\n#{method}\nend\n")}.should eq({method, [] of String}) }
    lint("class T\nmaintains @n == 1\n@n : USize = 1\nend\n").should be_empty
    lint("class T\ngetter n : USize = 1\nend\n").should be_empty
    lint("class T\ninclude U\n@n : USize = 1\nend\n", "trait U\ndef f : USize\n@n\nend\nend\n").should be_empty
  end

  it "finds the same thing twice" do
    body("g(a == a)").should eq ["3:3: both sides of this `==` are the same"]
    body("g(b && b)").should eq ["3:3: both sides of this `&&` are the same"]
    body("g(xs.size < xs.size)").should eq ["3:3: both sides of this `<` are the same"]
    body("g(b ? a : a)").should eq ["3:3: both branches of this `? :` are the same"]
    body("if b\ng(a)\nelse\ng(a)\nend").should eq ["3:1: both branches of this `if` are the same"]
    lint("class T\ndef f(a : USize)\nexpects a >= a\nend\nend\n").size.should eq 1
  end

  it "says nothing of two sides that may differ" do
    body("g(xs.shift? == xs.shift?)").should be_empty
    body("g(dice.roll == dice.roll)").should be_empty
    body("g(a + a, a - a)").should be_empty
    body("g(x != x)", "x : Float64").should be_empty
    body("x = 1.0\ng(x == x)").should be_empty
    lint("class T\n@n : USize = 0\ndef ref roll : USize\n@n += 1\nend\ndef ref f : Bool\nroll == roll\nend\nend\n").should be_empty
    example("it \"y\" do\na = Box.new\n(a == a).should be_true\nend").should be_empty
  end

  it "finds a branch with nothing in it" do
    body("if b\nend").should eq ["3:1: this `if` has a branch with nothing in it"]
    body("unless b\ng(a)\nelse\nend").should eq ["3:1: this `unless` has a branch with nothing in it"]
    body("if b\ng(a)\nelsif a == 1\nend").should eq ["5:1: this `elsif` has a branch with nothing in it"]
    body("case a\nwhen 1 then g(a)\nelse\nend\ng(a) if b").should be_empty
  end

  it "finds an example that tests nothing" do
    example("it \"y\" do\nT.new.f\nend").should eq ["2:1: this example tests nothing: it has no `should` or `expect_…`"]
    example("it \"y\" do |done|\n1.should eq(1)\nend").should eq ["2:1: `done` is never used: the example does not wait for it, so leave out `|done|`"]
  end

  it "knows the ways to test something" do
    example("it \"y\" do\nT.new.f.should eq(1)\nend").should be_empty
    example("it \"y\" do\nexpect_stop do\nT.new.f\nend\nend").should be_empty
    example("it \"y\" do |done|\nT.new <~ f(Check.new(done))\nend").should be_empty
    example("pending \"y\"\npending \"z\" do\nT.new.f\nend").should be_empty
    example("it \"y\" do\nCheck.same(1)\nend", "primitive Check\ndef same(n : USize)\nn.should eq(1)\nend\nend\n").should be_empty
    example("it \"y\" do\nCheck.new <~ start\nend", "actor Check\non start\nself <~ go(1)\nend\non go(n : USize)\nn.should eq(1)\nend\nend\n").should be_empty
  end

  it "names the file, and exits 1 when there is a finding" do
    dir = File.tempname("lint")
    Dir.mkdir_p(File.join(dir, "src"))
    begin
      helper = File.join(dir, "src", "helper.spk")
      File.write(helper, "primitive Helper\n  def _used : USize\n    1\n  end\n\n  def _spare : USize\n    1\n  end\nend\n")
      File.write(File.join(dir, "src", "main.spk"), "class T\n  def f : USize\n    Helper._used\n  end\nend\n")
      report = "#{helper}:6:7: `_spare` is never called\n"
      run([dir]).should eq({1, report, ""})
      run([helper]).should eq({1, report, ""})
      run([File.join(dir, "src", "main.spk")]).should eq({0, "", ""})
      run([File.join(dir, "none")]).should eq({1, "", "sparkle: #{dir}/none: no such file or directory\n"})
      File.write(helper, "class\n")
      code, output, err = run([dir])
      {code, output}.should eq({1, ""})
      err.should contain "helper.spk:1:"
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "finds nothing in the whole programs of the skill" do
    found = 0
    Dir.glob(File.join(ROOT, "skills/**/*.md")).sort!.each do |file|
      File.read(file).scan(/^```crystal\n(.*?)^```/m) do |match|
        next unless match[1].includes?("actor Main")
        found += 1
        lint(match[1]).should eq [] of String
      end
    end
    found.should be > 20
  end

  it "finds nothing in the repository's own programs" do
    Dir.cd(ROOT) { run(["examples", "bench", "stdlib", "spec"]) }.should eq({0, "", ""})
  end
end
