require "./aliases"
require "./parser"
require "./rules"
require "./lowerer"
require "./inliner"
require "./narrowing"
require "./equality"
require "./literals"
require "./contracts"
require "./frame_checks"
require "./packages"
require "./scratch"
require "./spec_runner"
require "./diagnostics"
require "./ponyc/compiler"
require "./ponyc/session"
require "./openssl"
require "./prover"
require "./elements"
require "./ordering"
require "./operators"
require "./first_message"
require "./frames"
require "./confined"
require "./unsaid"
require "./empty_clauses"
require "./coverage"
require "./certificate"

module Sparkle
  module Driver
    METHOD_WITHOUT_CALL = "can't reference a method without calling it"
    MAX_ROUNDS          = 50
    PONYC_RELATIVES     = [".tools/ponyc/bin/ponyc", "vendor/ponyc/build/release/ponyc"]
    INSTALLED_PONY_HOME = "lib/pony"
    INSTALLED_LIBRARY   = "share/sparkle/stdlib"

    # Formats a parse error as `file:line:col: message`, the source line and a caret.
    def self.format_error(path : String, source : String, err : ParseError) : String
      line = source.lines(chomp: true)[err.line - 1]? || ""
      "#{path}:#{err.line}:#{err.col}: #{err.message}\n#{line}\n#{Diagnostics.caret_padding(line, Math.max(err.col, 1))}^\n"
    end

    # The Pony installation whose standard library and runtime `build` uses:
    # the one holding `$SPARKLE_PONYC`, else `lib/pony` beside an installed
    # `bin/sparkle` (see `make install`), else the one holding the `ponyc`
    # found by `find_ponyc`.
    def self.find_pony_home(env_value : String? = ENV["SPARKLE_PONYC"]?, exe_path : String? = Process.executable_path, cwd : String = Dir.current) : String?
      if exe_path && (env_value.nil? || env_value.empty?)
        installed = File.join(File.dirname(File.dirname(File.expand_path(exe_path))), INSTALLED_PONY_HOME)
        return installed if File.directory?(File.join(installed, "packages", "builtin"))
      end
      find_ponyc(env_value, exe_path, cwd).try { |ponyc| File.dirname(File.dirname(ponyc)) }
    end

    # The Sparkle library's directory: `$SPARKLE_LIB`, else
    # `share/sparkle/stdlib` beside an installed `bin/sparkle`, else
    # `stdlib` searched upward from the executable and the working
    # directory. Nil when there is none.
    def self.find_library(env_value : String? = ENV["SPARKLE_LIB"]?, exe_path : String? = Process.executable_path, cwd : String = Dir.current) : String?
      return env_value if env_value && !env_value.empty?
      roots = [] of String
      if exe_path
        prefix = File.dirname(File.dirname(File.expand_path(exe_path)))
        installed = File.join(prefix, INSTALLED_LIBRARY)
        return installed if File.directory?(installed)
        roots << prefix
      end
      roots << File.expand_path(cwd)
      roots.each do |root|
        dir = root
        loop do
          candidate = File.join(dir, "stdlib")
          return candidate if File.directory?(candidate)
          parent = File.dirname(dir)
          break if parent == dir
          dir = parent
        end
      end
      nil
    end

    # Locates ponyc: `$SPARKLE_PONYC`, then `.tools/ponyc`, then the vendored
    # build, each searched upward from the executable and the working
    # directory, then `PATH`.
    def self.find_ponyc(env_value : String? = ENV["SPARKLE_PONYC"]?, exe_path : String? = Process.executable_path, cwd : String = Dir.current) : String?
      if env_value && !env_value.empty?
        return env_value
      end
      roots = [] of String
      if exe_path
        roots << File.dirname(File.dirname(File.expand_path(exe_path)))
      end
      roots << File.expand_path(cwd)
      PONYC_RELATIVES.each do |relative|
        roots.each do |root|
          dir = root
          loop do
            candidate = File.join(dir, relative)
            return candidate if File.file?(candidate) && File::Info.executable?(candidate)
            parent = File.dirname(dir)
            break if parent == dir
            dir = parent
          end
        end
      end
      Process.find_executable("ponyc")
    end

    # Everything `build` and `tree_text` need once the sources parse.
    # `files`, `sources` and `programs` hold the program's files and its
    # library packages'; `units` groups them, the program last.
    private record Project, files : Array(String), package : String, sources : Array(String), programs : Array(Program), units : Array(PackageSet::Unit), home : String, primed : Hash(String, Set(String)), predicates : Rules::Predicates, origins : Hash({String, Int32, Int32}, Inliner::Origin), libraries : Set(String)

    # Parses the Sparkle files at `path`, and the packages they require, and
    # finds ponyc; nil, with the reason on `err`, if either fails.
    private def self.load_project(path : String, err : IO, contracts : Bool = true, lower_contracts : Bool = true, drops : Drops? = nil) : Project?
      unless File.exists?(path)
        err.puts "sparkle: #{path}: no such file or directory"
        return
      end
      file = entry(path)
      unless File.exists?(file)
        err.puts "sparkle: no main.spk in #{path}: name the file the program starts in, as `#{File.join(path, "app.spk")}`"
        return
      end
      load_files(File.basename(File.dirname(File.expand_path(file))), err, contracts, lower_contracts, drops, &.load(file))
    end

    # Loads a program of the name `package` as the block asks a new
    # `PackageSet` to.
    private def self.load_files(package : String, err : IO, contracts : Bool = true, lower_contracts : Bool = true, drops : Drops? = nil, & : PackageSet -> _) : Project?
      home = find_pony_home
      unless home
        err.puts "sparkle: ponyc not found (set SPARKLE_PONYC, run `make ponyc`, or put ponyc on PATH)"
        return
      end
      set = PackageSet.new(find_library, contracts, home, lower_contracts, drops)
      begin
        yield set
      rescue e : PackageSet::Failure
        err.print format_error(e.file, e.source, e.error)
        return
      end
      files, sources, programs = set.files, set.sources, set.programs
      uses = programs.flat_map(&.items.select(RequireDecl).map(&.path))
      if OpenSSL.needed?(uses, Ponyc.defines)
        begin
          Ponyc.defines = Ponyc.defines + [OpenSSL.flag]
        rescue e : OpenSSL::Failure
          err.puts "sparkle: #{e.message}"
          return
        end
      end
      Project.new(files, package, sources, programs, set.units, home, Rules.primed_params(programs), Rules.enum_predicates(programs), set.origins, set.library_types)
    end

    # Lowers each package into its own tree: the root into the root's, and
    # each package it requires into one `packages` adds, before the
    # packages that require it, so their `use`s can name its key. Yields
    # the index of each file before lowering it.
    private def self.lower_units(packages : Ponyc::Packages, units : Array(PackageSet::Unit), files : Array(String), sources : Array(String), programs : Array(Program), calls : Hash(String, Set({Int32, Int32})), primed : Hash(String, Set(String)), predicates : Rules::Predicates, stub : Inliner? = nil, narrowing : Hash(UInt64, {Int32, Int32}) = {} of UInt64 => {Int32, Int32}, drops : Drops? = nil, & : Int32 -> Nil) : Nil
      keys = {} of String => String
      units.each_with_index do |unit, position|
        tree = if position == units.size - 1
                 packages.root
               else
                 key, added = packages.add(unit.name)
                 keys[unit.dir] = key
                 added
               end
        uses = (unit.implicit + unit.requires.values).map { |dir| keys[dir] } + unit.pony
        unit.files.each do |i|
          yield i
          lowerer = Lowerer.new(tree, calls[files[i]]? || Set({Int32, Int32}).new, primed, predicates).packages(uses)
          stub.try { |inliner| lowerer.stub(inliner.names, inliner.plain, inliner.probes) }
          lowerer.narrowing(narrowing).drops(drops)
          lowerer.lower(programs[i], files[i], sources[i])
        end
      end
    end

    private def self.lower_project(packages : Ponyc::Packages, project : Project, calls : Hash(String, Set({Int32, Int32})), & : Int32 -> Nil) : Nil
      lower_units(packages, project.units, project.files, project.sources, project.programs, calls, project.primed, project.predicates) { |i| yield i }
    end

    # The lowered tree of the package at `path`, as `build` compiles it,
    # printed as `ponyc --astmodule` prints one.
    def self.tree_text(path : String, err : IO) : {Int32, String?}
      project = load_project(path, err) || return {1, nil}
      current = 0
      begin
        calls = tree_calls(project) { |i| current = i }.calls
        text = Ponyc.tree_text(project.home) do |packages|
          lower_project(packages, project, calls) { |i| current = i }
        end
        {0, text}
      rescue e : ParseError
        err.print format_error(project.files[current], project.sources[current], e)
        {1, nil}
      end
    end

    # Type-checks the `.spk` file or package at `path` without generating
    # code, reporting errors as `build` does. With `wrapping`, a check that
    # passes also prints the root package's wrapping operations to `output`.
    # Returns the exit code.
    def self.check(path : String, err : IO = STDERR, wrapping : Bool = false, output : IO = STDOUT) : Int32
      project = load_project(path, err) || return 1
      listed = wrapping ? wrapping_of(project) : [] of Audit::Wrapping
      current = 0
      session = Ponyc::Session.new(project.home)
      begin
        rounds = tree_calls(session, project.units, project.files, project.sources, project.programs, project.primed, project.predicates, project.origins) { |i| current = i }
        calls, inliner = rounds.calls, rounds.inliner
        return 1 unless posts_match?(project, rounds, err) && signs_match?(project, rounds, err)
        ok, errors = session.verify do |packages|
          lower_project(packages, project, calls) { |i| current = i }
        end
        err.print Diagnostics.rewrite(errors, names: Rules.enum_names(project.programs), origins: inliner.origins, notes: inliner.notes, sources: project.files.zip(project.sources).to_h, pony_dirs: [File.join(project.home, "packages")])
        return 1 unless ok
        if wrapping
          listed.each { |op| output << op.file << ':' << op.line << ':' << op.col << ": wraps: " << op.op << '\n' }
          output << listed.size << " wrapping\n"
        end
        0
      rescue e : ParseError
        err.print format_error(project.files[current], project.sources[current], e)
        1
      ensure
        session.close
      end
    end

    # The wrapping operations in the root package's files, as written:
    # read before the rounds inline yielding methods into their callers.
    private def self.wrapping_of(project : Project) : Array(Audit::Wrapping)
      project.units.last.files.flat_map { |i| Audit.wrapping(project.files[i], project.programs[i]) }
    end

    # Proves what it can of the checks in the package at `path`, printing a
    # line per obligation and wrapping operation to `output`, then the
    # clauses that say nothing, and how many methods state a contract.
    # Returns 1 when a check may fail, a method's `expects` cannot all hold,
    # the solver gave up, or the program does not compile. With `strict`,
    # also lists the methods that state no contract, or that change a field
    # and state no `guarantees`, and returns 1 when
    # there are any, a `guarantees` or `maintains` that says nothing, or a
    # `trusted` method that need not be one or that uses no library.
    def self.prove(path : String, output : IO = STDOUT, err : IO = STDERR, strict : Bool = false) : Int32
      proof = proof(path, err, empties: true) || return 1
      output.print proof.text
      proof.empties.each { |empty| output.puts "#{empty.file}:#{empty.line}:#{empty.col}: #{empty.text}" }
      misplaced = proof.trusts.flat_map(&.problems(strict))
      misplaced.each { |line| output.puts line }
      hollow = proof.empties.select { |empty| empty.kind == :hollow }.map { |empty| {empty.path, empty.line, empty.col} }
      coverage = proof.coverage.map(&.without(hollow))
      Coverage.summary(coverage).try { |line| output.puts line }
      gaps = strict ? coverage.compact_map { |entry| entry.gap.try { |gap| "#{entry.file}:#{entry.line}:#{entry.col}: #{gap}" } } : [] of String
      gaps.each { |line| output.puts line }
      return 1 if proof.empties.any? { |empty| empty.kind == :impossible } || (strict && !(hollow.empty? && misplaced.empty?))
      gaps.empty? && proof.results.none?(&.verdict.in?(:counterexample, :unknown)) ? 0 : 1
    end

    # What `prove` found: its results, its report, the inliner's origins
    # for the positions it names, and the root package's files.
    # `all` lists every source file, and `coverage` the methods that could
    # state a contract. `empties` are the clauses that say nothing, if asked
    # for, and `trusts` the `trusted` methods.
    private record Proof, coverage : Array(Coverage::Entry), results : Array(Prover::Result), text : String, origins : Hash({String, Int32, Int32}, Inliner::Origin), files : Set(String), all : Array(String), empties : Array(Prover::Empty), trusts : Array(Prover::Trust)

    # Runs the prover on the package at `path`; nil, with the reason on
    # `err`, when the program does not compile or z3 cannot be run.
    private def self.proof(path : String, err : IO, empties : Bool = false) : Proof?
      project = load_project(path, err, lower_contracts: false) || return
      wrapping = wrapping_of(project)
      rules = Coverage.rules(project.files, project.programs)
      coverage = project.units.last.files.flat_map { |i| Coverage.entries(project.files[i], project.programs[i], rules) }
      current = 0
      session = Ponyc::Session.new(project.home)
      begin
        rounds = tree_calls(session, project.units, project.files, project.sources, project.programs, project.primed, project.predicates, project.origins) { |i| current = i }
        return unless posts_match?(project, rounds, err) && signs_match?(project, rounds, err)
        ok, errors = session.verify do |packages|
          lower_project(packages, project, rounds.calls) { |i| current = i }
        end
        unless ok
          err.print Diagnostics.rewrite(errors, names: Rules.enum_names(project.programs), origins: rounds.inliner.origins, notes: rounds.inliner.notes, sources: project.files.zip(project.sources).to_h, pony_dirs: [File.join(project.home, "packages")])
          return
        end
        receivers = Set({String, Int32, Int32}).new
        project.files.each_with_index do |file, i|
          each_call(project.programs[i]) { |position, _, _, bare| receivers << {file, *position} unless bare }
          sugar_calls(project.programs[i]) { |line, col| receivers << {file, line, col} }
        end
        types = session.check(receivers) do |packages|
          lower_project(packages, project, rounds.calls) { |i| current = i }
        end.types
        root = project.units.last.files
        Aliases.unfold(project.programs)
        prover = Prover.new(project.files, project.programs, root, types, project.libraries).collect
        results = prover.results
        trusts = prover.trusts(results)
        Proof.new(coverage, results, Rules.without_holders(ProofReport.text(results, wrapping, trusts)), rounds.inliner.origins, root.map { |i| project.files[i] }.to_set, project.files, empties ? prover.empty_clauses : [] of Prover::Empty, trusts)
      rescue e : ParseError
        err.print format_error(project.files[current], project.sources[current], e)
        nil
      rescue e : Smt::Failure
        err.puts "sparkle: #{e.message}"
        nil
      ensure
        session.close
      end
    end

    # Writes what `prove` says beside `binary`, or in `reports`, and returns
    # the path.
    private def self.write_report(proof : Proof, binary : String, reports : String?) : String
      reports ||= File.dirname(binary)
      Dir.mkdir_p(reports)
      File.join(reports, "#{File.basename(binary)}.prove.txt").tap { |path| File.write(path, proof.text) }
    end

    private def self.build_tree(project : Project, out_dir : String?, err : IO, release : Bool, drops : Drops? = nil) : {Int32, String?}
      current = 0
      begin
        rounds = tree_calls(project) { |i| current = i }
        calls, inliner = rounds.calls, rounds.inliner
        return {1, nil} unless posts_match?(project, rounds, err) && signs_match?(project, rounds, err)
        drops.try(&.origins = inliner.origins)
        out_dir ||= BIN_DIR
        Dir.mkdir_p(out_dir)
        ok, errors = Ponyc.compile_tree(out_dir, project.package, project.home, release) do |packages|
          lower_units(packages, project.units, project.files, project.sources, project.programs, calls, project.primed, project.predicates, drops: drops) { |i| current = i }
        end
        err.print Diagnostics.rewrite(errors, names: Rules.enum_names(project.programs), origins: inliner.origins, notes: inliner.notes, sources: project.files.zip(project.sources).to_h, pony_dirs: [File.join(project.home, "packages")])
        {ok ? 0 : 1, File.join(out_dir, project.package)}
      rescue e : ParseError
        err.print format_error(project.files[current], project.sources[current], e)
        {1, nil}
      end
    end

    private def self.tree_calls(project : Project, & : Int32 -> Nil) : Rounds
      session = Ponyc::Session.new(project.home)
      begin
        tree_calls(session, project.units, project.files, project.sources, project.programs, project.primed, project.predicates, project.origins) { |i| yield i }
      ensure
        session.close
      end
    end

    # The positions, per file, of the bare `x.name`s the type checker reports
    # as methods: lowers, type-checks and adds positions until none is new.
    # One `Ponyc::Session` serves every round, so the standard library is
    # loaded and checked once. Yields the index of each file before lowering it.
    def self.tree_calls(files : Array(String), sources : Array(String), programs : Array(Program), home : String, primed : Hash(String, Set(String)) = Rules.primed_params(programs), predicates : Rules::Predicates = Rules.enum_predicates(programs), & : Int32 -> Nil) : Hash(String, Set({Int32, Int32}))
      session = Ponyc::Session.new(home)
      begin
        unit = PackageSet::Unit.new(".", "main", (0...files.size).to_a, {} of String => String, [] of String, programs.flat_map(&.items.select(RequireDecl).map(&.path)).uniq!)
        tree_calls(session, [unit], files, sources, programs, primed, predicates) { |i| yield i }.calls
      ensure
        session.close
      end
    end

    # The field-or-method loop, which also inlines `yield` (see `Inliner`):
    # while a call with a block to a yielding method's name is undecided,
    # each round lowers the program stubbed, reads those calls' receiver
    # types, and inlines the ones that reach a yielding method. Then the
    # yielding methods are dropped and the rounds go on, unstubbed, until no
    # new call is found. A call on another undecided call's value waits for
    # it, and one that reaches no yielding method is settled only in a round
    # that copies nothing, as a copy may change its receiver's type. Programs
    # are changed in place.
    private def self.tree_calls(session : Ponyc::Session, units : Array(PackageSet::Unit), files : Array(String), sources : Array(String), programs : Array(Program), primed : Hash(String, Set(String)), predicates : Rules::Predicates, origins = {} of {String, Int32, Int32} => Inliner::Origin, & : Int32 -> Nil) : Rounds
      calls = Hash(String, Set({Int32, Int32})).new
      handled = Set({String, Int32, Int32}).new
      negated = {} of {String, Int32, Int32} => String
      clean = false
      inliner = Inliner.new(files, programs, origins)
      narrowing = Narrowing.new(files, programs)
      finished = !inliner.yielding?
      narrowing.stubbed = inliner.names unless finished
      narrowing.stand_ins = inliner.probes
      narrowing.apply({} of {String, Int32, Int32} => String) { |i| yield i }
      MAX_ROUNDS.times do
        sites = finished ? [] of Inliner::Site : inliner.sites
        receivers = sites.select(&.call.recv).map { |site| {site.file, site.call.name_line, site.call.name_col} }.to_set
        report = session.check(receivers, narrowing.positions) do |packages|
          lower_units(packages, units, files, sources, programs, calls, primed, predicates, finished ? nil : inliner, narrowing.probes) { |i| yield i }
        end
        found, types, handled, negated = report.errors, report.types, report.handled, report.negated
        inliner.probed(report.probes)
        clean = found.empty?
        grown = false
        found.each do |file, line, column, message|
          next unless message == METHOD_WITHOUT_CALL && files.includes?(file)
          grown = true if (calls[file] ||= Set({Int32, Int32}).new).add?({line, column})
        end
        decided = false
        ready_sites(inliner, sites, types).each do |group|
          next if decided
          group.each do |site, type|
            yield files.index(site.file) || 0
            decided = true if inliner.decide(site, type)
          end
        end
        narrowing.stubbed = finished ? Set(String).new : inliner.names
        narrowed = narrowing.apply(report.expressions) { |i| yield i }
        if !sites.empty? && !decided && !grown && !narrowed
          inliner.give_up(sites)
          decided = true
        end
        grown = true if decided
        if sites.empty? && !finished
          inliner.finish
          finished = true
          grown = true
        end
        grown = true if narrowed
        break unless grown
      end
      Rounds.new(calls, inliner, handled, negated, clean)
    end

    # The calls a round can decide, each with its receiver's type, last
    # first: those that may reach a yielding method, then the others. A call
    # on another undecided call's value is left out.
    private def self.ready_sites(inliner : Inliner, sites : Array(Inliner::Site), types : Hash({String, Int32, Int32}, String)) : Tuple(Array({Inliner::Site, String?}), Array({Inliner::Site, String?}))
      undecided = sites.map(&.call.as(Expr)).to_set
      ready = sites.reject { |site| site.call.recv.try(&.in?(undecided)) }.reverse!.map do |site|
        {site, site.call.recv ? types[{site.file, site.call.name_line, site.call.name_col}]? : nil}
      end
      ready.partition { |site, type| site.call.recv.nil? || inliner.reaches?(site, type) }
    end

    # What the field-or-method loop found: the method calls among bare
    # names, the inliner, the calls of its last round that reach a message
    # handler, the types of its negative literals that are unsigned, and
    # whether that round had no errors.
    private record Rounds, calls : Hash(String, Set({Int32, Int32})), inliner : Inliner, handled : Set({String, Int32, Int32}), negated : Hash({String, Int32, Int32}, String), clean : Bool

    # Whether every call that reaches a message handler is written with
    # `<~`, and every `<~` reaches one; reports each that is not on `err`. Decided
    # only when the last round type-checked cleanly; ponyc's own errors
    # come first otherwise.
    private def self.posts_match?(project : Project, rounds : Rounds, err : IO) : Bool
      return true unless rounds.clean
      ok = true
      project.files.each_with_index do |file, i|
        each_call(project.programs[i]) do |e, name, post, bare|
          origin = rounds.inliner.origins[{file, e[0], e[1]}]?
          message = rounds.handled.includes?({file, e[0], e[1]})
          next if message == post
          ok = false
          text = if post
                   "`<~` posts a message, and `#{name}` is a method: call it with `.`"
                 else
                   "`#{name}` is a message: post it with `#{bare ? "self " : ""}<~`"
                 end
          at_file, line, col = origin ? {origin.file, origin.line, origin.col} : {file, e[0], e[1]}
          index = project.files.index(at_file) || i
          err.print format_error(at_file, project.sources[index], ParseError.new(text, line, col))
        end
      end
      ok
    end

    # Whether no negative literal has an unsigned type, where Pony would
    # wrap it: `-1` as a `UInt8` is 255. Reports each in the project's
    # files on `err`; a call can carry a default from Pony's.
    private def self.signs_match?(project : Project, rounds : Rounds, err : IO) : Bool
      return true unless rounds.clean
      found = rounds.negated.compact_map do |(file, line, col), type|
        origin = rounds.inliner.origins[{file, line, col}]?
        file, line, col = origin.file, origin.line, origin.col if origin
        index = project.files.index(file) || next
        {index, line, col, PonyType.to_sparkle(NamedType.new(0, 0, type))}
      end
      found.uniq!.each do |index, line, col, type|
        err.print format_error(project.files[index], project.sources[index], ParseError.new("a negative number does not fit `#{type}`, which holds none below zero", line, col))
      end
      found.empty?
    end

    # Yields each call in `program`, a bare name included: the position of
    # its name, the name, whether it is written with `<~`, and whether it
    # has no receiver.
    private def self.each_call(program : Program, & : {Int32, Int32}, String, Bool, Bool -> Nil) : Nil
      program.items.each do |item|
        next unless item.is_a?(TypeDecl)
        exprs = item.methods.flat_map { |method| method.body || [] of Expr } + item.fields.compact_map(&.init)
        found = [] of Expr
        exprs.each do |stmt|
          Walk.find(stmt) do |e|
            found << e if e.is_a?(Call) || e.is_a?(Ident)
            false
          end
        end
        found.each do |e|
          case e
          when Call  then yield({e.name_line, e.name_col}, e.name, e.post, e.recv.nil?)
          when Ident then yield({e.line, e.col}, e.name, false, true)
          end
        end
      end
    end

    # The positions of `each` and `each_with_index` calls with a block, where
    # the loop they become calls `values()` or `pairs()` on the receiver.
    private def self.sugar_calls(program : Program, & : Int32, Int32 -> Nil) : Nil
      found = [] of Call
      program.items.each do |item|
        next unless item.is_a?(TypeDecl)
        item.methods.each do |method|
          (method.body || next).each do |stmt|
            Walk.find(stmt) do |e|
              found << e if e.is_a?(Call) && e.block && e.recv && e.name.starts_with?("each")
              false
            end
          end
        end
      end
      found.each { |call| yield call.line, call.col }
    end

    SPEC_DIR = "spec"

    # Where a build lands unless told otherwise.
    BIN_DIR = File.join(".sparkle", "bin")

    # Compiles the spec files that `paths` name, and runs their examples: a
    # directory's `*_spec.spk` files, a file, or the example at `FILE:LINE`;
    # `spec` when there are none. With `name`, only the examples whose names
    # contain it. Returns the exit code.
    def self.spec(paths : Array(String), name : String? = nil, timeout : Time::Span = SpecRunner::TIMEOUT, output : IO = STDOUT, err : IO = STDERR) : Int32
      lines = {} of String => Array(Int32)
      files = (paths.empty? ? [SPEC_DIR] : paths).flat_map do |path|
        if match = path.match(/\A(.+\.spk):(\d+)\z/)
          path = match[1]
          (lines[PackageSet.shown(File.expand_path(path))] ||= [] of Int32) << match[2].to_i
        end
        found = File.directory?(path) ? Dir.glob(File.join(path, "**", "*_spec.spk")).sort : [path]
        problem = File.exists?(path) ? (found.empty? ? "no *_spec.spk file in it" : nil) : "no such file or directory"
        if problem
          err.puts "sparkle: #{path}: #{problem}"
          return 1
        end
        found
      end
      specs = Specs.new
      project = load_files("spec", err, &.load(files.uniq { |file| File.expand_path(file) }, specs)) || return 1
      wanted = specs.examples.each_with_index.map { |example, i| {i, example} }.select do |_, example|
        (name.nil? || example.name.includes?(name)) && (lines[example.file]?.try(&.any?(&.in?(example.line..example.last))) != false)
      end.to_a
      if wanted.empty?
        err.puts "sparkle: no example #{specs.examples.empty? ? "in #{files.join(", ")}" : "matches"}"
        return 1
      end
      Scratch.open("spec") do |dir|
        code, binary = build_tree(project, dir, err, false)
        code == 0 && binary ? SpecRunner.new(binary, timeout).run(wanted, output) : code
      end
    end

    # The file a program at `path` starts in: `path`, or the `main.spk` of
    # the directory `path`.
    def self.entry(path : String) : String
      File.directory?(path) ? File.join(path, "main.spk") : path
    end

    # Compiles the `.spk` file or package at `path` with the linked-in Pony
    # compiler, against the standard library of the Pony installation found
    # by `find_pony_home`. It lowers to ponyc's AST. The code is unoptimised,
    # as with `crystal build`, unless `release` is set.
    # Every contract clause is checked, unless `release` is set and
    # `all_contracts` is not: then only `expects` is.
    # With `prove`, the arithmetic and conversion checks, and the checks of
    # `guarantees` and `maintains` clauses, that `prove` shows cannot fail
    # are left out (see `Drops`); the build says how many on
    # `err` and writes the report beside the binary, as `NAME.prove.txt`.
    # A `certificate` file implies `prove`, and receives what the build
    # relied on (see `Certificate`); `sign` names an SSH private key to
    # sign it with.
    # Returns the exit code and the binary's path, which lands in `out_dir`.
    # The report of `prove` goes to `reports` instead, when given.
    def self.build(path : String, out_dir : String?, err : IO = STDERR, release : Bool = false, all_contracts : Bool = false, prove : Bool = false, certificate : String? = nil, sign : String? = nil, reports : String? = nil) : {Int32, String?}
      drops = nil
      if certificate && File.directory?(certificate)
        err.puts "sparkle: --certificate takes a file; #{certificate} is a directory"
        return {1, nil}
      end
      if prove || certificate
        proof = proof(path, err) || return {1, nil}
        begin
          drops = Drops.new(Drops.find(proof.results, proof.origins), proof.files)
        rescue e : Smt::Failure
          err.puts "sparkle: #{e.message}"
          return {1, nil}
        end
      end
      project = load_project(path, err, contracts: all_contracts || !release, drops: drops) || return {1, nil}
      code, binary = build_tree(project, out_dir, err, release, drops)
      if proof && drops && code == 0 && binary
        report = write_report(proof, binary, reports)
        err.puts "sparkle: dropped #{drops.dropped} of #{drops.checks} arithmetic checks and #{drops.clauses_dropped} of #{drops.clause_checks} contract checks (see #{report})"
        if certificate
          flags = ["--prove"]
          flags << "--release" if release
          flags << "--contracts=all" if all_contracts
          flags.concat(Ponyc.defines.map { |name| "-D #{name}" })
          package = File.directory?(path) ? path : File.dirname(path)
          build = Certificate::Build.new(project.files, package, find_library, binary, flags, tools)
          Certificate.write(certificate, build, drops, proof.text, proof.trusts.map(&.to_s))
          if sign && (problem = Certificate.sign(certificate, sign))
            err.puts "sparkle: #{problem}"
            return {1, binary}
          end
          err.puts "sparkle: certificate in #{certificate}#{sign ? ", signed" : ""}"
        end
      end
      {code, binary}
    end

    # The versions of the tools a build used: `sparkle`'s commit, ponyc's
    # and z3's.
    private def self.tools : Hash(String, String)
      output = IO::Memory.new
      z3 = begin
        Process.run("z3", ["--version"], output: output, error: Process::Redirect::Close)
        output.to_s[/\d+\.\d+\.\d+[^\s\[]*/]?
      rescue File::NotFoundError | IO::Error
        nil
      end
      {"ponyc" => Certificate::PONYC, "sparkle" => Certificate::SPARKLE, "z3" => z3 || "unknown"}
    end

    # Adds to the certificate in `file` a signature by the SSH private key
    # `key`. Returns the exit code.
    def self.sign_cert(file : String, key : String, err : IO = STDERR) : Int32
      if problem = Certificate.sign(file, key)
        err.puts "sparkle: #{problem}"
        return 1
      end
      err.puts "sparkle: signed #{file}"
      0
    end

    # Checks the certificate in `file` against the sources of the package
    # at `path` (see `Certificate.verify`), deriving the proof again with
    # this `sparkle`. Returns the exit code.
    def self.verify_cert(file : String, path : String = ".", binary : String? = nil, solver : String = "z3", output : IO = STDOUT, signers : String? = nil) : Int32
      package = File.directory?(path) ? path : File.dirname(path)
      library = find_library
      derive = -> do
        err = IO::Memory.new
        proof = proof(path, err) || return err.to_s.lines.first?.try(&.sub(/^sparkle: /, "")) || "the sources do not compile"
        Certificate.derived(Drops.find(proof.results, proof.origins), proof.all, package, library, proof.trusts.map(&.to_s))
    rescue e : Smt::Failure
      e.message || "z3 failed"
      end
      files = -> do
        PackageSet.new(library).load(entry(path)).files
    rescue e : PackageSet::Failure | File::Error
      e.message || "the sources cannot be read"
      end
      Certificate.verify(file, package, library, binary, solver, output, signers, derive, files)
    end
  end
end
