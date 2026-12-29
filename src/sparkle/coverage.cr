require "./ast"
require "./contracts"
require "./rules"

module Sparkle
  # Which methods of a program state a contract.
  class Coverage
    # A method that could state a contract; `label` is `Stack.push`, and
    # `clauses` where each clause that states one was written. `promises`
    # are those of its `guarantees` when it changes its object's fields, and
    # so owes one; nil when it does not.
    record Entry, file : String, line : Int32, col : Int32, label : String, clauses : Array({String, Int32, Int32}), promises : Array({String, Int32, Int32})? = nil do
      def stated? : Bool
        !clauses.empty?
      end

      # What the method leaves unsaid, for `--strict`; nil when nothing.
      def gap : String?
        return "#{label} states no contract" unless stated?
        "#{label} changes a field, and no `guarantees` says how" if promises.try(&.empty?)
      end

      # The entry, less the clauses written at `hollow`, which say nothing.
      def without(hollow : Array({String, Int32, Int32})) : Entry
        copy_with(clauses: clauses - hollow, promises: promises.try { |list| list - hollow })
      end
    end

    # The methods of Crystal's and Pony's collections that change them, less
    # any `!` or `?`.
    MUTATORS = %w[push pop shift unshift insert insert_at insert_if_absent update delete delete_at remove concat append clear reserve truncate set unset sort reverse swap]

    # The methods of `program`, read from `file`, that have something to
    # state, in order. Left out are:
    # - constructors;
    # - methods that cannot take a clause: abstract, `tag`, yielding and
    #   inline-only ones;
    # - a getter whose body is one expression, which the prover reads in
    #   place, and a setter that only assigns its argument;
    # - a method that cannot change its object and returns nothing, or a
    #   `String`, and a handler that does not change its actor's fields.
    def self.entries(file : String, program : Program) : Array(Entry)
      new(program).entries(file)
    end

    # `contracts: 3 of 8 methods state one`; nil when none could.
    def self.summary(entries : Array(Entry)) : String?
      return if entries.empty?
      "contracts: #{entries.count(&.stated?)} of #{entries.size} method#{"s" if entries.size > 1} state#{"s" if entries.size == 1} one"
    end

    @decls : Array(TypeDecl)
    @mutators : Set(String)

    def initialize(program : Program)
      @decls = program.items.select(TypeDecl)
      @mutators = @decls.flat_map(&.methods.select { |method| Contracts.changes?(method) }.map(&.name)).to_set.concat(MUTATORS)
    end

    def entries(file : String) : Array(Entry)
      @decls.flat_map do |decl|
        type = Rules.without_holders(decl.name)
        next [] of Entry if Rules.inline_only?(decl)
        decl.methods.select { |method| counts?(decl, method) }.map do |method|
          promises = places(method.guarantees.reject(&.cond.is_a?(Places)), file) if method.kind != "be" && changes_field?(decl, method)
          Entry.new(File.basename(file), method.name_line, method.name_col, "#{type}.#{method.name}", clauses(decl, method, file), promises)
        end
      end
    end

    private def counts?(decl : TypeDecl, m : Method) : Bool
      return false if m.self_recv || m.body.nil? || m.cap == "tag" || Contracts.yields?(m)
      return changes_field?(decl, m) if m.kind == "be"
      return !setter?(m) if Contracts.changes?(m)
      ret = m.ret
      Contracts.returns_value?(m) && !getter?(m) && !(ret.is_a?(NamedType) && ret.name == "String")
    end

    # Whether `m`, or a method of its type that it calls, assigns a field
    # or calls a method on one whose name says it changes its object.
    private def changes_field?(decl : TypeDecl, m : Method, seen : Set(String) = Set(String).new) : Bool
      return false unless seen.add?(m.name)
      called = Set(String).new
      changed = m.body.try &.any? do |stmt|
        Walk.find(stmt) do |e|
          called << e.name if e.is_a?(Call) && (e.recv.nil? || e.recv.is_a?(SelfRef))
          called << e.name if e.is_a?(Ident)
          changes_field?(e)
        end
      end
      return true if changed
      decl.methods.any? { |other| called.includes?(other.name) && changes_field?(decl, other, seen) }
    end

    private def changes_field?(e : Expr) : Bool
      case e
      when Assign, OpAssign then field?(e.target)
      when Binary           then e.op == "<<" && field?(e.left)
      when Call             then mutator?(e.name) && e.recv.try { |recv| field?(recv) } || false
      else                       false
      end
    end

    private def mutator?(name : String) : Bool
      Rules.mutating_name?(name) || @mutators.includes?(name) || @mutators.includes?(name.rstrip("!?"))
    end

    # Whether `e` is a field, or an element of one.
    private def field?(e : Expr) : Bool
      e.is_a?(IVarRef) || (e.is_a?(Index) && field?(e.recv))
    end

    # A handler cannot have `guarantees`, so the type's `maintains`, checked
    # after it, speaks for it, unless its name starts with `_`.
    private def clauses(decl : TypeDecl, m : Method, file : String) : Array({String, Int32, Int32})
      found = m.expects + m.guarantees
      found += decl.maintains if m.kind == "be" && !m.name.starts_with?('_')
      places(found, file)
    end

    # Where each of `clauses` was written.
    private def places(clauses : Array(Clause), file : String) : Array({String, Int32, Int32})
      clauses.map { |clause| (source = clause.source) ? {source.file, source.line, source.col} : {file, clause.line, clause.col} }
    end

    private def getter?(m : Method) : Bool
      m.params.empty? && m.expects.empty? && m.guarantees.empty? && m.body.try(&.size) == 1
    end

    private def setter?(m : Method) : Bool
      body = m.body || return false
      set = body[0]?
      return false unless body.size == 1 && m.params.size == 1 && set.is_a?(Assign) && m.expects.empty? && m.guarantees.empty?
      value = set.value
      set.target.is_a?(IVarRef) && value.is_a?(Ident) && value.name == m.params[0].name
    end
  end
end
