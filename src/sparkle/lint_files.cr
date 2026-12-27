require "./driver"
require "./linter"
require "./source_files"

module Sparkle
  # `sparkle lint`: names what is probably a mistake in files.
  class LintFiles
    def initialize(@output : IO = STDOUT, @err : IO = STDERR)
      @failed = false
    end

    # Prints a line for each finding in the .spk files that `paths` name or
    # hold, hidden ones apart. The files beside a named one are read too,
    # for the names they use. Returns 1 if there is a finding, or a file
    # cannot be read.
    def run(paths : Array(String)) : Int32
      files = SourceFiles.find(paths) { |path| failed "sparkle: #{path}: no such file or directory" }
      programs = files.compact_map { |file| parsed(file).try { |program| {file, program} } }
      return 1 if @failed
      findings = Linter.lint(programs, beside(paths, files))
      findings.each { |found| @output.puts "#{found.file}:#{found.line}:#{found.col}: #{found.text}" }
      findings.empty? ? 0 : 1
    end

    private def beside(paths : Array(String), files : Array(String)) : Array(Program)
      known = files.map { |file| File.expand_path(file) }.to_set
      directories = paths.select { |path| File.file?(path) }.map { |path| File.dirname(path) }.uniq!
      directories.flat_map { |directory| SourceFiles.under(directory) }.uniq!.compact_map do |file|
        next if known.includes?(File.expand_path(file))
        Parser.parse(File.read(file))
      rescue ParseError | File::Error | ArgumentError
      end
    end

    private def parsed(file : String) : Program?
      source = File.read(file)
      return failed "sparkle: #{file} is not UTF-8 text" unless source.valid_encoding?
      Parser.parse(source)
    rescue e : ParseError
      failed Driver.format_error(file, source || "", e).chomp
    rescue e : File::Error
      failed "sparkle: #{e.message}"
    end

    private def failed(message : String) : Nil
      @err.puts message
      @failed = true
      nil
    end
  end
end
