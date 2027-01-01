require "spec"
require "file_utils"
require "../src/sparkle/driver"
require "../src/sparkle/cap_stats"

ROOT = File.expand_path("..", __DIR__)

RULE_HOME = Sparkle::Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT).try { |ponyc| File.dirname(File.dirname(ponyc)) }

# Pins one translation rule: the lowerer builds the tree ponyc parses from `pony`.
# `calls` holds the positions of the bare `x.name`s that are method calls.
# Pending when ponyc is not found.
def rule(sparkle : String, pony : String, calls : Set({Int32, Int32}) = Set({Int32, Int32}).new) : Nil
  program = Sparkle::Parser.parse(sparkle)
  Sparkle::ClassMethods.point(program, Sparkle::ClassMethods.split(program))
  primed = Sparkle::Rules.primed_params([program])
  predicates = Sparkle::Rules.enum_predicates([program])
  lowers_as(program, sparkle, pony, calls, primed, predicates)
end

# The paths `program` requires.
private def requires(program : Sparkle::Program) : Array(String)
  program.items.select(Sparkle::RequireDecl).map(&.path)
end

# Lowers `sparkle` and returns the tree text. Pending when ponyc is not found.
def lower(sparkle : String) : String
  home = RULE_HOME || pending!("ponyc not found")
  program = Sparkle::Parser.parse(sparkle)
  Sparkle::ClassMethods.point(program, Sparkle::ClassMethods.split(program))
  primed = Sparkle::Rules.primed_params([program])
  predicates = Sparkle::Rules.enum_predicates([program])
  Sparkle::Ponyc.tree_text(home) { |packages| Sparkle::Lowerer.new(packages.root, Set({Int32, Int32}).new, primed, predicates).packages(requires(program)).lower(program, "main.spk", sparkle) }
end

# Asserts that the lowerer builds the tree ponyc parses from `pony`.
# Pending when ponyc is not found.
def lowers_as(program : Sparkle::Program, sparkle : String, pony : String, calls : Set({Int32, Int32}) = Set({Int32, Int32}).new, primed : Hash(String, Set(String)) = Hash(String, Set(String)).new, predicates : Sparkle::Rules::Predicates = Sparkle::Rules::Predicates.new) : Nil
  home = RULE_HOME || pending!("ponyc not found")
  dir = File.tempname("rule")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.pony"), pony)
    lowered = Sparkle::Ponyc.tree_text(home) { |packages| Sparkle::Lowerer.new(packages.root, calls, primed, predicates).packages(requires(program)).lower(program, "main.spk", sparkle) }
    lowered.should eq Sparkle::Ponyc.parse_text(dir, home)
  ensure
    FileUtils.rm_rf(dir)
  end
end

def lex(source : String) : Array(Sparkle::Token)
  Sparkle::Lexer.new(source).tokenize
end

# The support declarations a package gets with its first contract or
# checked operator: the FFI uses, and `_SpkContract`.
SUPPORT_USES = <<-PONY
  use @fprintf[I32](stream: Pointer[U8] tag, fmt: Pointer[U8] tag, ...)
  use @pony_os_stderr[Pointer[U8]]()
  use @exit[None](status: I32)

  PONY

SUPPORT = <<-'PONY'

  primitive _SpkContract
    fun fail(message: String) =>
      @fprintf(@pony_os_stderr(), "%s\n".cstring(), message.cstring())
      @exit(I32(1))

    fun keep(value: Any val) =>
      None

    fun absurd[_SpkT](): _SpkT^ =>
      _SpkContract.fail("unreachable code was reached")
      _SpkContract.absurd[_SpkT]()

    fun add[_SpkT: Integer[_SpkT] val](a: _SpkT, b: _SpkT, at: String): _SpkT =>
      let c = a.addc(b)
      if c._2 then _SpkContract.fail(at + ": arithmetic overflow") end
      c._1

    fun sub[_SpkT: Integer[_SpkT] val](a: _SpkT, b: _SpkT, at: String): _SpkT =>
      let c = a.subc(b)
      if c._2 then _SpkContract.fail(at + ": arithmetic overflow") end
      c._1

    fun mul[_SpkT: Integer[_SpkT] val](a: _SpkT, b: _SpkT, at: String): _SpkT =>
      let c = a.mulc(b)
      if c._2 then _SpkContract.fail(at + ": arithmetic overflow") end
      c._1

    fun div[_SpkT: Integer[_SpkT] val](a: _SpkT, b: _SpkT, at: String): _SpkT =>
      if b == (b - b) then _SpkContract.fail(at + ": division by zero") end
      let c = a.divc(b)
      if c._2 then _SpkContract.fail(at + ": arithmetic overflow") end
      c._1

    fun rem[_SpkT: Integer[_SpkT] val](a: _SpkT, b: _SpkT, at: String): _SpkT =>
      if b == (b - b) then _SpkContract.fail(at + ": division by zero") end
      let c = a.remc(b)
      if c._2 then _SpkContract.fail(at + ": arithmetic overflow") end
      c._1

    fun neg[_SpkT: Integer[_SpkT] val](a: _SpkT, at: String): _SpkT =>
      let c = (a - a).subc(a)
      if c._2 then _SpkContract.fail(at + ": arithmetic overflow") end
      c._1

    fun convert[_SpkS: (Integer[_SpkS] val & Number), _SpkD: (Integer[_SpkD] val & Number)](x: _SpkS, at: String): _SpkD =>
      let r = _SpkD.from[_SpkS](x)
      if (_SpkS.from[_SpkD](r) != x) or ((x < (x - x)) != (r < (r - r))) then _SpkContract.fail(at + ": arithmetic overflow") end
      r

    fun convert_float[_SpkS: (FloatingPoint[_SpkS] val & Number), _SpkD: (Integer[_SpkD] val & Number)](x: _SpkS, at: String): _SpkD =>
      let r = _SpkD.from[_SpkS](x)
      if x.nan() or (_SpkS.from[_SpkD](r) != x.trunc()) then _SpkContract.fail(at + ": arithmetic overflow") end
      r

  PONY

# Runs the block in `dir`, with this checkout's compiler and library, which
# are otherwise looked for upward from the working directory.
def inside(dir : String, & : -> T) : T forall T
  tools = {
    "SPARKLE_PONYC" => Sparkle::Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT),
    "SPARKLE_LIB"   => File.join(ROOT, "stdlib"),
  }
  saved = tools.keys.to_h { |name| {name, ENV[name]?} }
  tools.each { |name, value| ENV[name] = value }
  Dir.cd(dir) { yield }
ensure
  saved.try &.each { |name, value| ENV[name] = value }
end

# Asserts that `sparkle prove` gives each line of `source` that ends in
# `# proved`, `# counterexample` or `# not covered` that one verdict for
# the clause or check there. `run` is `Main`'s body.
def judges(source : String, run : String = "None") : Nil
  RULE_HOME || pending!("ponyc not found")
  Process.find_executable("z3") || pending!("z3 not found")
  dir = File.tempname("elements")
  Dir.mkdir_p(dir)
  begin
    path = File.join(dir, "p.spk")
    File.write(path, "#{source}\nactor Main\n  def self.new(env : Env)\n    #{run}\n  end\nend\n")
    output = IO::Memory.new
    err = IO::Memory.new
    Driver.prove(path, output, err)
    err.to_s.should eq ""
    found = verdicts(output.to_s)
    expected = source.lines.each_with_index.to_a.compact_map do |line, i|
      line[/# (proved|counterexample|not covered)\z/, 1]?.try { |verdict| {i + 1, [verdict]} }
    end
    expected.should_not be_empty
    expected.map { |line, _| {line, found[line]? || [] of String} }.should eq expected
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def verdicts(report : String) : Hash(Int32, Array(String))
  found = Hash(Int32, Array(String)).new { |hash, key| hash[key] = [] of String }
  report.each_line do |line|
    place = line[/\Ap\.spk:(\d+):/, 1]? || next
    next if line.includes?(" says nothing") || line.includes?(" already follows")
    verdict = line.includes?(": not covered: ") ? "not covered" : line[/: (proved|counterexample|unknown)(?:[,;].*)?\z/, 1]?
    found[place.to_i] |= [verdict] if verdict
  end
  found
end
