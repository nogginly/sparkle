require "./ast"
require "./contracts"
require "./rules"

module Sparkle
  # Which methods of a program state a contract.
  class Coverage
    # A method that could state a contract; `label` is `Stack.push`, and
    # `clauses` where each clause that states one was written. `changes` are
    # the fields that it changes, and so owes a `guarantees` for; `promises`
    # are the fields that each of its `guarantees` names, by where it was
    # written, and `listed` those that its `modifies` does.
    record Entry, file : String, line : Int32, col : Int32, label : String, clauses : Array({String, Int32, Int32}), changes : Set(String), promises : Hash({String, Int32, Int32}, Set(String)), listed : Set(String) do
      def stated? : Bool
        !clauses.empty?
      end

      # What the method leaves unsaid, for `--strict`; nil when nothing.
      def gap : String?
        return "#{label} states no contract" unless stated?
        return if changes.empty?
        return "#{label} changes a field, and no `guarantees` says how" if promises.empty?
        silent = changes.to_a - promises.values.flat_map(&.to_a) - listed.to_a
        "#{label} changes #{Coverage.names(silent)}, and no clause names #{silent.size == 1 ? "it" : "them"}" unless silent.empty?
      end

      # The entry, less the clauses written at `hollow`, which say nothing.
      def without(hollow : Array({String, Int32, Int32})) : Entry
        copy_with(clauses: clauses - hollow, promises: promises.reject(hollow))
      end
    end

    # The methods of Crystal's and Pony's collections that change them, less
    # any `!` or `?`, and besides those named `…_in_place`.
    MUTATORS = %w[push pop shift unshift insert insert_at insert_if_absent update delete delete_at remove concat append clear reserve truncate set unset swap]

    # The methods of `program`, read from `file`, that have something to
    # state, in order. Left out are:
    # - constructors;
    # - methods that cannot take a clause: abstract, `tag`, yielding and
    #   inline-only ones;
    # - a getter whose body is one expression, which the prover reads in
    #   place, and a setter that only assigns its argument;
    # - a method that cannot change its object and returns nothing, or a
    #   `String`, and a handler that does not change its actor's fields.
    #
    # `rules` are those of the types that the methods may return.
    def self.entries(file : String, program : Program, rules = rules([file], [program])) : Array(Entry)
      new(program, rules).entries(file)
    end

    # Where each `maintains` of a type was written, by the type's name.
    alias Rule = Hash(String, Array({String, Int32, Int32}))

    # The rules of the types of `programs`, read from `files`.
    def self.rules(files : Array(String), programs : Array(Program)) : Rule
      found = Rule.new
      programs.each_with_index do |program, i|
        program.items.each do |item|
          found[item.name] = places(item.maintains, files[i]) if item.is_a?(TypeDecl) && !item.maintains.empty?
        end
      end
      programs.each &.items.each do |item|
        next if !item.is_a?(AliasDecl) || found.has_key?(item.name)
        places = returned(item.type, found)
        found[item.name] = places unless places.empty?
      end
      found
    end

    # Where the rule of `type`, or of the type that it is an optional of,
    # was written.
    def self.returned(type : TypeNode?, rules : Rule) : Array({String, Int32, Int32})
      if type.is_a?(UnionType)
        some = type.types.reject { |each| each.is_a?(NamedType) && each.name.in?("Nil", "None") }
        type = some.size == 1 ? some[0] : nil
      end
      (type.is_a?(NamedType) ? rules[type.name]? : nil) || [] of {String, Int32, Int32}
    end

    # `contracts: 3 of 8 methods state one`; nil when none could.
    def self.summary(entries : Array(Entry)) : String?
      return if entries.empty?
      "contracts: #{entries.count(&.stated?)} of #{entries.size} method#{"s" if entries.size > 1} state#{"s" if entries.size == 1} one"
    end

    # `@a`, `@a and @b`, or `@a, @b and @c`.
    def self.names(fields : Array(String)) : String
      names = fields.map { |field| "@#{field}" }
      names.size > 1 ? "#{names[..-2].join(", ")} and #{names.last}" : names.join
    end

    @decls : Array(TypeDecl)
    @mutators : Set(String)

    def initialize(program : Program, @rules : Rule)
      @decls = program.items.select(TypeDecl)
      @mutators = @decls.flat_map(&.methods.select { |method| Contracts.changes?(method) }.map(&.name)).to_set.concat(MUTATORS)
    end

    def entries(file : String) : Array(Entry)
      @decls.flat_map do |decl|
        type = Rules.without_holders(decl.name)
        next [] of Entry if Rules.inline_only?(decl)
        decl.methods.select { |method| counts?(decl, method) }.map do |method|
          entry(decl, method, "#{type}.#{method.name}", file)
        end
      end
    end

    private def entry(decl : TypeDecl, m : Method, label : String, file : String) : Entry
      changes = m.kind == "be" ? Set(String).new : changed(decl, m)
      listed = Set(String).new
      promises = {} of {String, Int32, Int32} => Set(String)
      m.guarantees.each do |clause|
        cond = clause.cond
        if cond.is_a?(Places)
          listed.concat(cond.items.compact_map { |item| field(item) })
        else
          promises[Coverage.place(clause, file)] = fields(decl, cond)
        end
      end
      Entry.new(File.basename(file), m.name_line, m.name_col, label, clauses(decl, m, file), changes, promises, listed)
    end

    private def counts?(decl : TypeDecl, m : Method) : Bool
      return false if m.self_recv || m.body.nil? || m.cap == "tag" || Contracts.yields?(m)
      return !changed(decl, m).empty? if m.kind == "be"
      return !setter?(m) if Contracts.changes?(m)
      ret = m.ret
      Contracts.returns_value?(m) && !getter?(m) && !(ret.is_a?(NamedType) && ret.name == "String")
    end

    # The fields that `m`, or a method of its type that it calls, assigns, or
    # calls a method on whose name says it changes its object.
    private def changed(decl : TypeDecl, m : Method) : Set(String)
      found = Set(String).new
      each_reached(decl, m.body) { |e| changed_field(e).try { |name| found << name } }
      found
    end

    # The fields that `cond` reads, itself or through methods of `decl`.
    private def fields(decl : TypeDecl, cond : Expr) : Set(String)
      found = Set(String).new
      each_reached(decl, [cond] of Expr) { |e| found << e.name if e.is_a?(IVarRef) }
      found
    end

    # Gives the block each expression of `body` and of the methods of `decl` that it
    # calls on this object, each method once.
    private def each_reached(decl : TypeDecl, body : Array(Expr)?, &found : Expr ->) : Nil
      bodies = [body] of Array(Expr)?
      seen = Set(String).new
      until bodies.empty?
        bodies.pop.try &.each do |stmt|
          Walk.find(stmt) do |e|
            found.call(e)
            name = own_call(e)
            decl.methods.each { |other| bodies << other.body if other.name == name && !other.self_recv } if name && seen.add?(name)
            false
          end
        end
      end
    end

    # The name of the method that `e` may call on this object.
    private def own_call(e : Expr) : String?
      case e
      when Ident then e.name
      when Call  then e.name if e.recv.nil? || e.recv.is_a?(SelfRef)
      end
    end

    # The field that `e` changes, itself or an element of it.
    private def changed_field(e : Expr) : String?
      case e
      when Assign, OpAssign then field(e.target)
      when Binary           then field(e.left) if e.op == "<<"
      when Call             then e.recv.try { |recv| field(recv) } if mutator?(e.name)
      end
    end

    private def mutator?(name : String) : Bool
      Rules.mutating_name?(name) || name.ends_with?("_in_place") || @mutators.includes?(name) || @mutators.includes?(name.rstrip("!?"))
    end

    # The name of the field that `e` is, or is an element of.
    private def field(e : Expr) : String?
      case e
      when IVarRef then e.name
      when Index   then field(e.recv)
      end
    end

    # A handler cannot have `guarantees`, so the type's `maintains`, checked
    # after it, speaks for it, unless its name starts with `_`. That of the
    # type that a method returns speaks for the method.
    private def clauses(decl : TypeDecl, m : Method, file : String) : Array({String, Int32, Int32})
      found = m.expects + m.guarantees
      found += decl.maintains if m.kind == "be" && !m.name.starts_with?('_')
      Coverage.places(found, file) + Coverage.returned(m.ret, @rules)
    end

    # Where each of `clauses` was written.
    def self.places(clauses : Array(Clause), file : String) : Array({String, Int32, Int32})
      clauses.map { |clause| place(clause, file) }
    end

    def self.place(clause : Clause, file : String) : {String, Int32, Int32}
      (source = clause.source) ? {source.file, source.line, source.col} : {file, clause.line, clause.col}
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
