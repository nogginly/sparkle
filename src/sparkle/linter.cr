require "./ast"
require "./contracts"
require "./coverage"
require "./rules"

module Sparkle
  # Finds code that compiles and is probably a mistake (spec, *Lint*). It
  # reads syntax trees as they were parsed, and knows no types: where a
  # finding would rest on one, there is none.
  class Linter
    record Finding, file : String, line : Int32, col : Int32, text : String

    # Private methods that Pony's runtime calls.
    RUNTIME = %w[_init _final _event_notify _serialise_space _serialise _deserialise]
    SAME    = %w[== != < > <= >= && ||]
    FLOATS  = %w[Float32 Float64 F32 F64]
    # Methods of Pony's types that give the same answer twice.
    STEADY = %w[size empty?]
    # Methods that do nothing with the value of their block.
    LOOPS = %w[each each_with_index times loop]

    # Code that runs together, a method's or an example's: every expression
    # in it, its clauses' included, and the updates such as `n += 1` whose
    # value nothing uses.
    private class Unit
      getter all = [] of Expr
      getter dropped = Set(UInt64).new

      def initialize(body : Array(Expr), clauses : Array(Clause) = [] of Clause, value : Bool = false)
        body.each { |e| add(e) }
        clauses.each { |clause| add(clause.cond) }
        drop(body, value)
        @all.each { |e| drop_inside(e) }
      end

      # The names the unit calls or reads, less any `=`, `!` or `?`.
      getter names : Set(String) do
        found = Set(String).new
        @all.each do |e|
          case e
          when Call, Ident, AmpMethod, FieldRead, PredicatePattern then found << Linter.bare(e.name)
          end
        end
        found
      end

      # The locals that the unit reads: `later()` reads `later`.
      def locals_read : Set(String)
        reads(Ident) + @all.select(Call).select(&.recv.nil?).map(&.name).to_set
      end

      # The variables of kind `T` that the unit reads, by name: a target
      # that is only written is not read.
      def reads(kind : T.class) : Set(String) forall T
        written = Set(UInt64).new
        @all.each do |e|
          written << e.target.object_id if e.is_a?(Assign) || (e.is_a?(OpAssign) && @dropped.includes?(e.object_id))
        end
        @all.select(T).reject { |e| written.includes?(e.object_id) }.map(&.name).to_set
      end

      # A `modifies` reads its indices, and not what it lists.
      private def add(e : Expr) : Nil
        return e.items.each { |item| add(item.args[0]) if item.is_a?(Index) } if e.is_a?(Places)
        Walk.find(e) do |inner|
          @all << inner
          clauses(inner).each { |clause| add(clause.cond) }
          false
        end
      end

      private def clauses(e : Expr) : Array(Clause)
        case e
        when While, Lambda then e.maintains
        when Checkpoint    then e.clauses
        when Call          then e.block.try(&.maintains) || [] of Clause
        else                    [] of Clause
        end
      end

      private def drop(body : Array(Expr), value : Bool) : Nil
        body.each_with_index { |e, i| drop(e) unless value && i == body.size - 1 }
      end

      # Marks the updates in `e`, whose value nothing uses.
      private def drop(e : Expr) : Nil
        @dropped << e.object_id if e.is_a?(OpAssign)
        bodies(e).each { |body| drop(body, value: false) }
      end

      private def drop_inside(e : Expr) : Nil
        case e
        when While then drop(e.body, value: false)
        when Call  then e.block.try { |block| drop(block.body, value: !LOOPS.includes?(e.name)) }
        else            bodies(e).each { |body| drop(body, value: true) }
        end
      end

      private def bodies(e : Expr) : Array(Array(Expr))
        case e
        when If              then [e.then_, e.else_].compact
        when Case            then e.whens.map(&.body) + [e.else_].compact
        when Begin           then [e.body, e.rescue_body, e.ensure_body].compact
        when Lambda, Recover then [e.body]
        else                      [] of Array(Expr)
        end
      end
    end

    # A name less any `=`, `!` or `?`.
    def self.bare(name : String) : String
      name.rstrip("=!?")
    end

    # What is found in `files`, each a path and its program, in order. A
    # name used in `others`, such as a named file's neighbours, is used.
    def self.lint(files : Array({String, Program}), others : Array(Program) = [] of Program) : Array(Finding)
      new(files.map(&.last) + others).lint(files)
    end

    def initialize(programs : Array(Program))
      @findings = [] of Finding
      @file = ""
      @decls = programs.flat_map(&.items.select(TypeDecl)).as(Array(TypeDecl))
      @methods = {} of UInt64 => Unit
      @rest = {} of UInt64 => Unit
      @decls.each { |decl| read(decl) }
      @cases = programs.flat_map { |program| cases(program.items) }.map { |example| Unit.new(example.body) }.as(Array(Unit))
      @named = @decls.map(&.name).to_set.as(Set(String))
      @used_in = Hash(String, Set(UInt64)).new { |hash, name| hash[name] = Set(UInt64).new }
      each_unit { |unit| unit.names.each { |name| @used_in[name] << unit.object_id } }
      @fields_read = Set(String).new
      each_unit { |unit| unit.all.each { |e| @fields_read << e.name if e.is_a?(FieldRead) } }
      @decls.each { |decl| @fields_read.concat(fields_read(decl)) if decl.kind.in?("trait", "module") || decl.reopens }
      @floats = floats.as(Set(String))
      @checking = checking.as(Set(String))
      @steady, @changing = Set(String).new(STEADY), Set(String).new
      @decls.flat_map(&.methods).each { |method| (Contracts.changes?(method) || method.kind == "be" ? @changing : @steady) << method.name }
    end

    def lint(files : Array({String, Program})) : Array(Finding)
      files.each do |path, program|
        @file = path
        first = @findings.size
        program.items.select(TypeDecl).each { |decl| type(decl) }
        cases(program.items).each { |example| example(example) }
        @findings[first..] = @findings[first..].uniq!.sort_by! { |found| {found.line, found.col} }
      end
      @findings
    end

    private def read(decl : TypeDecl) : Nil
      decl.methods.each do |method|
        @methods[method.object_id] = Unit.new(method.body || [] of Expr, method.expects + method.guarantees, value: !method.ret.nil?)
      end
      values = decl.fields.compact_map(&.init) + decl.constants.map(&.value) + decl.methods.flat_map(&.params.compact_map(&.default))
      @rest[decl.object_id] = Unit.new(values, decl.maintains, value: true)
    end

    private def each_unit(&) : Nil
      @methods.each_value { |unit| yield unit }
      @rest.each_value { |unit| yield unit }
      @cases.each { |unit| yield unit }
    end

    private def cases(items : Array(Node)) : Array(SpecCase)
      items.flat_map do |item|
        case item
        when SpecCase  then [item]
        when SpecGroup then cases(item.items)
        else                [] of SpecCase
        end
      end
    end

    private def fields_read(decl : TypeDecl) : Set(String)
      units = decl.methods.map { |method| @methods[method.object_id] } << @rest[decl.object_id]
      units.map(&.reads(IVarRef)).reduce(Set(String).new) { |all, names| all.concat(names) }
    end

    # Every name declared a float, which may differ from itself.
    private def floats : Set(String)
      params = @decls.flat_map(&.methods).flat_map(&.params).select { |param| float?(param.type) }.map(&.name)
      fields = @decls.flat_map(&.fields).select { |field| float?(field.type) }.map(&.name)
      made = @decls.flat_map(&.methods).select { |method| float?(method.ret) }.map(&.name)
      locals = [] of String
      each_unit { |unit| unit.all.each { |e| locals << e.target.as(Ident).name if e.is_a?(Assign) && e.target.is_a?(Ident) && (float?(e.type) || e.value.is_a?(FloatLit)) } }
      (params + fields + made + locals).map(&.lchop('@')).to_set
    end

    private def float?(type : TypeNode?) : Bool
      type.is_a?(NamedType) && FLOATS.includes?(type.name)
    end

    # The methods that hold an expectation, or call one that does.
    private def checking : Set(String)
      found = Set(String).new
      loop do
        size = found.size
        @decls.each { |decl| decl.methods.each { |method| found << Linter.bare(method.name) if checks?(@methods[method.object_id], found) } }
        return found if found.size == size
      end
    end

    private def checks?(unit : Unit, helpers : Set(String)) : Bool
      unit.names.any? { |name| name.starts_with?("expect_") || helpers.includes?(name) } || unit.all.any?(Expectation)
    end

    private def type(decl : TypeDecl) : Nil
      read = fields_read(decl) + @fields_read
      decl.fields.each do |field|
        name = field.name.lchop('@')
        found(field, "`@#{name}` is never read") unless read.includes?(name)
      end
      decl.methods.each do |method|
        unit = @methods[method.object_id]
        found(method.name_line, method.name_col, "`#{method.name}` is never called") if uncalled?(decl, method, unit)
        locals(unit, method.params.map(&.name).to_set)
        unit.all.each { |e| repeated(e, unit) }
      end
      @rest[decl.object_id].tap { |unit| unit.all.each { |e| repeated(e, unit) } }
    end

    # A method that a trait from elsewhere may call is left alone.
    private def uncalled?(decl : TypeDecl, m : Method, unit : Unit) : Bool
      return false if m.body.nil? || !m.name.starts_with?('_') || RUNTIME.includes?(m.name)
      return false unless decl.includes.all? { |type| type.is_a?(NamedType) && @named.includes?(type.name) }
      users = @used_in[Linter.bare(m.name)]? || return true
      users.all? { |id| id == unit.object_id }
    end

    private def locals(unit : Unit, params : Set(String)) : Nil
      read = unit.locals_read
      seen = Set(String).new
      unit.all.select(Assign).each do |e|
        target = e.target
        next if !target.is_a?(Ident) || target.name.starts_with?('_') || params.includes?(target.name) || made?(e)
        next if read.includes?(target.name) || !seen.add?(target.name)
        found(target, "`#{target.name}` is never read")
      end
    end

    # Whether `e` is part of `a, b = …`: a name there may only fill a place.
    private def made?(e : Assign) : Bool
      [e.target, e.value].any? { |side| Walk.find(side) { |inner| inner.is_a?(Ident) && inner.name.starts_with?("spk_d") } }
    end

    # The same thing twice, and a branch that holds nothing.
    private def repeated(e : Expr, unit : Unit) : Nil
      case e
      when Binary
        found(e, "both sides of this `#{e.op}` are the same") if SAME.includes?(e.op) && Node.alike?(e.left, e.right) && steady?(e.left) && !expected?(e, unit)
      when Ternary
        found(e, "both branches of this `? :` are the same") if Node.alike?(e.then_, e.else_)
      when If
        other = e.else_
        if e.then_.empty? || other.try(&.empty?)
          found(e, "this `#{word(e)}` has a branch with nothing in it")
        elsif other && Node.alike?(e.then_, other)
          found(e, "both branches of this `#{word(e)}` are the same")
        end
      end
    end

    private def word(e : If) : String
      e.is_elsif ? "elsif" : e.negate ? "unless" : "if"
    end

    # Whether `e` gives the same value each time, as far as names tell.
    private def steady?(e : Expr) : Bool
      Walk.find(e) do |inner|
        case inner
        when Ident, IVarRef, FieldRead
          name = inner.name.lchop('@')
          @floats.includes?(name) || @changing.includes?(name)
        when Call
          inner.post || !inner.block.nil? || @floats.includes?(inner.name) || @changing.includes?(inner.name) || !@steady.includes?(inner.name)
        when Assign, OpAssign, Yield, Consume, FloatLit then true
        else                                                 false
        end
      end.nil?
    end

    # Whether `e` is what an example tests, as `(a == a).should be_true`.
    private def expected?(e : Expr, unit : Unit) : Bool
      unit.all.any? { |outer| outer.is_a?(Expectation) && Walk.find(outer, &.same?(e)) }
    end

    private def example(example : SpecCase) : Nil
      unit = Unit.new(example.body)
      locals(unit, Set(String).new)
      unit.all.each { |e| repeated(e, unit) }
      return if example.pending
      if done = example.done
        found(example, "`#{done}` is never used: the example does not wait for it, so leave out `|#{done}|`") unless unit.all.any? { |e| e.is_a?(Ident) && e.name == done }
      end
      waits = !example.done.nil?
      found(example, "this example tests nothing: it has no `should` or `expect_…`") unless waits || checks?(unit, @checking)
    end

    private def found(at : Node, text : String) : Nil
      found(at.line, at.col, text)
    end

    private def found(line : Int32, col : Int32, text : String) : Nil
      @findings << Finding.new(@file, line, col, text)
    end
  end
end
