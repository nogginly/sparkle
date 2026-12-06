require "./ast"
require "./rules"
require "./contracts"
require "./smt"

module Sparkle
  # Proves, one method at a time, that a package's checks cannot fail
  # (docs/spike-prove.md). A method assumes its `expects` and its type's
  # `maintains`; each checked operation, `guarantees` and `maintains` it
  # must establish becomes an `Obligation`, a query for z3.
  class Prover
    # One thing to prove at a place: `query` is nil when the prover cannot
    # model it, and `reason` says why.
    record Obligation, file : String, line : Int32, col : Int32, what : String, query : Smt::Query?, names : Hash(String, String), reason : String? = nil

    # An obligation and its answer: `:proved`, `:counterexample`, `:unknown`
    # or `:not_covered`, with the inputs' values for a counterexample.
    record Result, obligation : Obligation, verdict : Symbol, values : Array({String, String})

    # A wrapping operation, `&+` or a Pony conversion, listed for an audit.
    record Wrapping, file : String, line : Int32, col : Int32, op : String

    getter obligations = [] of Obligation
    getter wrapping = [] of Wrapping

    # A construct the prover cannot model; the walk of its method stops.
    class Uncovered < Exception
      getter node : Node

      def initialize(@node : Node, message : String)
        super(message)
      end
    end

    # A clause that cannot be turned into a term.
    class Untranslatable < Exception
    end

    # The path being walked has ended, at a `return` or `raise`.
    class PathEnd < Exception
    end

    # A branch's walk: the variables at its end, the facts it added, and
    # its value; nil when every path through it ended.
    private record Arm, vars : Hash(String, Term), facts : Array(String), value : Term?

    private record Term, text : String, int : Bool

    @file = ""
    @decl : TypeDecl? = nil
    @decls = [] of String
    @facts = [] of String
    @vars = {} of String => Term
    @entry = {} of String => Term
    @inputs = {} of String => String
    @types = {} of String => String
    @counter = 0
    @clause = false
    @result : Term? = nil
    @method : Method? = nil
    @label = ""

    @path = ""
    @named = {} of String => TypeDecl

    # `receivers` holds the printed receiver type of each call, by the
    # file, line and column of its method name, as a type-check round
    # reports it.
    def initialize(@files : Array(String), @programs : Array(Program), @root : Array(Int32), @receivers = {} of {String, Int32, Int32} => String)
      @programs.each do |program|
        program.items.each { |item| @named[item.name] = item if item.is_a?(TypeDecl) }
      end
    end

    # Collects the obligations of every method in the root package.
    def collect : self
      @root.each do |i|
        @path = @files[i]
        @file = File.basename(@path)
        @programs[i].items.each do |item|
          next if !item.is_a?(TypeDecl) || Rules.inline_only?(item)
          @decl = item
          item.methods.each { |method| method(item, method) if method.body }
        end
      end
      self
    end

    # Asks z3 about every obligation that has a query.
    def results : Array(Result)
      queries = @obligations.compact_map(&.query)
      answers = Smt.answer(queries).each
      @obligations.map do |obligation|
        answer = obligation.query ? answers.next : nil
        if answer.is_a?(Smt::Answer)
          used = obligation.query.try(&.claim.scan(/[A-Za-z_]\w*/).map(&.[0]).to_set) || Set(String).new
          values = answer.values.compact_map { |sym, value| (name = obligation.names[sym]?) && used.includes?(sym) ? {name, value} : nil }
          Result.new(obligation, answer.verdict, values.sort)
        else
          Result.new(obligation, :not_covered, [] of {String, String})
        end
      end
    end

    private def method(decl : TypeDecl, m : Method) : Nil
      reset
      label = "#{decl.name}.#{m.name}"
      @method = m
      @label = label
      m.params.each { |param| input(param.name, param.name, param.type) }
      fields = decl.fields
      if m.self_recv
        fields.each do |field|
          init = field.init
          @vars["@#{field.name}"] = init ? value(init) : fresh("@#{field.name}", Smt.integer(field.type), field.type)
        end
      else
        fields.each { |field| input("@#{field.name}", "f_#{field.name}", field.type) }
        decl.maintains.each { |clause| assume(clause) }
      end
      m.expects.each { |clause| assume(clause) }
      @entry = @vars.dup
      body = m.body || return
      begin
        result = block(body, !m.ret.nil?)
        finish(result, nil)
      rescue PathEnd
      rescue e : Uncovered
        uncovered(e.node, "#{e.message}; the rest of #{label} is not checked")
      end
    end

    # The `guarantees` and `maintains` the method must establish where a
    # path ends with `result`; `at` names an early `return`.
    private def finish(result : Term?, at : Return?) : Nil
      m = @method || return
      decl = @decl || return
      @result = result
      where = at ? " (return at #{at.line}:#{at.col})" : ""
      m.guarantees.each { |clause| prove_clause(clause, "guarantees #{clause.text}#{where}") }
      decl.maintains.each { |clause| prove_clause(clause, "maintains #{clause.text} after #{@label}#{where}") } if maintained?(m)
    end

    # Walks a list of statements; the last one's value when `value` is set.
    private def block(list : Array(Expr), value : Bool) : Term?
      result = nil
      list.each_with_index do |stmt, i|
        if value && i == list.size - 1
          result = value(stmt)
        else
          statement(stmt)
        end
      end
      result
    end

    private def reset : Nil
      @decls = [] of String
      @facts = [] of String
      @vars = {} of String => Term
      @inputs = {} of String => String
      @types = {} of String => String
      @counter = 0
      @result = nil
    end

    # Whether `maintains` must hold after `m`, as Contracts checks it.
    private def maintained?(m : Method) : Bool
      return false if m.name.starts_with?('_') || m.kind == "abstract"
      m.self_recv || m.kind == "be" || (m.cap || (Rules.mutating_name?(m.name) ? "ref" : nil)) == "ref"
    end

    # An input of the method: a parameter, or a field's value on entry.
    private def input(name : String, symbol : String, type : TypeNode?) : Nil
      int = Smt.integer(type)
      bool = type.is_a?(NamedType) && type.name == "Bool"
      return unless int || bool
      sym = symbol(symbol)
      @decls << "(declare-const #{sym} #{int ? "Int" : "Bool"})"
      @facts << Smt.in_range(sym, int) if int
      @types[name] = int if int
      @inputs[sym] = name
      @vars[name] = Term.new(sym, !bool)
    end

    private def symbol(base : String) : String
      @counter += 1
      "#{base.gsub(/[^A-Za-z0-9_]/, "_")}_#{@counter}"
    end

    # A new unknown value, within `int`'s bounds when given.
    private def fresh(base : String, int : String? = nil, type : TypeNode? = nil) : Term
      bool = type.is_a?(NamedType) && type.name == "Bool"
      sym = symbol("u_#{base}")
      @decls << "(declare-const #{sym} #{bool ? "Bool" : "Int"})"
      @facts << Smt.in_range(sym, int) if int
      Term.new(sym, !bool)
    end

    private def assume(clause : Clause) : Nil
      @facts << bool(clause_term(clause.cond))
    rescue Untranslatable
    end

    private def prove_clause(clause : Clause, what : String) : Nil
      saved = @vars
      @vars = @vars.merge({"result" => @result}.compact)
      term = bool(clause_term(clause.cond))
      obligation(clause, what, term)
    rescue Untranslatable
      uncovered(clause, "#{what}: it uses something the prover cannot model")
    ensure
      @vars = saved if saved
    end

    private def clause_term(e : Expr) : Term
      @clause = true
      value(e)
    ensure
      @clause = false
    end

    # Records that `claim` must hold here, then assumes it, as the program
    # would have stopped otherwise.
    private def obligation(at : Node, what : String, claim : String) : Nil
      query = Smt::Query.new(@decls.dup, @facts.dup, claim, @inputs.keys)
      col, inlined = column(at)
      @obligations << Obligation.new(@file, at.line, col, what + inlined, query, @inputs.dup)
      @facts << claim
    end

    private def uncovered(at : Node, reason : String) : Nil
      col, inlined = column(at)
      @obligations << Obligation.new(@file, at.line, col, "not covered", nil, {} of String => String, reason.sub(/;|$/, "#{inlined}\\0"))
    end

    # A node's column, or column 1 and a note for a node copied in by
    # inlining a yielding method, whose column is synthetic.
    private def column(at : Node) : {Int32, String}
      at.col < Inliner::SYNTHETIC_COLUMN ? {at.col, ""} : {1, " in an inlined method"}
    end

    private def statement(e : Expr) : Nil
      case e
      when Assign   then assign(e)
      when OpAssign then op_assign(e)
      else               value(e)
      end
    end

    # The term for `e`, recording the obligations of the checks inside it.
    private def value(e : Expr) : Term
      case e
      when IntLit    then Term.new(Smt.number(integer(e.text)), true)
      when BoolLit   then Term.new(e.value.to_s, false)
      when Ident     then @vars[e.name]? || bare_call(e)
      when IVarRef   then @vars["@#{e.name}"]? || unknown(e)
      when Paren     then value(e.expr)
      when Binary    then binary(e)
      when Unary     then unary(e)
      when Call      then call(e)
      when Old       then old(e)
      when ResultRef then @vars["result"]? || unknown(e)
      when Sequence  then sequence(e)
      when Assign    then assign(e) || unknown(e)
      when OpAssign  then op_assign(e) || unknown(e)
      else                other(e)
      end
    end

    # A branch, loop, jump or block stops the walk; anything else is an
    # unknown value, after the checks inside it.
    private def other(e : Expr) : Term
      case e
      when If                    then return if_(e)
      when Ternary               then return ternary(e)
      when Case                  then return case_(e)
      when Return                then return return_(e)
      when Raise                 then raise PathEnd.new
      when While, Begin, RunOnce then raise Uncovered.new(e, "a loop")
      when Break, Next, Yield    then raise Uncovered.new(e, "a jump")
      when Lambda                then raise Uncovered.new(e, "a block")
      end
      raise Untranslatable.new if @clause
      Walk.map_children(e) { |child| value(child); child }
      unknown(e)
    end

    private def if_(e : If) : Term
      raise Untranslatable.new if @clause
      cond = bool(value(e.cond))
      cond = "(not #{cond})" if e.negate
      yes = arm(cond) { block(e.then_, true) }
      no = arm("(not #{cond})") { (list = e.else_) ? block(list, true) : nil }
      merge(cond, yes, no)
    end

    private def ternary(e : Ternary) : Term
      raise Untranslatable.new if @clause
      cond = bool(value(e.cond))
      merge(cond, arm(cond) { value(e.then_) }, arm("(not #{cond})") { value(e.else_) })
    end

    # A `case`: each `when` is a branch, guarded by its patterns where they
    # compare the subject with a literal, and by an unknown flag otherwise.
    private def case_(e : Case) : Term
      raise Untranslatable.new if @clause
      subject = value(e.subject)
      arms = [] of {String, Arm?}
      taken = [] of String
      e.whens.each do |branch|
        guards = branch.patterns.map { |pattern| pattern_guard(subject, pattern) }
        guard = guards.size == 1 ? guards[0] : "(or #{guards.join(' ')})"
        if (extra = branch.guard) && !branch.patterns.empty?
          guard = "(and #{guard} #{bool(value(extra))})"
        end
        guard = "(and #{guard} #{taken.map { |earlier| "(not #{earlier})" }.join(' ')})" unless taken.empty?
        arms << {guard, arm(guard) { block(branch.body, true) }}
        taken << guard
      end
      rest = taken.empty? ? "true" : "(and #{taken.map { |earlier| "(not #{earlier})" }.join(' ')})"
      arms << {rest, arm(rest) { (list = e.else_) ? block(list, true) : nil }}
      merge_all(arms)
    end

    private def pattern_guard(subject : Term, pattern : Expr) : String
      case pattern
      when TypePattern
        @vars[pattern.name] = subject
      when IntLit, BoolLit
        literal = value(pattern)
        return "(= #{subject.text} #{literal.text})" if literal.int == subject.int
      end
      bool(fresh("match", type: NamedType.new(0, 0, "Bool")))
    end

    # Walks one branch under `guard`, keeping what it changes apart.
    private def arm(guard : String, & : -> Term?) : Arm?
      vars, facts = @vars.dup, @facts.dup
      @facts << guard
      begin
        result = yield
        Arm.new(@vars, @facts[(facts.size + 1)..], result)
      rescue PathEnd
        nil
      ensure
        @vars, @facts = vars, facts
      end
    end

    private def merge(cond : String, yes : Arm?, no : Arm?) : Term
      merge_all([{cond, yes}, {"(not #{cond})", no}])
    end

    # Joins branches: the facts each added hold under its guard, and a
    # variable takes each branch's value under its guard. A branch whose
    # every path ended adds the negation of its guard instead.
    private def merge_all(arms : Array({String, Arm?})) : Term
      live = arms.compact_map { |guard, a| a ? {guard, a} : nil }
      raise PathEnd.new if live.empty?
      arms.each { |guard, a| @facts << "(not #{guard})" unless a }
      if live.size == 1
        guard, only = live[0]
        @facts << guard
        @facts.concat(only.facts)
        @vars = only.vars
        return only.value || fresh("value")
      end
      live.each { |guard, a| a.facts.each { |fact| @facts << "(=> #{guard} #{fact})" } }
      names = live.map { |_, a| a.vars.keys.to_set }.reduce { |x, y| x & y }
      @vars = names.to_h { |name| {name, choose(live.map { |guard, a| {guard, a.vars[name]} })} }
      values = live.map { |guard, a| {guard, a.value} }
      known = values.compact_map { |guard, v| v ? {guard, v} : nil }
      known.size == values.size ? choose(known) : fresh("value")
    end

    # The value that each guard selects: `(ite g1 v1 (ite g2 v2 … vn))`.
    private def choose(options : Array({String, Term})) : Term
      first = options[0][1]
      return first if options.all? { |_, term| term.text == first.text }
      return fresh("value") unless options.all? { |_, term| term.int == first.int }
      text = options[0...-1].reverse.reduce(options.last[1].text) { |rest, (guard, t)| "(ite #{guard} #{t.text} #{rest})" }
      Term.new(text, first.int)
    end

    private def return_(e : Return) : Term
      raise Untranslatable.new if @clause
      result = (v = e.value) ? value(v) : nil
      finish(result, e)
      raise PathEnd.new
    end

    private def unknown(e : Expr) : Term
      raise Untranslatable.new if @clause
      fresh("value")
    end

    private def integer(text : String) : BigInt
      digits = text.delete('_')
      negative = digits.starts_with?('-')
      digits = digits.lchop('-')
      parsed = case digits
               when .starts_with?("0x") then BigInt.new(digits[2..], 16)
               when .starts_with?("0b") then BigInt.new(digits[2..], 2)
               else                          BigInt.new(digits)
               end
      negative ? -parsed : parsed
    end

    private def int(t : Term) : String
      t.int ? t.text : fresh("value").text
    end

    private def bool(t : Term) : String
      t.int ? fresh("flag", type: NamedType.new(0, 0, "Bool")).text : t.text
    end

    private def sequence(e : Sequence) : Term
      return unknown(e) if e.body.empty?
      e.body[0...-1].each { |stmt| statement(stmt) }
      value(e.body.last)
    end

    private def old(e : Old) : Term
      saved = @vars
      @vars = @entry
      value(e.expr)
    ensure
      @vars = saved if saved
    end

    COMPARE = {"==" => "=", "<" => "<", "<=" => "<=", ">" => ">", ">=" => ">="}

    private def binary(e : Binary) : Term
      case e.op
      when "&&", "||" then logical(e)
      when "==", "!=", "<", "<=", ">", ">="
        l, r = value(e.left), value(e.right)
        return Term.new(bool(fresh("flag", type: NamedType.new(0, 0, "Bool"))), false) unless l.int == r.int
        compared = "(#{COMPARE[e.op]? || "="} #{l.text} #{r.text})"
        Term.new(e.op == "!=" ? "(not #{compared})" : compared, false)
      when "+", "-", "*", "/", "%"
        arithmetic(e, e.op, value(e.left), value(e.right), Smt.integer(e.checked))
      else
        value(e.left)
        value(e.right)
        @wrapping << Wrapping.new(@file, e.line, e.col, e.op) if e.op.starts_with?('&') && e.op.size == 2
        unknown(e)
      end
    end

    # `a && b` and `a || b`: the checks in `b` hold only where `b` runs, so
    # the facts they add are guarded by `a`, or by its negation.
    private def logical(e : Binary) : Term
      l = bool(value(e.left))
      guard = e.op == "&&" ? l : "(not #{l})"
      before = @facts.size
      @facts << guard
      r = bool(value(e.right))
      added = @facts[(before + 1)..]
      @facts = @facts[0, before] + added.map { |fact| "(=> #{guard} #{fact})" }
      Term.new("(#{e.op == "&&" ? "and" : "or"} #{l} #{r})", false)
    end

    # The mathematical result of `a op b`; when `type` says the operation
    # is checked, an obligation that it fits, and for `/` and `%` that `b`
    # is not zero.
    private def arithmetic(at : Node, op : String, a : Term, b : Term, type : String?) : Term
      x, y = int(a), int(b)
      result = case op
               when "+" then "(+ #{x} #{y})"
               when "-" then "(- #{x} #{y})"
               when "*" then "(* #{x} #{y})"
               when "/" then Smt.quotient(x, y)
               else          Smt.remainder(x, y)
               end
      return Term.new(result, true) if @clause
      return fresh("value") unless type
      obligation(at, "division by zero", "(not (= #{y} 0))") if op == "/" || op == "%"
      obligation(at, "overflow", Smt.in_range(result, type))
      Term.new(result, true)
    end

    private def unary(e : Unary) : Term
      operand = value(e.operand)
      return Term.new("(not #{bool(operand)})", false) if e.op == "!"
      result = "(- #{int(operand)})"
      return Term.new(result, true) if @clause
      type = Smt.integer(e.checked) || return fresh("value")
      obligation(e, "overflow", Smt.in_range(result, type))
      Term.new(result, true)
    end

    private def assign(e : Assign) : Term?
      raise Untranslatable.new if @clause
      v = value(e.value)
      target = e.target
      name = case target
             when Ident   then target.name
             when IVarRef then "@#{target.name}"
             end
      unless name
        Walk.map_children(target) { |child| value(child); child }
        havoc if changes_self?(target)
        return
      end
      int = Smt.integer(e.type) || @types[name]?
      if int && v.int
        @facts << Smt.in_range(v.text, int)
        @types[name] = int
      end
      @vars[name] = v
    end

    private def op_assign(e : OpAssign) : Term?
      raise Untranslatable.new if @clause
      target = e.target
      name = case target
             when Ident   then target.name
             when IVarRef then "@#{target.name}"
             end
      rhs = value(e.value)
      unless name
        Walk.map_children(target) { |child| value(child); child }
        havoc if changes_self?(target)
        return
      end
      current = @vars[name]? || fresh(name)
      type = @types[name]?
      v = if e.op.starts_with?('&')
            @wrapping << Wrapping.new(@file, e.line, e.col, "#{e.op}=")
            type ? Term.new(Smt.wrap("(#{e.op[1]} #{int(current)} #{int(rhs)})", type), true) : fresh(name)
          elsif checked = Smt.integer(e.checked)
            arithmetic(e, e.op, current, rhs, checked)
          else
            fresh(name)
          end
      @vars[name] = v
    end

    private def call(e : Call) : Term
      raise Untranslatable.new if @clause
      raise Uncovered.new(e, "a block") if e.block
      recv = e.recv
      if (from = e.converts) && recv
        return conversion(e, recv, from)
      end
      if recv.nil? && Rules::CONVERSIONS.has_key?(e.name)
        return unknown(e)
      end
      if recv && PONY_CONVERSIONS.includes?(e.name) && e.args.empty?
        value(recv)
        @wrapping << Wrapping.new(@file, e.line, e.col, ".#{e.name}")
        return fresh("value")
      end
      value(recv) if recv
      args = e.args.map { |arg| value(arg) }
      named = e.named.to_h { |arg| {arg.name, value(arg.value)} }
      if target = callee(e)
        contracted(e, target, args, named)
      else
        havoc if !e.post && changes_self?(e)
        fresh("value")
      end
    end

    # A call to a method the prover found: its `expects` are proved, and
    # unless it is a message, its `guarantees` are assumed for the result.
    private def contracted(e : Call, target : {TypeDecl, Method, Bool}, args : Array(Term), named : Hash(String, Term)) : Term
      decl, m, own = target
      scope = bindings(m, args, named)
      entry = own ? scope.merge(fields(@vars)) : scope
      expects(e, decl, m, own, entry)
      havoc if !e.post && changes_self?(e)
      result = fresh("value", Smt.integer(m.ret), m.ret)
      return result if e.post
      after = scope.merge({"result" => result})
      after.merge!(fields(@vars)) if own
      in_scope(after, entry) do
        m.guarantees.each { |clause| assume(clause) }
        decl.maintains.each { |clause| assume(clause) } if own && maintained?(m)
      end
      result
    end

    # A bare name that is no variable: a call on `self` when the type has a
    # method of that name.
    private def bare_call(e : Ident) : Term
      return unknown(e) if @clause || @decl.try(&.methods.none? { |method| method.name == e.name && !method.self_recv })
      call(Call.new(e.line, e.col, nil, e.name, [] of Expr, [] of NamedArg, nil, false, e.line, e.col))
    end

    # The type and method a call reaches, and whether it is on the object
    # being proved, when the prover can tell: a call on `self`, on a named
    # type, or on a receiver whose type a round reported.
    private def callee(e : Call) : {TypeDecl, Method, Bool}?
      recv = e.recv
      decl = case recv
             when Nil, SelfRef then @decl
             when TypeRef      then (type = recv.type).is_a?(NamedType) ? @named[type.name]? : nil
             else                   receiver_decl(e)
             end
      decl || return
      static = recv.is_a?(TypeRef)
      m = decl.methods.find { |each| each.name == e.name && each.self_recv == static } || return
      {decl, m, !static && (recv.nil? || recv.is_a?(SelfRef))}
    end

    private def receiver_decl(e : Call) : TypeDecl?
      printed = @receivers[{@path, e.name_line, e.name_col}]? || return
      name = printed.split("->").last.split(/[\[ ]/).first
      @named[name]?
    end

    # The callee's parameters, bound to the arguments' terms.
    private def bindings(m : Method, args : Array(Term), named : Hash(String, Term)) : Hash(String, Term)
      bound = {} of String => Term
      m.params.each_with_index do |param, i|
        arg = named[param.name]? || args[i]?
        bound[param.name] = arg if arg
      end
      bound
    end

    private def fields(vars : Hash(String, Term)) : Hash(String, Term)
      vars.select { |name, _| name.starts_with?('@') }
    end

    # The callee's `expects` must hold at the call, and so must the type's
    # `maintains` when the callee is on this object and assumes it.
    private def expects(e : Call, decl : TypeDecl, m : Method, own : Bool, scope : Hash(String, Term)) : Nil
      label = "#{decl.name}.#{m.name}"
      clauses = m.expects.map { |clause| {clause, "expects #{clause.text} of #{label}"} }
      if own && !e.post && maintained?(m)
        decl.maintains.each { |clause| clauses << {clause, "maintains #{clause.text} before #{label}"} }
      end
      clauses.each do |clause, what|
        in_scope(scope, scope) { obligation(e, what, bool(clause_term(clause.cond))) }
      rescue Untranslatable
        uncovered(e, "#{what}: it uses something the prover cannot model")
      end
    end

    # Runs the block with `vars` as the names in scope and `entry` as what
    # `old` reads.
    private def in_scope(vars : Hash(String, Term), entry : Hash(String, Term), &) : Nil
      saved = {@vars, @entry}
      @vars, @entry = vars, entry
      begin
        yield
      ensure
        @vars, @entry = saved
      end
    end

    PONY_CONVERSIONS = %w[i8 i16 i32 i64 i128 u8 u16 u32 u64 u128 isize usize ilong ulong]

    # `x.to_u8` and the like: an obligation that the value fits the target.
    private def conversion(e : Call, recv : Expr, from : TypeNode) : Term
      v = value(recv)
      target = Rules::CONVERSIONS[e.name]
      return fresh("value") unless Smt::RANGES.has_key?(target)
      unless Smt.integer(from)
        uncovered(e, "a conversion from a float")
        return fresh("value", target)
      end
      obligation(e, "overflow", Smt.in_range(int(v), target))
      v
    end

    # Whether evaluating `e` may change a field of the object whose method
    # is being proved. An actor's fields change only through its own
    # methods; a class's, through any object that holds it.
    private def changes_self?(e : Expr) : Bool
      recv = case e
             when Call  then e.recv
             when Index then e.recv
             else            return true
             end
      return true if recv.nil? || recv.is_a?(SelfRef)
      return false if recv.is_a?(TypeRef)
      @decl.try(&.kind) != "actor"
    end

    # Forgets what is known about the fields, keeping their bounds.
    private def havoc : Nil
      @vars.keys.select(&.starts_with?('@')).each do |name|
        old = @vars[name]
        @vars[name] = fresh(name, @types[name]?, old.int ? nil : NamedType.new(0, 0, "Bool"))
      end
    end
  end

  # Prints `sparkle prove`'s report: a line per obligation and wrapping
  # operation, in source order, then the totals.
  module ProofReport
    LABELS = {proved: "proved", counterexample: "counterexample", unknown: "unknown", not_covered: "not covered"}

    def self.text(results : Array(Prover::Result), wrapping : Array(Prover::Wrapping)) : String
      lines = results.map do |result|
        o = result.obligation
        line = case result.verdict
               when :not_covered    then "not covered: #{o.reason}"
               when :counterexample then "#{o.what}: counterexample#{when_(result.values)}"
               else                      "#{o.what}: #{LABELS[result.verdict]}"
               end
        {o.file, o.line, o.col, line}
      end
      wrapping.each { |op| lines << {op.file, op.line, op.col, "wraps: #{op.op}"} }
      String.build do |io|
        lines.sort_by { |file, line, col, _| {file, line, col} }.each do |file, line, col, text|
          io << file << ':' << line << ':' << col << ": " << text << '\n'
        end
        counts = LABELS.keys.map { |verdict| {verdict, results.count { |result| result.verdict == verdict }} }
        io << counts.map { |verdict, count| "#{count} #{LABELS[verdict]}" }.join(", ") << ", #{wrapping.size} wrapping\n"
      end
    end

    private def self.when_(values : Array({String, String})) : String
      values.empty? ? "" : ", when " + values.map { |name, value| "#{name} = #{value}" }.join(", ")
    end
  end
end
