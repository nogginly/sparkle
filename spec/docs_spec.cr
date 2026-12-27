require "./spec_helper"

private DOCS_PONYC  = Sparkle::Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)
private DECLARATION = /\A(require|class|struct|actor|primitive|trait|interface|enum|alias|use)\b/

# A `crystal` code block in the language docs or the learning questions.
# `output` is the `text` block right after it: what the program prints.
# `proved` is the `prove` blocks below it, before the next `crystal` block:
# lines that `--prove`'s report, or what the build said, must contain.
# `sessions` are the `console` blocks below it, each run by `run_session`.
private class DocExample
  getter file : String
  getter line : Int32
  getter code : String
  property output : String? = nil
  property proved : String? = nil
  getter sessions = [] of String

  def initialize(@file, @line, @code)
  end
end

# The body of the fenced block that opens at `lines[i]`, and the index after it.
private def fenced(lines : Array(String), i : Int32) : {String, Int32}
  j = i + 1
  while j < lines.size && lines[j] != "```"
    j += 1
  end
  {lines[(i + 1)...j].join("\n") + "\n", j + 1}
end

private def doc_examples(path : String) : Array(DocExample)
  examples = [] of DocExample
  lines = File.read_lines(path)
  i = 0
  while i < lines.size
    case lines[i]
    when "```crystal"
      start = i + 1
      code, i = fenced(lines, i)
      example = DocExample.new(path, start, code)
      examples << example
      j = i
      while j < lines.size && lines[j].strip.empty?
        j += 1
      end
      example.output, i = fenced(lines, j) if lines[j]? == "```text"
    when "```prove"
      body, i = fenced(lines, i)
      if example = examples.last?
        example.proved = (example.proved || "") + body
      end
    when "```console"
      body, i = fenced(lines, i)
      examples.last?.try(&.sessions.<<(body))
    else
      i += 1
    end
  end
  examples
end

# A block that declares `Main` is a whole program. One that starts with a
# `require` or a declaration gets an empty `Main`. Anything else is statements, run in
# `Main.new` with `env` in scope.
private def doc_program(code : String) : String
  return code if code.includes?("actor Main")
  first = code.lines.map(&.strip).find { |line| !line.empty? && !line.starts_with?('#') } || ""
  return code + "\nactor Main\n  def self.new(env : Env)\n  end\nend\n" if first.matches?(DECLARATION)
  "actor Main\n  def self.new(env : Env)\n" + code.lines(chomp: false).map { |line| "    #{line}" }.join + "  end\nend\n"
end

# A block with a `describe` is a spec file. Its report must contain each line
# of the `text` block after it; without one, every example must pass.
private def check_spec(dir : String, example : DocExample) : Nil
  file = File.join(dir, "main_spec.spk")
  File.write(file, example.code)
  output, err = IO::Memory.new, IO::Memory.new
  code = inside(dir) { Sparkle::Driver.spec(["main_spec.spk"], output: output, err: err) }
  expected = example.output || return code.should(eq(0), output.to_s + err.to_s)
  report = output.to_s.lines.map(&.strip)
  expected.each_line { |line| (report + err.to_s.lines).should contain(line.strip) }
end

# Runs a `console` block in a new directory `app` holding the program as
# `main.spk`, with this checkout's `bin` first on the `PATH`. Its `$ ` lines are
# the commands, run in order by `bash`, and a `> ` line continues the command
# above it, as in a here-document. Every other line must appear in what the
# commands print, on standard output or standard error.
private def run_session(code : String, session : String) : Nil
  parent = File.join(Dir.tempdir, "sparkle-session-#{Process.pid}-#{Random.rand(1_000_000)}")
  dir = File.join(parent, "app")
  Dir.mkdir_p(dir)
  begin
    File.write(File.join(dir, "main.spk"), doc_program(code))
    lines = session.lines
    commands = lines.select { |line| line.starts_with?("$ ") || line.starts_with?("> ") }.map(&.[2..])
    output = IO::Memory.new
    path = "#{File.join(ROOT, "bin")}#{Process::PATH_DELIMITER}#{ENV["PATH"]?}"
    Process.run("bash", ["-c", commands.join("\n")], env: {"PATH" => path}, chdir: dir, output: output, error: output)
    said = output.to_s
    lines.reject { |line| line.starts_with?("$ ") || line.starts_with?("> ") || line.blank? }.each { |line| said.should contain(line) }
  ensure
    FileUtils.rm_rf(parent)
  end
end

# The files a page gives as `text` blocks that open with `# path.spk`, and
# the sessions in it, each command => the lines it prints.
private def project_page(path : String) : {Hash(String, String), Hash(String, Array(String))}
  files = {} of String => String
  sessions = {} of String => Array(String)
  File.read(path).scan(/^```text\n(.*?)^```$/m) do |match|
    if named = match[1].match(/\A# (\S+\.spk)\n/)
      files[named[1]] = named.post_match
    elsif match[1].starts_with?("$ ")
      match[1].split(/^\$ /m, remove_empty: true).each do |part|
        sessions[part.lines[0]] = part.lines[1..].reject(&.blank?)
      end
    end
  end
  {files, sessions}
end

describe "language docs" do
  it "runs the project on the projects page" do
    DOCS_PONYC || pending!("ponyc not found")
    Process.find_executable("z3") || pending!("z3 not found")
    files, sessions = project_page(File.join(ROOT, "skills", "sparkle", "reference", "projects.md"))
    files.size.should eq 4
    sessions.keys.should eq ["sparkle spec", "sparkle prove src --strict", "sparkle run src"]
    dir = File.tempname("project")
    begin
      files.each do |name, content|
        Dir.mkdir_p(File.dirname(File.join(dir, name)))
        File.write(File.join(dir, name), content)
      end
      sessions.each do |command, expected|
        output = IO::Memory.new
        Process.run(File.join(ROOT, "bin", "sparkle"), command.split[1..], chdir: dir, output: output, error: output).success?.should be_true, output.to_s
        expected.each { |line| output.to_s.lines.should contain(line) }
      end
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  files = (Dir.glob(File.join(ROOT, "skills", "sparkle", "**", "*.md")) + Dir.glob(File.join(ROOT, "learn", "**", "*.md"))).sort!
  files.each do |file|
    doc_examples(file).each do |example|
      name = "#{Path[file].relative_to(ROOT)}:#{example.line}"
      if DOCS_PONYC.nil?
        pending "checks #{name} (ponyc not found)"
        next
      end
      it "#{example.output ? "runs" : example.proved ? "proves" : "checks"} #{name}" do
        dir = File.join(Dir.tempdir, "sparkle-doc-#{Process.pid}-#{example.line}")
        Dir.mkdir_p(dir)
        begin
          next check_spec(dir, example) if example.code.matches?(/^describe /m)
          File.write(File.join(dir, "main.spk"), doc_program(example.code))
          err = IO::Memory.new
          if example.output || example.proved
            code, built = Sparkle::Driver.build(dir, File.join(dir, "bin"), err, prove: !example.proved.nil?)
            code.should eq(0), err.to_s
            binary = built || raise("no binary")
            if proved = example.proved
              said = File.read("#{binary}.prove.txt") + err.to_s
              proved.lines.reject(&.blank?).each { |line| said.should contain(line.chomp) }
            end
            expected = example.output || next
            stdout = IO::Memory.new
            Process.run(binary, output: stdout, error: err).success?.should be_true, err.to_s
            stdout.to_s.should eq expected
          else
            Sparkle::Driver.check(dir, err).should eq(0), err.to_s
          end
        ensure
          FileUtils.rm_rf(dir)
        end
      end
      example.sessions.each_with_index do |session, i|
        it "runs session #{i + 1} of #{name}" do
          Process.find_executable("z3") || pending!("z3 not found")
          run_session(example.code, session)
        end
      end
    end
  end
end
