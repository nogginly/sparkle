require "./driver"
require "./formatter"

module Sparkle
  # `sparkle format`: formats files in place, or checks that they are.
  class FormatFiles
    # `check` only names the files that would change.
    def initialize(@check : Bool = false, @output : IO = STDOUT, @err : IO = STDERR)
      @failed = false
    end

    # Formats the .spk files that `paths` name or hold, hidden ones and
    # hidden directories apart, and names those that change. Returns 1 if a
    # file cannot be formatted or, under `check`, would change.
    def run(paths : Array(String)) : Int32
      paths.flat_map { |path| files(path) }.uniq!.each { |file| format(file) }
      @failed ? 1 : 0
    end

    # Writes the formatted text of `input` to the output, or nothing if it
    # cannot be formatted. Returns the exit code.
    def filter(input : IO) : Int32
      source = input.gets_to_end
      text = formatted("stdin", source) || return 1
      return text == source ? 0 : 1 if @check
      @output.print text
      0
    end

    private def files(path : String) : Array(String)
      return Dir.glob(File.join(path, "**", "*.spk")).sort!.map { |file| path == "." ? file.lchop("./") : file } if File.directory?(path)
      return [path] if File.file?(path)
      failed "sparkle: #{path}: no such file or directory"
      [] of String
    end

    private def format(file : String) : Nil
      source = File.read(file)
      text = formatted(file, source)
      return if text.nil? || text == source
      if @check
        failed "sparkle: #{file} is not formatted"
      else
        File.write(file, text)
        @output.puts "Format #{file}"
      end
    rescue e : File::Error
      failed "sparkle: #{e.message}"
    end

    private def formatted(file : String, source : String) : String?
      return failed "sparkle: #{file} is not UTF-8 text" unless source.valid_encoding?
      Formatter.format(source)
    rescue e : ParseError
      failed Driver.format_error(file, source, e).chomp
    rescue e : Formatter::Fault
      failed "sparkle: #{file} is left as it is, by a fault in `sparkle format`: #{e.message}"
    end

    private def failed(message : String) : Nil
      @err.puts message
      @failed = true
      nil
    end
  end
end
