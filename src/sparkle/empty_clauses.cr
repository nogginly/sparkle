require "./prover"

module Sparkle
  # Clauses that say nothing, and those that no call can satisfy.
  class Prover
    # A clause at `file:line:col`. `kind` is:
    # - `:impossible` for the first of the `expects` of a method, of the
    #   `guarantees` of a `trusted` one, or of the `maintains` of a type,
    #   that cannot all hold;
    # - `:hollow` for a `guarantees` or `maintains` that holds whatever the
    #   program does;
    # - `:known` for an `expects` that follows from what comes before it.
    #
    # `path` is the file as the program names it, for `Coverage`.
    record Empty, path : String, file : String, line : Int32, col : Int32, kind : Symbol, text : String

    # What z3 is asked of a clause: `kind` holds if `query` is proved.
    private record Question, group : Int32, kind : Symbol, empty : Empty?, query : Smt::Query

    @questions = [] of Question
    @sides : Array(String)? = nil

    # The empty clauses of the root package, in order. To be called after
    # `results`, which finds the helpers that cannot rely on `maintains`. A
    # clause the prover cannot model is passed over.
    def empty_clauses : Array(Empty)
      @questions.clear
      @root.each do |i|
        @path = @files[i]
        @file = File.basename(@path)
        @programs[i].items.each do |item|
          next if !item.is_a?(TypeDecl) || Rules.inline_only?(item)
          @decl = item
          ask_type(item) unless item.maintains.empty?
          item.methods.each { |method| ask_method(item, method) unless method.expects.empty? && method.guarantees.empty? }
        end
      end
      found
    ensure
      @sides = nil
      @silent = false
    end

    # The answers. A method whose starting facts already contradict each
    # other has nothing to report, and one whose `expects` do, only that.
    private def found : Array(Empty)
      answers = Smt.answer(@questions.map(&.query))
      proved = @questions.zip(answers).select { |_, answer| answer.verdict == :proved }.map(&.first)
      proved.group_by(&.group).values.flat_map do |list|
        next [] of Empty if list.any? { |question| question.kind == :broken }
        impossible = list.find { |question| question.kind == :impossible }
        (impossible ? [impossible] : list).compact_map(&.empty)
      end.uniq!.sort_by! { |empty| {empty.path, empty.line, empty.col} }
    end

    private def group : Int32
      @questions.last?.try { |question| question.group + 1 } || 0
    end

    private def ask_type(decl : TypeDecl) : Nil
      prepare(nil, decl.name)
      own = unshared(decl)
      decl.fields.each { |field| input("@#{field.name}", "f_#{field.name}", field.type, own.includes?(field.name)) }
      id = group
      name = Rules.without_holders(decl.name)
      decl.maintains.each { |clause| ask(id, :hollow, clause, "maintains #{clause.text} of #{name} says nothing: it always holds") }
      decl.maintains.each { |clause| assume(clause) }
      ask_false(id, :impossible, decl.maintains.first, "the maintains of #{name} cannot all hold")
    end

    # Asks first whether the `expects` say anything, then gives everything
    # the method may change a new value, unknown but for its type and the
    # `maintains` checked after the method, and asks it of the `guarantees`.
    private def ask_method(decl : TypeDecl, m : Method) : Nil
      label = "#{decl.name}.#{m.name}"
      prepare(m, label)
      starts(decl, m, label)
      id = group
      name = Rules.without_holders(label)
      ask_false(id, :broken, nil, "")
      m.expects.each do |clause|
        ask(id, :known, clause, "expects #{clause.text} already follows from the types, maintains and the clauses before it") unless clause.source
        assume(clause)
      end
      m.expects.first?.try { |clause| ask_false(id, :impossible, clause, "the expects of #{name} cannot all hold: what is proved of it means nothing") }
      @entry = @vars.dup
      anything(decl, m)
      m.guarantees.each { |clause| ask(id, :hollow, clause, "guarantees #{clause.text} of #{name} says nothing: it holds whatever the body does") unless clause.source }
      return unless m.trusted
      m.guarantees.each { |clause| assume(clause) }
      m.guarantees.first?.try { |clause| ask_false(id, :impossible, clause, "the guarantees of #{name} cannot all hold: it would always stop the program") }
    rescue Uncovered | Untranslatable | PathEnd
    end

    private def prepare(m : Method?, label : String) : Nil
      reset
      @method = m
      @label = label
      @silent = true
      @sides = nil
    end

    # Forgets all that a body of `m` could change. One that cannot change
    # its object may still do so through a parameter that leads to it.
    private def anything(decl : TypeDecl, m : Method) : Nil
      if mutates?(m) || m.self_recv || !m.params.all? { |param| plain_value?(param.type) }
        own = unshared(decl)
        decl.fields.each do |field|
          @vars.delete("@#{field.name}")
          input("@#{field.name}", "g_#{field.name}", field.type, own.includes?(field.name))
        end
        decl.maintains.each { |clause| assume(clause) } if maintained?(m)
      end
      m.params.each { |param| input(param.name, "h_#{param.name}", param.type, unshared_cap?(param.type)) if array?(param.type) }
      m.ret.try { |type| input("result", "result", type, unshared_cap?(type)) }
    end

    private def plain_value?(type : TypeNode?) : Bool
      return true if Smt.integer(type)
      type.is_a?(NamedType) && type.name.in?("Bool", "String", "F32", "F64", "Float32", "Float64")
    end

    # Asks whether `clause` holds from the facts so far, along with the
    # checks made on the way to its value, such as for overflow.
    private def ask(id : Int32, kind : Symbol, clause : Clause, text : String) : Nil
      before = @facts.dup
      sides = @sides = [] of String
      claim = bool(clause_term(clause.cond))
      added = @facts[before.size..].reject { |fact| sides.includes?(fact) }
      query = Smt::Query.new(@decls.dup, @definitions + before + added, conjunction(sides + [claim]), [] of String)
      @questions << Question.new(id, kind, empty(kind, clause, text), query)
    rescue Uncovered | Untranslatable
    ensure
      @sides = nil
      @facts = before if before
    end

    # Adds what the sum `e` in a clause checks when it runs to what `ask`
    # asks: that `result` fits its type, and that `divisor` is not zero.
    private def fits(e : Node, result : String, divisor : String? = nil) : Nil
      sides = @sides || return
      type = sum_type(e)
      raise Untranslatable.new if type.nil? || result.includes?(ELEMENT)
      sides << Smt.in_range(result, type)
      sides << "(not (= #{divisor} 0))" if divisor
    end

    # The integer type of a sum in a clause, which is that of any variable
    # or array size in it; nil when it has neither.
    private def sum_type(e : Node) : String?
      case e
      when Binary     then sum_type(e.left) || sum_type(e.right)
      when Unary      then sum_type(e.operand)
      when Paren, Old then sum_type(e.expr)
      when IVarRef    then @types["@#{e.name}"]?
      when Ident      then @types[e.name]? || getter_type(e.name)
      when Call
        return "USize" if e.name == "size" && e.recv
        getter_type(e.name) if e.recv.nil? || e.recv.is_a?(SelfRef)
      end
    end

    private def getter_type(name : String) : String?
      body = getter(name) || return
      @depth += 1
      begin
        sum_type(body)
      ensure
        @depth -= 1
      end
    end

    # Asks whether the facts so far contradict each other.
    private def ask_false(id : Int32, kind : Symbol, clause : Clause?, text : String) : Nil
      query = Smt::Query.new(@decls.dup, @definitions + @facts, "false", [] of String)
      @questions << Question.new(id, kind, clause.try { |found| empty(kind, found, text) }, query)
    end

    private def empty(kind : Symbol, clause : Clause, text : String) : Empty
      file, line, col, _ = position(clause)
      Empty.new(clause.source.try(&.file) || @path, file, line, col, kind, text)
    end
  end
end
