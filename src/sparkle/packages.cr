require "./parser"
require "./class_methods"
require "./contracts"
require "./inherited"
require "./specs"

module Sparkle
  # The Sparkle sources of one build, parsed: the program, which is a file
  # and every file it reaches by a relative `require`; the library packages
  # those files require, and theirs; and the library's `prelude`, which every
  # other package requires without saying so. Packages come before the
  # packages that require them, so the program is last.
  class PackageSet
    # A package, or the program: its directory, the name its Pony key is made
    # from, the indexes of its files, each `require` path that names a
    # library package with that package's directory, the directories it
    # requires without saying so, and the Pony packages it requires.
    record Unit, dir : String, name : String, files : Array(Int32), requires : Hash(String, String), implicit : Array(String), pony : Array(String) = [] of String

    # What loading a package's files has found so far.
    private record Loading, paths = Set(String).new, files = [] of Int32, libraries = [] of {String, Int32, RequireDecl}

    # A failure to load, at a position in a file.
    class Failure < Exception
      getter file : String
      getter source : String
      getter error : ParseError

      def initialize(@file, @source, @error)
        super(@error.message)
      end
    end

    getter files = [] of String
    getter sources = [] of String
    getter programs = [] of Program
    getter units = [] of Unit

    @inherited = Inherited.new
    @state = {} of String => Symbol
    @names = Set(String).new
    @class_methods = {} of String => ClassMethods::Table
    @holders = Hash(String, Int32).new(0)
    @prelude : String? = nil
    @in_prelude = false

    PONY_DECLARATION  = /^(?:class|actor|primitive|struct|interface|trait|type)(?: (?:val|ref|iso|box|tag|trn))? ([A-Z][A-Za-z0-9_]*)/m
    ALWAYS_REOPENABLE = %w[builtin collections]

    @pony_types = {} of String => Set(String)

    # `library` is the Sparkle library's directory, if any, and `pony_home`
    # the Pony installation whose packages' types a class may reopen. Every
    # contract clause is kept when `contracts` is set, otherwise only
    # `expects`. With `lower_contracts` unset, the clauses stay on their
    # methods, unlowered, for `sparkle prove`. The checks of the clauses
    # `drops` names as proved are left out.
    def initialize(@library : String?, @contracts : Bool = true, @pony_home : String? = nil, @lower_contracts : Bool = true, @drops : Drops? = nil)
    end

    # Loads the program that starts in `file`, and every library package it
    # requires. Raises `Failure` at the first file that does not parse, or
    # at a `require` that finds nothing or closes a cycle of packages.
    def load(file : String) : self
      load([File.expand_path(file)])
    end

    # Loads the spec files `files` as one program, giving their examples to
    # `specs`, and adds the `Main` that runs them.
    def load(files : Array(String), @specs : Specs) : self
      load(files.map { |file| File.expand_path(file) })
    end

    @specs : Specs? = nil

    private def load(files : Array(String)) : self
      dir = File.dirname(files[0])
      if (library = @library) && (prelude = PackageSet.package_dir(File.join(library, "prelude"))) && prelude != dir
        @in_prelude = true
        visit(prelude, PackageSet.spk_files(prelude), [] of String)
        @in_prelude = false
        @prelude = prelude
      end
      visit(dir, files, [] of String)
      self
    end

    # The `.spk` files directly in `dir`, sorted.
    def self.spk_files(dir : String) : Array(String)
      Dir.glob(File.join(dir, "*.spk")).sort
    end

    # `dir`, expanded, if it holds `.spk` files.
    def self.package_dir(dir : String) : String?
      expanded = File.expand_path(dir)
      File.directory?(expanded) && !spk_files(expanded).empty? ? expanded : nil
    end

    # The files the relative `require` of `path` names, from a file in `dir`.
    def self.required_files(path : String, dir : String) : Array(String)
      base = File.expand_path(path.rchop("**").rchop('*'), dir)
      case path
      when .ends_with?("/**") then Dir.glob(File.join(base, "**", "*.spk")).sort
      when .ends_with?("/*")  then spk_files(base)
      else
        [path.ends_with?(".spk") ? base : "#{base}.spk", File.join(base, "#{File.basename(base)}.spk")].select { |file| File.file?(file) }.first(1)
      end
    end

    # Loads the package in `dir` made of `files` and what they require;
    # `chain` is the packages being loaded.
    private def visit(dir : String, files : Array(String), chain : Array(String)) : Nil
      @state[dir] = :loading
      loading = Loading.new
      files.each { |file| read(file, loading) }
      if (specs = @specs) && chain.empty? && !@in_prelude
        program = Parser.parse(specs.main)
        Contracts.support(program)
        loading.files << add("spec", specs.main, program)
      end
      requires = {} of String => String
      pony = [] of String
      loading.libraries.each do |path, index, item|
        target = library_dir(path)
        unless target
          fail(index, item, unknown(path, @files[index])) unless pony_package?(path)
          pony << path
          next
        end
        requires[path] = target
        case @state[target]?
        when :loading then fail(index, item, "packages require each other: #{(chain + [dir, target]).map { |each| File.basename(each) }.join(" -> ")}")
        when nil      then visit(target, PackageSet.spk_files(target), chain + [dir])
        end
      end
      finish(dir, loading.files, requires, pony.uniq)
    end

    # Parses `file` into the package being loaded, after the files it
    # requires, and notes the libraries it requires.
    private def read(file : String, loading : Loading) : Nil
      return unless loading.paths.add?(file)
      index = parse(file)
      @programs[index].items.each do |item|
        next unless item.is_a?(RequireDecl)
        path = item.path
        if path.starts_with?("./") || path.starts_with?("../")
          found = PackageSet.required_files(path, File.dirname(file))
          fail(index, item, missing(path, File.dirname(file))) if found.empty?
          found.each { |each| read(each, loading) }
        elsif path.includes?('*')
          fail(index, item, "a library is required by its name, without `*`: a wildcard is for your own files, as in \"./shapes/*\"")
        else
          loading.libraries << {path, index, item}
        end
      end
      loading.files << index
    end

    # Whether Pony's standard library, or a directory in `$PONYPATH`, has
    # the package `path`; assumed when the library is not known.
    private def pony_package?(path : String) : Bool
      home = @pony_home || return true
      roots = [File.join(home, "packages")] + (ENV["PONYPATH"]? || "").split(':', remove_empty: true)
      roots.any? { |root| File.directory?(File.join(root, path)) }
    end

    private def unknown(path : String, file : String) : String
      own = PackageSet.required_files("./#{path}", File.dirname(File.expand_path(file)))
      "no library is named \"#{path}\"#{own.empty? ? "" : ": for your own file, write `require \"./#{path}\"`"}"
    end

    private def missing(path : String, dir : String) : String
      full = File.expand_path(path, dir)
      if !path.includes?('*') && File.directory?(full)
        "can't find file \"#{path}\": it is a directory with no `#{File.basename(full)}.spk`. For every file in it, write `require \"#{path.rchop('/')}/*\"`"
      else
        "can't find file \"#{path}\"#{path.includes?('*') ? ": no .spk files match" : ""}"
      end
    end

    # Applies the rules that need a whole package's names to its files, and
    # adds it.
    private def finish(dir : String, indexes : Array(Int32), requires : Hash(String, String), pony : Array(String)) : Nil
      own = ClassMethods::Table.new
      indexes.each do |index|
        at(index) { ClassMethods.split(@programs[index], own, @holders) }
        mark_reopenings(@programs[index], index, ALWAYS_REOPENABLE + pony)
      end
      @class_methods[dir] = own
      visible = (requires.values + [@prelude].compact).reduce(own) { |all, each| ClassMethods.merge(all, @class_methods[each]? || ClassMethods::Table.new) }
      checked = false
      indexes.each do |index|
        at(index) { ClassMethods.point(@programs[index], visible) }
      end
      inherit(indexes)
      indexes.each do |index|
        next at(index) { Contracts.validate(@programs[index], @files[index]) } unless @lower_contracts
        checked = at(index) { Contracts.apply(@programs[index], @files[index], all: @contracts, drops: @drops) } || checked
      end
      Contracts.support(@programs[indexes.first]) if checked && !indexes.empty?
      implicit = (prelude = @prelude) && !@in_prelude ? [prelude] : [] of String
      @units << Unit.new(dir, unique_name(dir), indexes, requires, implicit, pony)
      @state[dir] = :done
    end

    # Gives the package's types the clauses they take from what they include.
    private def inherit(indexes : Array(Int32)) : Nil
      current = indexes[0]? || return
      @inherited.apply(indexes.map { |index| @files[index] }, indexes.map { |index| @programs[index] }) { |i| current = indexes[i] }
      @drops.try(&.origins = origins)
    rescue e : ParseError
      raise Failure.new(@files[current], @sources[current], e) if current
      raise e
    end

    # Where the clauses that types take were written (see `Inherited`).
    def origins : Hash({String, Int32, Int32}, Inliner::Origin)
      @inherited.origins
    end

    # The names of the types that the program takes from the libraries it
    # requires, Pony's packages included.
    def library_types : Set(String)
      root = @units.last? || return Set(String).new
      own = root.files.flat_map { |index| @programs[index].items.select(TypeDecl).map(&.name) }
      found = root.pony.reduce(Set(String).new) { |all, package| all.concat(pony_types(package)) }
      @units.each do |unit|
        next if unit == root || unit.dir == @prelude
        unit.files.each { |index| found.concat(@programs[index].items.select(TypeDecl).map(&.name)) }
      end
      found.subtract(own)
    end

    # Marks each class named after a type of the Pony `packages` as a
    # reopening, and checks that it and every module hold only methods.
    private def mark_reopenings(program : Program, index : Int32, packages : Array(String)) : Nil
      names = packages.reduce(Set(String).new) { |all, package| all.concat(pony_types(package)) }
      program.items.each do |item|
        next unless item.is_a?(TypeDecl)
        item.reopens = item.kind == "class" && names.includes?(item.name)
        next unless Rules.inline_only?(item)
        what = item.reopens ? "a reopened Pony type" : "a module"
        item.fields.first?.try { |field| fail(index, field, "#{what} cannot have fields") }
        item.methods.find(&.self_recv).try { |method| fail(index, method, "#{what} cannot have constructors") }
        item.maintains.first?.try { |clause| fail(index, clause, "#{what} cannot have `maintains`") }
      end
    end

    # The names of the types the Pony package `name` declares, read from
    # its sources.
    private def pony_types(name : String) : Set(String)
      @pony_types[name] ||= begin
        found = Set(String).new
        if home = @pony_home
          Dir.glob(File.join(home, "packages", name, "*.pony")).each do |file|
            File.read(file).scan(PONY_DECLARATION) { |match| found << match[1] }
          end
        end
        found
      end
    end

    private def parse(file : String) : Int32
      source = File.read(file)
      shown = PackageSet.shown(file)
      begin
        program = Parser.parse(source)
        if specs = @specs
          specs.take(program, shown)
        elsif at = program.spec
          raise ParseError.new("this belongs in a spec file: run it with `sparkle spec`", at.line, at.col)
        end
      rescue e : ParseError
        raise Failure.new(shown, source, e)
      end
      add(shown, source, program)
    end

    private def add(shown : String, source : String, program : Program) : Int32
      @files << shown
      @sources << source
      @programs << program
      @files.size - 1
    end

    # The directory of the library's package `path`, or nil when it names
    # one of Pony's.
    private def library_dir(path : String) : String?
      @library.try { |library| PackageSet.package_dir(File.join(library, path)) }
    end

    # Runs the block, whose errors are in the file `index`.
    private def at(index : Int32, &)
      yield
    rescue e : ParseError
      raise Failure.new(@files[index], @sources[index], e)
    end

    private def fail(index : Int32, at : Node, message : String) : NoReturn
      raise Failure.new(@files[index], @sources[index], ParseError.new(message, at.line, at.col))
    end

    private def unique_name(dir : String) : String
      base = File.basename(dir).downcase.gsub(/[^a-z0-9_]/, "_")
      name = base
      count = 1
      until @names.add?(name)
        count += 1
        name = "#{base}_#{count}"
      end
      name
    end

    # `file` relative to the working directory when it is inside it.
    def self.shown(file : String) : String
      return file unless Path[file].absolute?
      relative = Path[file].relative_to(Dir.current).to_s
      relative.starts_with?("..") ? file : relative
    end
  end
end
