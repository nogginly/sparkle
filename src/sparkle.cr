require "./sparkle/driver"
require "./sparkle/cap_stats"
require "./sparkle/format_files"
require "./sparkle/lint_files"

module Sparkle
  USAGE = <<-TXT
    usage:
      sparkle translate PATH                   print the lowered tree
      sparkle check PATH [--wrapping]          type-check without generating code;
                                               --wrapping lists the operations that wrap
      sparkle prove PATH [--strict]            prove the checks cannot fail (needs z3);
                                               --strict also fails when a method states no
                                               contract, and lists each one
      sparkle build PATH [-o DIR] [--release] [--prove] [--certificate FILE]
                                               compile; --release optimises the code
      sparkle run PATH [--release] [--prove] [-- args]
                                               build, then run the binary
        --release checks only `expects` clauses; add --contracts=all to keep all
        --prove leaves out the arithmetic checks prove shows cannot fail (needs z3);
        --certificate FILE also writes what the build relied on; --sign KEY signs it
      sparkle spec [PATH...] [-e TEXT] [--timeout SECONDS]
                                               run the examples in spec/**/*_spec.spk, or in
                                               PATH: a directory, a file, or FILE:LINE;
                                               -e runs those whose names contain TEXT
      sparkle format [PATH...] [--check]       lay out the .spk files in PATH (default .) in
                                               one way; --check only names those that
                                               would change; `-` reads standard input
      sparkle lint [PATH...]                   name what is probably a mistake in the .spk
                                               files in PATH (default .)
      sparkle verify-cert FILE [PATH] [--binary FILE] [--solver CMD] [--signers FILE]
                                               re-check a certificate against the sources
                                               at PATH (default .), with z3 or CMD
      sparkle sign-cert FILE KEY               add a signature by the SSH key KEY
      sparkle caps PATH...                     capability statistics
    PATH is a .spk file, or a directory holding main.spk; caps reads every .spk there
    translate, check, build and run take -D NAME, a build flag for ponyc,
    as `-D openssl_3.0.x` for the net package
    TXT

  module CLI
    def self.run(args : Array(String)) : NoReturn
      cmd = args.shift?
      args = defines(args)
      case cmd
      when "translate"   then exit translate(args)
      when "check"       then exit check(args)
      when "prove"       then exit prove(args)
      when "build"       then exit build(args)
      when "run"         then exit run_program(args)
      when "spec"        then exit spec(args)
      when "format"      then exit format(args)
      when "lint"        then exit lint(args)
      when "verify-cert" then exit verify_cert(args)
      when "sign-cert"   then exit args.size == 2 ? Driver.sign_cert(args[0], args[1]) : usage
      when "caps"        then exit caps(args)
      else
        STDERR.puts USAGE
        exit 2
      end
    rescue e : IO::Error
      raise e unless e.os_error == Errno::EPIPE
      exit CLOSED
    end

    # The status when whatever reads the output stops reading, as `head`
    # does: what a shell shows for a program that SIGPIPE ends.
    CLOSED = 141

    # Takes `-D NAME` and `-DNAME` out of the arguments before any `--`,
    # for every compiler session.
    private def self.defines(args : Array(String)) : Array(String)
      names = [] of String
      rest = [] of String
      split = args.index("--") || args.size
      i = 0
      while i < split
        arg = args[i]
        if arg == "-D"
          names << (args[i + 1]? || "")
          i += 1
        elsif arg.starts_with?("-D")
          names << arg[2..]
        else
          rest << arg
        end
        i += 1
      end
      Ponyc.defines = names.reject(&.empty?)
      rest + args[split..]
    end

    private def self.translate(args : Array(String)) : Int32
      return usage if args.size != 1
      code, text = Driver.tree_text(args[0], STDERR)
      print text if text
      code
    rescue e : File::Error
      STDERR.puts "sparkle: #{e.message}"
      1
    end

    private def self.build(args : Array(String)) : Int32
      out_dir = nil
      release = false
      all = false
      prove = false
      certificate = nil
      sign = nil
      paths = [] of String
      while arg = args.shift?
        case arg
        when "-o"              then out_dir = args.shift? || return usage
        when "--release"       then release = true
        when "--contracts=all" then all = true
        when "--prove"         then prove = true
        when "--certificate"   then certificate = args.shift? || return usage
        when "--sign"          then sign = args.shift? || return usage
        else                        paths << arg
        end
      end
      return usage unless paths.size == 1
      Driver.build(paths[0], out_dir, release: release, all_contracts: all, prove: prove, certificate: certificate, sign: sign)[0]
    end

    private def self.spec(args : Array(String)) : Int32
      name = nil
      timeout = SpecRunner::TIMEOUT
      paths = [] of String
      while arg = args.shift?
        case arg
        when "-e"        then name = args.shift? || return usage
        when "--timeout" then timeout = args.shift?.try(&.to_f?).try(&.seconds) || return usage
        else
          return usage if arg.starts_with?('-')
          paths << arg
        end
      end
      Driver.spec(paths, name, timeout)
    end

    private def self.format(args : Array(String)) : Int32
      check = !args.delete("--check").nil?
      return FormatFiles.new(check).filter(STDIN) if args == ["-"]
      return usage if args.any?(&.starts_with?('-'))
      FormatFiles.new(check).run(args.empty? ? ["."] : args)
    end

    private def self.lint(args : Array(String)) : Int32
      return usage if args.any?(&.starts_with?('-'))
      LintFiles.new.run(args.empty? ? ["."] : args)
    end

    private def self.run_program(args : Array(String)) : Int32
      split = args.index("--")
      program_args = split ? args[(split + 1)..] : [] of String
      own = split ? args[0, split] : args
      release = !own.delete("--release").nil?
      all = !own.delete("--contracts=all").nil?
      prove = !own.delete("--prove").nil?
      return usage unless own.size == 1
      Scratch.open("run") do |dir|
        code, binary = Driver.build(own[0], dir, release: release, all_contracts: all, prove: prove, reports: Driver::BIN_DIR)
        next code unless code == 0 && binary
        Process.run(File.expand_path(binary), program_args, input: Process::Redirect::Inherit, output: Process::Redirect::Inherit, error: Process::Redirect::Inherit).exit_code
      end
    end

    private def self.verify_cert(args : Array(String)) : Int32
      binary = nil
      signers = nil
      solver = "z3"
      paths = [] of String
      while arg = args.shift?
        case arg
        when "--binary"  then binary = args.shift? || return usage
        when "--solver"  then solver = args.shift? || return usage
        when "--signers" then signers = args.shift? || return usage
        else                  paths << arg
        end
      end
      return usage unless paths.size.in?(1, 2)
      Driver.verify_cert(paths[0], paths[1]? || ".", binary, solver, signers: signers)
    end

    private def self.check(args : Array(String)) : Int32
      wrapping = !args.delete("--wrapping").nil?
      args.size == 1 ? Driver.check(args[0], wrapping: wrapping) : usage
    end

    private def self.prove(args : Array(String)) : Int32
      strict = !args.delete("--strict").nil?
      args.size == 1 ? Driver.prove(args[0], strict: strict) : usage
    end

    private def self.caps(args : Array(String)) : Int32
      return usage if args.empty?
      entries = [] of {String, Program}
      args.each do |path|
        files = File.directory?(path) ? Dir.glob(File.join(path, "*.spk")).sort : [path]
        files.each do |file|
          source = File.read(file)
          begin
            entries << {file, Parser.parse(source)}
          rescue e : ParseError
            STDERR.print Driver.format_error(file, source, e)
            return 1
          end
        end
      end
      print CapStats.report(entries)
      0
    end

    private def self.usage : Int32
      STDERR.puts USAGE
      2
    end
  end
end

Sparkle::CLI.run(ARGV)
