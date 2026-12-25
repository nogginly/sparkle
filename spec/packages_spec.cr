require "file_utils"
require "./spec_helper"

include Sparkle

private PACKAGES_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

private MAIN_SPK = "actor Main\n  def self.new(env : Env)\n  end\nend\n"

# Writes `files` (path => content) under a fresh temporary directory, yields
# its real path, and removes it afterwards.
private def with_tree(files : Hash(String, String), &)
  dir = File.join(Dir.tempdir, "sparkle-pkg-#{Process.pid}-#{Random.rand(1_000_000)}")
  files.each do |path, content|
    full = File.join(dir, path)
    Dir.mkdir_p(File.dirname(full))
    File.write(full, content)
  end
  begin
    yield File.realpath(dir)
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def load_app(dir : String, library : String? = nil) : PackageSet
  PackageSet.new(library).load(File.join(dir, "app", "main.spk"))
end

# The names of the program's files, in the order they are read.
private def program_files(set : PackageSet) : Array(String)
  set.units.last.files.map { |index| File.basename(set.files[index]) }
end

describe PackageSet do
  it "reads a file, and each file it requires, once, into one unit" do
    with_tree({
      "app/main.spk"         => "require \"./a\"\nrequire \"../shared/s\"\n#{MAIN_SPK}",
      "app/a.spk"            => "require \"../shared/s\"\nclass A\nend\n",
      "app/stray.spk"        => "class\n",
      "shared/s.spk"         => "require \"../app/a\"\nclass S\nend\n",
      "shared/not_asked.spk" => "class\n",
    }) do |dir|
      set = load_app(dir)
      set.units.map(&.name).should eq ["app"]
      program_files(set).should eq ["s.spk", "a.spk", "main.spk"]
    end
  end

  {
    "./shapes"        => ["shapes.spk"],
    "./shapes.spk"    => ["shapes.spk"],
    "./round/circle"  => ["circle.spk"],
    "./round"         => ["round.spk"],
    "./round/*"       => ["circle.spk", "round.spk"],
    "./round/**"      => ["circle.spk", "egg.spk", "round.spk"],
    "./*"             => ["shapes.spk"],
    "../app/round/**" => ["circle.spk", "egg.spk", "round.spk"],
  }.each do |path, files|
    it "finds #{files.join(", ")} for #{path}" do
      with_tree({
        "app/main.spk"           => "require \"#{path}\"\n#{MAIN_SPK}",
        "app/shapes.spk"         => "class Shapes\nend\n",
        "app/round/round.spk"    => "class Round\nend\n",
        "app/round/circle.spk"   => "class Circle\nend\n",
        "app/round/oval/egg.spk" => "class Egg\nend\n",
      }) do |dir|
        program_files(load_app(dir)).should eq files + ["main.spk"]
      end
    end
  end

  it "finds a package of the library by name, for every file" do
    with_tree({
      "app/main.spk"   => "require \"./a\"\n#{MAIN_SPK}",
      "app/a.spk"      => "require \"json\"\nrequire \"random\"\nclass A\nend\n",
      "lib/json/j.spk" => "class J\nend\n",
    }) do |dir|
      library = File.join(dir, "lib")
      set = load_app(dir, library)
      set.units.map(&.name).should eq ["json", "app"]
      set.units.last.requires.should eq({"json" => File.join(library, "json")})
      set.units.last.pony.should eq ["random"]
    end
  end

  it "leaves a name with no library package to Pony" do
    with_tree({
      "app/main.spk"   => "require \"collections\"\n#{MAIN_SPK}",
      "lib/json/j.spk" => "class J\nend\n",
    }) do |dir|
      set = load_app(dir, File.join(dir, "lib"))
      set.units.map(&.name).should eq ["app"]
      set.units.last.requires.should be_empty
      set.units.last.pony.should eq ["collections"]
    end
  end

  it "requires the prelude from every package outside it" do
    with_tree({
      "app/main.spk"            => "require \"json\"\n#{MAIN_SPK}",
      "lib/json/j.spk"          => "class J\nend\n",
      "lib/prelude/prelude.spk" => "primitive Greeting\nend\n",
    }) do |dir|
      library = File.join(dir, "lib")
      set = load_app(dir, library)
      set.units.map(&.name).should eq ["prelude", "json", "app"]
      set.units[0].implicit.should be_empty
      set.units[1].implicit.should eq [File.join(library, "prelude")]
      set.units[2].implicit.should eq [File.join(library, "prelude")]
    end
  end

  {
    "./x"      => "can't find file \"./x\"",
    "./x/*"    => "can't find file \"./x/*\": no .spk files match",
    "./shapes" => "can't find file \"./shapes\": it is a directory with no `shapes.spk`. For every file in it, write `require \"./shapes/*\"`",
    "json/*"   => "a library is required by its name, without `*`: a wildcard is for your own files, as in \"./shapes/*\"",
    "jsn"      => "no library is named \"jsn\"",
    "own"      => "no library is named \"own\": for your own file, write `require \"./own\"`",
  }.each do |path, message|
    it "fails at a require of #{path}" do
      home = RULE_HOME || pending!("ponyc not found")
      with_tree({
        "app/main.spk"          => "require \"#{path}\"\n#{MAIN_SPK}",
        "app/own.spk"           => "class Own\nend\n",
        "app/shapes/square.spk" => "class Square\nend\n",
      }) do |dir|
        error = expect_raises(PackageSet::Failure) { PackageSet.new(nil, true, home).load(File.join(dir, "app", "main.spk")) }
        error.message.should eq message
        error.file.should end_with "main.spk"
        error.error.line.should eq 1
      end
    end
  end

  it "fails at the require that closes a cycle of library packages" do
    with_tree({
      "app/main.spk" => "require \"a\"\n#{MAIN_SPK}",
      "lib/a/a.spk"  => "require \"b\"\nclass A\nend\n",
      "lib/b/b.spk"  => "require \"a\"\nclass B\nend\n",
    }) do |dir|
      error = expect_raises(PackageSet::Failure) { load_app(dir, File.join(dir, "lib")) }
      error.message.should eq "packages require each other: app -> a -> b -> a"
      error.file.should end_with "b.spk"
      error.error.line.should eq 1
    end
  end

  it "reports a parse error in a required file at that file" do
    with_tree({
      "app/main.spk" => "require \"./a\"\n#{MAIN_SPK}",
      "app/a.spk"    => "class A\n  def f\n    1 +\n  end\nend\n",
    }) do |dir|
      error = expect_raises(PackageSet::Failure) { load_app(dir) }
      error.file.should end_with "a.spk"
      error.source.should contain "def f"
    end
  end
end

describe "PackageSet reopenings" do
  it "marks a class named after a Pony type as reopening it, and checks it holds only methods" do
    home = RULE_HOME || pending!("ponyc not found")
    with_tree({"app/main.spk" => "class Array(A)\n  def twice : USize\n    size * 2\n  end\nend\n\nclass Point\nend\n#{MAIN_SPK}"}) do |dir|
      set = PackageSet.new(nil, true, home).load(File.join(dir, "app", "main.spk"))
      decls = set.programs[0].items.select(TypeDecl)
      decls.map { |decl| {decl.name, decl.reopens} }.should eq [{"Array", true}, {"Point", false}, {"Main", false}]
    end
    {
      "class Array(A)\n  @n : USize = 0\nend\n"               => "a reopened Pony type cannot have fields",
      "module M\n  def self.new\n  end\nend\n"                => "a module cannot have constructors",
      "class String\n  def f\n    expects true\n  end\nend\n" => "clauses on an inline-only method are not supported yet",
    }.each do |source, message|
      with_tree({"app/main.spk" => source}) do |dir|
        error = expect_raises(Exception) { PackageSet.new(nil, true, home).load(File.join(dir, "app", "main.spk")) }
        error.message.should eq message
      end
    end
  end
end

describe "Driver.find_library" do
  it "prefers a non-empty environment value" do
    with_tree({"prefix/share/sparkle/stdlib/.keep" => ""}) do |dir|
      Driver.find_library("/opt/lib", File.join(dir, "prefix/bin/sparkle"), dir).should eq "/opt/lib"
      Driver.find_library("", File.join(dir, "prefix/bin/sparkle"), dir).should eq File.join(dir, "prefix/share/sparkle/stdlib")
    end
  end

  it "finds the library installed beside the executable" do
    with_tree({"prefix/share/sparkle/stdlib/.keep" => "", "prefix/bin/.keep" => ""}) do |dir|
      Driver.find_library(nil, File.join(dir, "prefix/bin/sparkle"), "/").should eq File.join(dir, "prefix/share/sparkle/stdlib")
    end
  end

  it "searches upward from the executable's prefix" do
    with_tree({"repo/stdlib/.keep" => "", "repo/bin/.keep" => ""}) do |dir|
      Driver.find_library(nil, File.join(dir, "repo/bin/sparkle"), "/").should eq File.join(dir, "repo/stdlib")
    end
  end

  it "searches upward from the working directory" do
    with_tree({"repo/stdlib/.keep" => "", "repo/sub/deeper/.keep" => ""}) do |dir|
      Driver.find_library(nil, nil, File.join(dir, "repo/sub/deeper")).should eq File.join(dir, "repo/stdlib")
    end
  end

  it "finds nothing when there is no library" do
    with_tree({"repo/sub/.keep" => ""}) do |dir|
      Driver.find_library(nil, nil, File.join(dir, "repo/sub")).should be_nil
    end
  end
end

private def build_app(dir : String) : {Int32, String}
  err = IO::Memory.new
  code, binary = Driver.build(File.join(dir, "app"), File.join(dir, "bin"), err)
  return {code, err.to_s} unless code == 0 && binary
  stdout = IO::Memory.new
  Process.run(binary, output: stdout, error: stdout)
  {code, stdout.to_s}
end

describe "programs of several files" do
  it "share one namespace, their libraries and their reopenings" do
    RULE_HOME || pending!("ponyc not found")
    with_tree({
      "app/main.spk" => "require \"./*\"\nactor Main\n  def self.new(env : Env)\n    env.out <~ print(\"\#{A.new._hidden} \#{String.one}\#{String.two} \#{Rand.new.int(1)}\")\n  end\nend\n",
      "app/a.spk"    => "require \"random\"\nrequire \"./b\"\nclass A\n  def _hidden : String\n    B.new.name\n  end\nend\nclass String\n  def self.one : String\n    \"1\"\n  end\nend\n",
      "app/b.spk"    => "require \"./a\"\nclass B\n  def name : String\n    \"b\"\n  end\n  def a : A\n    A.new\n  end\nend\nclass String\n  def self.two : String\n    \"2\"\n  end\nend\n",
    }) do |dir|
      build_app(dir).should eq({0, "b 12 0\n"})
    end
  end

  it "may not define a class method twice" do
    RULE_HOME || pending!("ponyc not found")
    text = "class String\n  def self.one : String\n    \"1\"\n  end\nend\n"
    with_tree({"app/main.spk" => "require \"./*\"\n#{MAIN_SPK}", "app/a.spk" => text, "app/b.spk" => text}) do |dir|
      build_app(dir)[1].should contain "b.spk:2:3: another file defines `String.one`"
    end
  end

  it "are told which file they forgot to require" do
    RULE_HOME || pending!("ponyc not found")
    with_tree({
      "app/main.spk"      => "actor Main\n  def self.new(env : Env)\n    a = A.new\n    b = Ball.new\n  end\nend\n",
      "app/a.spk"         => "class val A\nend\n",
      "app/toys/ball.spk" => "class Ball\nend\n",
    }) do |dir|
      text = build_app(dir)[1]
      text.should contain "`A` is in a file this program does not require: add `require \"./a\"`"
      text.should contain "add `require \"./toys/ball\"`"
    end
  end

  it "start in main.spk when a directory is given" do
    RULE_HOME || pending!("ponyc not found")
    with_tree({"app/start.spk" => MAIN_SPK}) do |dir|
      build_app(dir)[1].should contain "no main.spk in "
    end
  end
end

describe "packages end to end" do
  if PACKAGES_PONYC.nil?
    pending "puts the library's prelude in scope without a require (ponyc not found)"
  else
    it "puts the library's prelude in scope without a require" do
      with_tree({
        "lib/prelude/prelude.spk" => "primitive Greeting\n  def text : String\n    \"hi from prelude\"\n  end\nend\n",
        "app/main.spk"            => "actor Main\n  def self.new(env : Env)\n    env.out <~ print(Greeting.text)\n  end\nend\n",
      }) do |dir|
        old = ENV["SPARKLE_LIB"]?
        ENV["SPARKLE_LIB"] = File.join(dir, "lib")
        begin
          err = IO::Memory.new
          code, binary = Driver.build(File.join(dir, "app"), File.join(dir, "bin"), err)
          code.should eq(0), err.to_s
          stdout = IO::Memory.new
          Process.run(binary || raise("no binary"), output: stdout, error: err).success?.should be_true
          stdout.to_s.should eq "hi from prelude\n"
        ensure
          ENV["SPARKLE_LIB"] = old
        end
      end
    end
  end
end
