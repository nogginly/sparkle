require "./ast"
require "./contracts"
require "./pony_type"
require "./renamer"

module Sparkle
  # Narrows optionals, `T?`, to `T`, and prints `nil` (spec, *Nil*). Pony
  # narrows only in a `match`, so each narrowing becomes a `Case` whose
  # pattern binds the value under a new name, `spk_n<k>_x`, and the reads of
  # `x` in the narrowed region are renamed. The pattern needs the subject's
  # type without `None`, which a type-check round gives: each undecided
  # subject is lowered inside a wrapper at a position of its own (`probes`),
  # and the round reports the wrapper's type at that position (`positions`).
  # A hash literal without written types takes its keys' and values' types
  # the same way, and so does a local set from a call whose value is a fresh
  # `iso` or `trn` (`opened`). Programs are changed in place.
  class Narrowing
    PROBE_COLUMN = 900_000
    JUMPS        = {Return, Break, Next, Raise, Unreachable}

    # The probe position of each undecided subject, by the subject's object id.
    getter probes = {} of UInt64 => {Int32, Int32}

    @subjects = {} of {String, Int32, Int32} => UInt64
    @known = {} of UInt64 => String
    @abandoned = Set(UInt64).new
    @fresh = 0
    @column = PROBE_COLUMN
    @decided = false
    @file = ""
    @locals = Set(String).new
    @waiting = Set(String).new
    @assigned = Hash(String, Int32).new(0)
    @provisional = Set(String).new
    @unsure = Set(UInt64).new
    @asked = Set(UInt64).new
    @untyped = Set(UInt64).new
    @declared = Set(String).new

    # The names of the yielding methods whose calls are not yet copied. A
    # local assigned from such a call waits: until it is copied, a round
    # types it by the method's return type, though `break` can make it nil.
    property stubbed = Set(String).new

    # What a round lowers in place of a call, by the position of the call's
    # name (`Inliner#probes`): narrowed as the call is.
    property stand_ins = {} of {String, Int32, Int32} => Expr

    def initialize(@files : Array(String), @programs : Array(Program))
    end

    # The probe positions whose types the next round must report.
    def positions : Set({String, Int32, Int32})
      @subjects.keys.to_set
    end

    # Whether a site still waits for its subject's type.
    def pending? : Bool
      !@subjects.empty?
    end

    # Reads the types a round reported at the probe positions, rewrites
    # every site whose subject's type is known, and gives each other site a
    # probe. Returns whether any site was rewritten or probed for the first
    # time.
    def apply(types : Hash({String, Int32, Int32}, String), & : Int32 -> Nil) : Bool
      @subjects.each do |pos, id|
        type = types[pos]? || next
        @untyped << id if type.includes?("to_infer") && !type.includes?("<type error>")
        @known[id] = type unless unsettled?(type) || @unsure.includes?(id)
      end
      @subjects.clear
      @unsure.clear
      @probes.clear
      @decided = false
      @programs.each_with_index do |program, i|
        @file = @files[i]
        yield i
        program.items.each do |item|
          next unless item.is_a?(TypeDecl)
          next if Rules.inline_only?(item)
          item.fields.each { |field| (type = field.type) && field.init.try { |init| fill(init, type) } }
          item.methods.each do |method|
            body = method.body || next
            locals(method)
            method.body = stmts(body)
          end
        end
      end
      @decided
    end

    # Whether a reported type is not yet the subject's own: an error, a
    # literal still to be inferred, or a method named without a call, which
    # a later round lowers as the call.
    private def unsettled?(type : String) : Bool
      type.includes?("<type error>") || type.includes?("to_infer") || type == "function"
    end

    # Leaves the sites still undecided as they are, for ponyc to report.
    def give_up : Nil
      @probes.each_key { |id| @abandoned << id }
      @subjects.clear
      @probes.clear
    end

    # What a condition's term tests: `plain` is a `Bool`; `present` and
    # `absent` test `subject` for nil, binding it as `local` when it is one.
    private record Term, kind : Symbol, expr : Expr, subject : Expr? = nil, local : String? = nil, type : TypeNode? = nil

    private def locals(m : Method) : Nil
      @waiting = Set(String).new
      @locals = m.params.map(&.name).to_set
      @declared = @locals.dup
      @assigned = Hash(String, Int32).new(0)
      @provisional = Set(String).new
      (m.body || [] of Expr).each do |stmt|
        Walk.find(stmt) do |e|
          case e
          when Assign, OpAssign
            target = e.target
            if target.is_a?(Ident)
              @locals << target.name
              @assigned[target.name] += 1
              @provisional << target.name if stubbed_call?(e.value)
            end
          when Lambda      then e.params.each { |param| @locals << param.name }
          when Call        then e.block.try { |blk| blk.params.each { |param| @locals << param.name } }
          when TypePattern then @locals << e.name
          end
          false
        end
      end
    end

    private def stmts(list : Array(Expr)) : Array(Expr)
      result = [] of Expr
      list.each_with_index do |e, i|
        if e.is_a?(If)
          opposite(e)
          tested(e.cond)
        end
        hoist(e).each { |assign| result << expr(assign) }
        narrowed = guard_clause(e, list[(i + 1)..])
        if narrowed.is_a?(Expr)
          result << narrowed
          return result
        elsif narrowed == :pending
          result << expr(e)
          waiting(e.as(If).cond) { result.concat(stmts(list[(i + 1)..])) }
          return result
        end
        result << expr(e)
      end
      result
    end

    # `if a.nil? || b.nil?` as `unless !a.nil? && !b.nil?`, which tests the
    # same in the same order: a chain that says, where it holds, that its
    # subjects are not nil.
    private def opposite(e : If) : Nil
      return if e.negate
      parts = [] of Expr
      flatten(e.cond, parts, "||")
      return if parts.size < 2 || parts.none? { |part| nil_test?(part) }
      e.cond = parts.map { |part| inverse(part) }.reduce { |left, right| Binary.new(e.line, e.col, "&&", left, right).as(Expr) }
      e.negate = true
    end

    # Marks each `||` that only decides whether `cond` holds: its sides are
    # tested, and an optional one is not given a default.
    private def tested(cond : Expr) : Nil
      cond = unwrapped(cond)
      case cond
      when Unary then tested(cond.operand) if cond.op == "!"
      when Binary
        return unless cond.op.in?("&&", "||")
        cond.tests = cond.op == "||"
        tested(cond.left)
        tested(cond.right)
      end
    end

    private def nil_test?(e : Expr) : Bool
      e = unwrapped(e)
      (e.is_a?(Unary) && e.op == "!") || (e.is_a?(Call) && e.name == "nil?" && e.args.empty?)
    end

    private def inverse(e : Expr) : Expr
      inner = unwrapped(e)
      inner.is_a?(Unary) && inner.op == "!" ? inner.operand : Unary.new(e.line, e.col, "!", e)
    end

    # The `v = expr` terms that lead an `if`'s `&&` chain, taken out of it
    # and replaced by `v`: `if (v = a) && v > 0` becomes `v = a` then
    # `if v && v > 0`, which runs in the same order. Pony cannot read `v`
    # in the rest of the chain, where it may not be assigned. The assignment
    # takes the `if`'s position, which the narrowed subject reads from. In a
    # guard, as `return unless v = a`, every such term is taken out, as the
    # statements after the guard read `v`.
    private def hoist(e : Expr) : Array(Expr)
      return [] of Expr unless e.is_a?(If)
      guard = e.negate && jumps?(e)
      return [] of Expr unless guard || conjunction?(e.cond)
      misplaced_assignment(e.cond)
      parts = [] of Expr
      flatten(e.cond, parts)
      lead = [] of Assign
      parts.each do |part|
        assign = assignment(part) || break
        lead << assign
      end
      return [] of Expr if lead.empty? || (lead.size == parts.size && !guard)
      rest = lead.map { |assign| assign.target.as(Expr) } + parts[lead.size..]
      e.cond = rest.reduce { |left, right| Binary.new(e.line, e.col, "&&", left, right) }
      lead.map do |assign|
        name = assign.target.as(Ident).name
        Assign.new(e.line, e.col, Ident.new(e.line, e.col, name), assign.value, assign.type).as(Expr)
      end
    end

    # Whether `cond` is an `&&` chain that starts with `v = expr`.
    private def leading_assignment?(cond : Expr) : Bool
      return false unless conjunction?(cond)
      parts = [] of Expr
      flatten(cond, parts)
      !assignment(parts[0]).nil?
    end

    # Raises when a `v = expr` term follows another term of an `&&` chain
    # and a later term reads `v`: matching `expr` first would run it before
    # the terms ahead of it.
    private def misplaced_assignment(cond : Expr) : Nil
      parts = [] of Expr
      flatten(cond, parts)
      first = parts.index { |part| assignment(part).nil? } || return
      parts.each_with_index do |part, i|
        next if i <= first
        assign = assignment(part) || next
        name = assign.target.as(Ident).name
        next unless parts[(i + 1)..].any? { |later| Walk.find(later) { |x| x.is_a?(Ident) && x.name == name } }
        raise ParseError.new("to narrow `#{name}`, put `#{name} = …` first in the `&&` chain, or test the terms before it in an `if` around this one", assign.line, assign.col)
      end
    end

    # Whether `e` has no `else` and its body leaves the list of statements.
    private def jumps?(e : If) : Bool
      last = e.then_.last?
      e.else_.nil? && !last.nil? && JUMPS.any? { |jump| last.class == jump }
    end

    private def assignment(e : Expr) : Assign?
      while e.is_a?(Paren)
        e = e.expr
      end
      e if e.is_a?(Assign) && e.target.is_a?(Ident) && !e.multiple
    end

    # `return unless x`, or `if x.nil?` with a body that jumps away, then
    # the rest of the list: the rest, narrowed.
    #
    # `:pending` while the guard's subject's type is unknown.
    private def guard_clause(e : Expr, rest : Array(Expr)) : (Expr | Symbol)?
      return if !e.is_a?(If) || rest.empty? || !jumps?(e)
      if conjunction?(e.cond)
        return unless e.negate
        terms = terms(e.cond) || return :pending
        return unless terms.any? { |term| term.kind == :present && term.local } && leading_assigns?(terms)
        return branch(e, terms, rest, e.then_)
      end
      term = single_term(e.cond, e.negate) || return :pending
      return unless term.kind == :absent && (local = term.local) && (type = term.type)
      name = fresh(local)
      @decided = true
      Case.new(e.line, e.col, Ident.new(e.line, e.col, local), [When.new(e.line, e.col, [TypePattern.new(e.line, e.col, name, type, narrows: true).as(Expr)], stmts(rename(rest, local, name)))], stmts(e.then_))
    end

    private def expr(e : Expr) : Expr
      tested(e.cond) if e.is_a?(If | While | Ternary)
      case e
      when If       then if_(e)
      when Ternary  then ternary(e)
      when While    then while_(e)
      when Binary   then CHECKED.includes?(e.op) ? checked(e) : WRAPPING.includes?(e.op) ? wrapping(e) : logical(e)
      when Unary    then not_(e)
      when OpAssign then WRAPPING.includes?(e.op) ? wrapping(e) : checked(e)
      when Call     then call(e)
      when FieldRead
        e.name == "string" && (shown = shown_nil(e, e.recv)) ? shown : children(e)
      when Index   then tuple_index(e)
      when StrLit  then interpolation(e)
      when HashLit then hash_literal(e)
      when Inspect then inspected(e)
      when Assign  then opened(e)
      else              children(e)
      end
    end

    # A local declared without a type and set from a call, an operator or
    # text with a value in it
    # holds the value with its type's own capability, `ref` for an `Array`
    # and `val` for a `String`, when the value is a fresh `iso` or `trn`:
    # the parcel opened, as Crystal hands it over. `consume` and `recover`
    # keep the capability they ask for.
    private def opened(e : Assign) : Expr
      target = e.target
      type_literals(e)
      @waiting << target.name if target.is_a?(Ident) && Walk.find(e.value) { |x| x.is_a?(Ident) && @waiting.includes?(x.name) }
      if !e.type && !e.multiple && target.is_a?(Ident) && @declared.add?(target.name)
        if made_text(e)
          @decided = true
        elsif fresh_value?(e.value) && (printed = type_of(e.value)) && (type = PonyType.parse(printed)) && type.is_a?(NamedType) && {"iso", "trn"}.includes?(type.cap)
          e.type = NamedType.new(type.line, type.col, type.name, type.args)
          @decided = true
        end
      end
      children(e)
      @waiting << target.name if target.is_a?(Ident) && (unsettled_chain?(e.value) || untyped_hash?(e.value))
      e
    end

    # Whether `e` holds a hash literal whose types are not yet known, which a
    # round lowers as nil.
    private def untyped_hash?(e : Expr) : Bool
      !Walk.find(e) { |x| x.is_a?(HashLit) && !(x.key_type && x.value_type) }.nil?
    end

    private def leaves?(list : Array(Expr)?) : Bool
      last = list.try(&.last?)
      last.nil? || JUMPS.any? { |jump| last.class == jump }
    end

    private def fresh_value?(e : Expr) : Bool
      while e.is_a?(Paren)
        e = e.expr
      end
      return fresh_value?(e.body[0]) && leaves?(e.rescue_body) if e.is_a?(Begin) && e.body.size == 1
      (e.is_a?(Call) && !stubbed_call?(e)) || (e.is_a?(Binary) && e.op == "+")
    end

    # `e` with the expressions and statement lists inside it rewritten.
    private def children(e : Expr) : Expr
      case e
      when If
        e.cond = expr(e.cond)
        e.then_ = stmts(e.then_)
        e.else_ = e.else_.try { |list| stmts(list) }
      when While
        e.cond = expr(e.cond)
        e.body = stmts(e.body)
      when Case
        settle(e)
        e.subject = expr(e.subject)
        e.whens.each do |branch|
          branch.guard = branch.guard.try { |guard| expr(guard) }
          branch.body = stmts(branch.body)
        end
        e.else_ = e.else_.try { |list| stmts(list) }
      when Begin
        e.body = stmts(e.body)
        e.rescue_body = e.rescue_body.try { |list| stmts(list) }
        e.ensure_body = e.ensure_body.try { |list| stmts(list) }
      when Lambda, Sequence, RunOnce, Recover
        e.body = stmts(e.body)
      when Call
        e.recv = e.recv.try { |recv| expr(recv) }
        e.args = e.args.map { |arg| expr(arg) }
        e.named.each { |arg| arg.value = expr(arg.value) }
        e.block.try { |blk| blk.body = stmts(blk.body) }
      else
        Walk.map_children(e) { |child| expr(child) }
      end
      e
    end

    # `if` and `unless`, narrowed in the branch where the condition says the
    # subjects are not nil.
    private def if_(e : If) : Expr
      if e.negate
        return negated_chain(e) if conjunction?(e.cond)
        term = single_term(e.cond, true) || return pending_if(e)
        if term.local.nil?
          return plain_if(e)
        elsif term.kind == :present
          return branch(e, [term], e.then_, e.else_)
        elsif term.kind == :absent && (else_ = e.else_)
          return branch(e, [term.class.new(:present, term.expr, term.subject, term.local, term.type)], else_, e.then_)
        end
        return plain_if(e)
      end
      terms = terms(e.cond) || return pending_if(e)
      if terms.size == 1 && terms[0].kind == :absent && (else_ = e.else_)
        term = terms[0]
        return branch(e, [Term.new(:present, term.expr, term.subject, term.local, term.type)], else_, e.then_) if term.local
      end
      narrowing = terms.select { |each| each.kind == :present && each.local }
      return plain_if(e, terms) if narrowing.empty? || !leading_assigns?(terms)
      branch(e, terms, e.then_, e.else_)
    end

    # `unless a && b`: the `else` branch, where the chain holds, narrowed as
    # `if` narrows its `then`; without one, the chain is only tested.
    private def negated_chain(e : If) : Expr
      terms = terms(e.cond) || return pending_if(e)
      if leading_assigns?(terms)
        if terms.any? { |term| term.kind == :present && term.local }
          return branch(e, terms, e.else_ || [NilLit.new(e.line, e.col).as(Expr)], e.then_)
        end
        return plain_if(e, terms)
      end
      e.cond = expr(e.cond)
      e.then_ = stmts(e.then_)
      e.else_ = e.else_.try { |list| stmts(list) }
      e
    end

    # A condition of which some term waits, with the parts of its `&&` chain
    # rewritten but the chain itself kept, to narrow all its subjects at once.
    private def pending_chain(cond : Expr) : Expr
      if cond.is_a?(Paren) && conjunction?(cond.expr)
        cond.expr = pending_chain(cond.expr)
      elsif cond.is_a?(Binary) && cond.op == "&&"
        cond.left = pending_chain(cond.left)
        if narrows?(cond.left)
          waiting(cond.left) { cond.right = pending_chain(cond.right) }
        else
          cond.right = pending_chain(cond.right)
        end
      else
        return expr(cond)
      end
      cond
    end

    # Whether `cond`, where it holds, narrows a local, or may once its types
    # are known.
    private def narrows?(cond : Expr) : Bool
      found = terms(cond)
      found.nil? || found.any?(&.local)
    end

    # An `if` whose condition waits: its branches wait too, for the locals
    # the condition may narrow.
    private def pending_if(e : If) : Expr
      e.cond = pending_chain(e.cond)
      waiting(e.cond) do
        e.then_ = stmts(e.then_)
        e.else_ = e.else_.try { |list| stmts(list) }
      end
      e
    end

    # Runs the block with the locals that `cond` tests or assigns marked as
    # waiting: no rewrite inside reads their type until `cond` is decided,
    # nor that of a local assigned from one of them.
    private def waiting(cond : Expr, &) : Nil
      names = [] of String
      Walk.find(cond) do |x|
        names << x.name if x.is_a?(Ident) && @locals.includes?(x.name)
        target = x.is_a?(Assign) ? x.target : nil
        names << target.name if target.is_a?(Ident)
        false
      end
      before = @waiting
      @waiting = before | names.to_set
      begin
        yield
      ensure
        @waiting = before
      end
    end

    private def conjunction?(cond : Expr) : Bool
      cond.is_a?(Binary) && cond.op == "&&"
    end

    private def plain_if(e : If, terms : Array(Term)? = nil) : Expr
      e.cond = terms ? conjunction(e, terms) : truth(e.cond)
      e.then_ = stmts(e.then_)
      e.else_ = e.else_.try { |list| stmts(list) }
      e
    end

    # A `Case` that runs `yes` with the terms' subjects narrowed, and `no`
    # otherwise. Several subjects are matched as a tuple; the plain terms
    # become the pattern's guard.
    private def branch(at : Expr, terms : Array(Term), yes : Array(Expr), no : Array(Expr)?) : Expr
      subjects = [] of Expr
      patterns = [] of Expr
      guards = [] of Term
      renames = [] of {String, String}
      terms.each do |term|
        local = term.local
        type = term.type
        if term.kind == :present && local && type
          name = term.expr.is_a?(Assign) && @assigned[local] == 1 ? local : fresh(local)
          subjects << subject_of(term, local, name, at)
          patterns << TypePattern.new(at.line, at.col, name, type, narrows: true)
          renames << {local, name} unless name == local
        else
          guards << term
        end
      end
      @decided = true
      guard = guards.empty? ? nil : renames.reduce(conjunction(at, guards)) { |cond, (from, to)| rename_expr(cond, from, to) }
      body = renames.reduce(yes) { |list, (from, to)| rename(list, from, to) }
      subject = subjects.size == 1 ? subjects[0] : TupleLit.new(at.line, at.col, subjects)
      pattern = patterns.size == 1 ? patterns[0] : TuplePattern.new(at.line, at.col, patterns)
      Case.new(at.line, at.col, expr(subject), [When.new(at.line, at.col, [pattern] of Expr, stmts(body), guard.try { |cond| expr(cond) })], no.try { |list| stmts(list) })
    end

    # What a narrowing term matches: the local; for `v = expr`, `expr`
    # itself when `v` is bound by the pattern, or else the assignment.
    private def subject_of(term : Term, local : String, name : String, at : Node) : Expr
      assign = term.expr
      return Ident.new(at.line, at.col, local) unless assign.is_a?(Assign)
      name == local ? assign.value : assign
    end

    # Whether every `v = expr` term comes before every other term, so that
    # matching the subjects first keeps the order of evaluation.
    private def leading_assigns?(terms : Array(Term)) : Bool
      seen_other = false
      terms.each do |term|
        if term.expr.is_a?(Assign) && term.kind == :present
          return false if seen_other
        else
          seen_other = true
        end
      end
      true
    end

    private def ternary(e : Ternary) : Expr
      terms = terms(e.cond)
      unless terms
        e.cond = pending_chain(e.cond)
        waiting(e.cond) do
          e.then_ = expr(e.then_)
          e.else_ = expr(e.else_)
        end
        return e
      end
      if terms && !terms.select { |term| term.kind == :present && term.local }.empty? && leading_assigns?(terms)
        return branch(e, terms, [e.then_], [e.else_])
      end
      if terms && terms.size == 1 && terms[0].kind == :absent && terms[0].local
        term = terms[0]
        return branch(e, [Term.new(:present, term.expr, term.subject, term.local, term.type)], [e.else_], [e.then_])
      end
      e.cond = terms ? conjunction(e, terms) : truth(e.cond)
      e.then_ = expr(e.then_)
      e.else_ = expr(e.else_)
      e
    end

    # `while x`, `while v = expr` and `while x && c`: a loop that matches
    # its subjects on every turn, and leaves when one is nil or a plain term
    # is false.
    private def while_(e : While) : Expr
      if e.inverted
        terms = terms(e.cond)
      else
        if leading_assignment?(e.cond)
          inner = If.new(e.line, e.col, e.cond, e.body, [Break.new(e.line, e.col).as(Expr)])
          return expr(While.new(e.line, e.col, BoolLit.new(e.line, e.col, true), [inner] of Expr, false, e.maintains, e.checks))
        end
        misplaced_assignment(e.cond)
        terms = terms(e.cond)
        if terms && terms.any? { |term| term.kind == :present && term.local } && leading_assigns?(terms)
          looped = branch(e, terms, e.body, [Break.new(e.line, e.col).as(Expr)])
          return While.new(e.line, e.col, BoolLit.new(e.line, e.col, true), [looped] of Expr, false, e.maintains, stmts(e.checks))
        end
      end
      e.checks = stmts(e.checks)
      if terms
        e.cond = conjunction(e.cond, terms)
        e.body = stmts(e.body)
      else
        e.cond = pending_chain(e.cond)
        waiting(e.cond) { e.body = stmts(e.body) }
      end
      e
    end

    # `t[i]` with `t` a tuple, by its type from a round, and `i` an integer
    # literal: Pony's `t._1` for `t[0]`, as Crystal indexes a tuple.
    private def tuple_index(e : Index) : Expr
      arg = e.args.size == 1 ? e.args[0] : nil
      return children(e) if !arg.is_a?(IntLit) || e.nilable
      printed = type_of(e.recv)
      e.recv = expr(e.recv)
      return e unless printed && PonyType.parse(printed).is_a?(TupleType)
      @decided = true
      FieldRead.new(e.line, e.col, e.recv, "_#{arg.text.to_i + 1}")
    end

    CHECKED = {"+", "-", "*", "/", "%"}

    WRAPPING = {"&+", "&-", "&*"}

    # `a &+ b` or `a &+= b`, marked with its type, which only the prover reads.
    private def wrapping(e : Binary | OpAssign) : Expr
      e.left = expr(e.left) if e.is_a?(Binary)
      e.is_a?(Binary) ? (e.right = expr(e.right)) : (e.value = expr(e.value))
      printed = type_of(e)
      e.wraps ||= PonyType.parse(printed) if printed && INTEGER.matches?(printed)
      e
    end

    # An integer operation, `a + b`, `-a` or `a += b`, marked to be checked
    # for overflow once a round gives its type (spec, *Checked arithmetic*).
    private def checked(e : Binary | Unary | OpAssign) : Expr
      case e
      when Binary
        e.left = expr(e.left)
        e.right = expr(e.right)
      when Unary
        e.operand = expr(e.operand)
      when OpAssign
        e.value = expr(e.value)
        return e unless CHECKED.includes?(e.op)
      end
      return e if e.checked
      printed = type_of(e)
      return e unless printed && INTEGER.matches?(printed)
      e.checked = PonyType.parse(printed)
      @decided = true
      e
    end

    # `x.to_u8` and the other conversions, marked with the type of `x` once a
    # round gives it, when it is a number (spec, *Checked arithmetic*).
    private def conversion(e : Call, recv : Expr) : Expr
      e.recv = expr(recv)
      return e if e.converts
      printed = case recv
                when IntLit   then recv.suffix || "I32"
                when FloatLit then recv.suffix || "F64"
                else               type_of(recv)
                end
      return e unless printed && (INTEGER.matches?(printed) || FLOAT.matches?(printed))
      e.converts = PonyType.parse(printed)
      @decided = true
      e
    end

    FLOAT = /\AF(?:32|64)\b/

    INTEGER = /\A[IU](?:8|16|32|64|128|Size|Long)\b/

    # `a << b`: a shift when `a` is an integer, by its type from a round, and
    # otherwise `push`, as it is lowered by default.
    private def shift(e : Binary) : Expr
      printed = e.left.is_a?(IntLit) ? "I32" : type_of(e.left)
      e.left = expr(e.left)
      e.right = expr(e.right)
      return e unless printed && INTEGER.matches?(printed)
      @decided = true
      Call.new(e.line, e.col, e.left, "shl", [e.right], [] of NamedArg, nil, true, e.line, e.col)
    end

    # `x && c`, narrowed in `c`; `x.nil? || c`, narrowed in `c`; and
    # `x || d`, the value of `x` or else `d`.
    private def logical(e : Binary) : Expr
      return shift(e) if e.op == "<<"
      return equality(e) if {"==", "!="}.includes?(e.op)
      return children(e) unless {"&&", "||"}.includes?(e.op)
      if held = assigned_first(e)
        return expr(held)
      end
      if chained = right_grouped(e) || chain_first(e)
        return logical(chained)
      end
      element = element_type(e)
      term = single_term(e.left, false) || return unsettled(e)
      if never_nil?(e, term)
        @decided = true
        return expr(e.left)
      end
      local = term.local
      type = term.type
      if e.op == "&&" && term.kind == :present && local && type
        return chain(e, local, type)
      elsif e.op == "||" && term.kind == :absent && local && type
        return narrowed_value(e, local, type, e.right, BoolLit.new(e.line, e.col, true))
      elsif (subject = given(e, term)) && type
        return defaulted(e, subject, local, type, element)
      end
      e.left = truth(e.left)
      e.right = truth(e.right)
      e
    end

    # Whether `e` is `x || d` with `x`, which `left` tests, narrowed already:
    # it needs no default.
    private def never_nil?(e : Binary, left : Term) : Bool
      value = left.expr
      e.op == "||" && !e.tests && left.kind == :plain && value.is_a?(BoolLit) && value.value
    end

    # `x`, when `e` is `x || d`; nil for `!x.nil? || d` and for one that a
    # condition tests, which are a `Bool`.
    private def given(e : Binary, left : Term) : Expr?
      read(left) if e.op == "||" && !e.tests && left.kind == :present && !unwrapped(e.left).is_a?(Unary)
    end

    # `a && (v = b) && c` as `a && (v = b; v && c)`, so that `c` reads `v`
    # once it is assigned; nil when no part but the last assigns a local.
    private def assigned_first(e : Binary) : Expr?
      return unless e.op == "&&"
      parts = [] of Expr
      flatten(e, parts)
      index = parts[...-1].index { |part| assigned_local(part) } || return
      assign = assigned_local(parts[index]) || return
      rest = all_of(parts[index + 1], [assign.target.clone.as(Expr)] + parts[index + 1..])
      held = Sequence.new(e.line, e.col, [assign, rest] of Expr)
      @decided = true
      index == 0 ? held : Binary.new(e.line, e.col, "&&", all_of(e, parts[...index]), held)
    end

    private def assigned_local(e : Expr) : Assign?
      e = unwrapped(e)
      e if e.is_a?(Assign) && e.target.is_a?(Ident)
    end

    private def all_of(at : Expr, parts : Array(Expr)) : Expr
      parts.reduce { |left, right| Binary.new(at.line, at.col, "&&", left, right).as(Expr) }
    end

    # `a && b && c`, with `a` or `b` an optional local, as `a && (b && c)`,
    # so that each part is narrowed in the next.
    private def chain_first(e : Binary) : Binary?
      left = unwrapped(e.left)
      return unless left.is_a?(Binary) && left.op == "&&"
      parts = terms(left)
      return unless parts && parts.any? { |part| part.kind == :present && part.local }
      e.left = left
      return unless e.op == "&&"
      Binary.new(e.line, e.col, "&&", left.left, Binary.new(e.line, e.col, "&&", left.right, e.right))
    end

    # `e`, whose left side is a chain or waits: two `Bool`s when the chain is
    # one of plain terms, and otherwise each side a value.
    private def unsettled(e : Binary) : Expr
      parts = terms(e.left)
      if parts && parts.all? { |part| part.kind == :plain }
        e.left = truth(e.left)
        e.right = truth(e.right)
        return e
      end
      e.left = expr(e.left)
      if parts
        e.right = expr(e.right)
      else
        waiting(e.left) { e.right = expr(e.right) }
      end
      e
    end

    # `(a[i]? || b) || c` as `a[i]? || (b || c)`, which is the same value,
    # so that no part but `a[i]?` is held as an optional.
    private def right_grouped(e : Binary) : Binary?
      left = e.left
      return unless e.op == "||" && left.is_a?(Binary) && left.op == "||"
      first = left.left
      while first.is_a?(Binary) && first.op == "||"
        first = first.left
      end
      return unless first.is_a?(Index) && first.nilable
      Binary.new(e.line, e.col, "||", left.left, Binary.new(e.line, e.col, "||", left.right, e.right, tests: e.tests), tests: e.tests)
    end

    # `x || d`: the value of `x`, or `d` when it is nil. A lookup of a
    # number or a tuple is `a[i]! rescue d`, which needs no optional.
    private def defaulted(e : Binary, subject : Expr, local : String?, type : TypeNode, element : TypeNode?) : Expr
      @decided = true
      if element && unboxed?(element)
        index = unwrapped(subject).as(Index)
        index.nilable = false
        index.bang = true
        return Begin.new(e.line, e.col, [expr(index)], [expr(e.right)], nil)
      end
      name = fresh(local || "value")
      Case.new(e.line, e.col, expr(subject), [When.new(e.line, e.col, [TypePattern.new(e.line, e.col, name, type, narrows: true).as(Expr)], [Ident.new(e.line, e.col, name).as(Expr)])], [expr(e.right)])
    end

    # The type of the elements that `e`, `a[i]? || d` or `h[k]? || d`, looks
    # up in an `Array` or a `Hash`; nil for anything else, or while it is
    # unknown.
    private def element_type(e : Binary) : TypeNode?
      return unless e.op == "||"
      index = unwrapped(e.left)
      return unless index.is_a?(Index) && index.nilable
      type = type_of(index.recv).try { |printed| PonyType.parse(printed) }
      return unless type.is_a?(NamedType)
      case type.name
      when "Array"   then type.args[0]?
      when "HashMap" then type.args[1]?
      end
    end

    # Whether Pony holds a value of `type` in place, and must allocate one
    # to hold it as an optional: a number or a tuple.
    private def unboxed?(type : TypeNode) : Bool
      case type
      when TupleType then true
      when NamedType then type.args.empty? && (INTEGER.matches?(type.name) || FLOAT.matches?(type.name))
      else                false
      end
    end

    private def unwrapped(e : Expr) : Expr
      while e.is_a?(Paren)
        e = e.expr
      end
      e
    end

    # `x && c`: `c` with `x` narrowed; when `x` is nil, `false` if `c` is a
    # `Bool` and nil otherwise, which a round decides unless `c` shows it.
    private def chain(e : Binary, local : String, type : TypeNode) : Case
      shown = comparison?(e.right)
      made = narrowed_value(e, local, type, e.right, BoolLit.new(e.line, e.col, false))
      made.chained = !shown
      made
    end

    private def comparison?(e : Expr) : Bool
      case e
      when Paren   then comparison?(e.expr)
      when BoolLit then true
      when Unary   then e.op == "!"
      when Binary  then COMPARISONS.includes?(e.op)
      when Call    then e.name == "nil?"
      else              false
      end
    end

    COMPARISONS = {"==", "!=", "<", ">", "<=", ">="}

    # Gives a chain's `else` its value once the type of `c` is known.
    private def settle(e : Case) : Nil
      return unless e.chained
      last = e.whens[0].body[0]
      bool = last.is_a?(Case) && chain?(last) ? settled_bool?(last) : bool_value?(last)
      return if bool.nil?
      e.else_ = [NilLit.new(e.line, e.col).as(Expr)] unless bool
      e.chained = false
      @decided = true
    end

    # Whether the last part of a chain is a `Bool`; nil while it is unknown.
    private def bool_value?(last : Expr) : Bool?
      case last
      when IntLit   then last.suffix ||= "I32"
      when FloatLit then last.suffix ||= "F64"
      end
      return false if literal?(last)
      type_of(last).try { |printed| bool?(printed) }
    end

    # As `bool_value?`, for a chain inside the chain.
    private def settled_bool?(last : Case) : Bool?
      settle(last)
      last.else_.try(&.first?).is_a?(BoolLit) unless last.chained
    end

    # Whether `e` is what `chain` made: one branch, and a literal for nil.
    private def chain?(e : Case) : Bool
      other = e.else_.try(&.first?)
      e.chained || (e.whens.size == 1 && (other.is_a?(BoolLit) || other.is_a?(NilLit)))
    end

    # Whether some chain in `e` has yet to be settled.
    private def unsettled_chain?(e : Expr) : Bool
      !Walk.find(e) { |x| x.is_a?(Case) && x.chained }.nil?
    end

    private def narrowed_value(at : Expr, local : String, type : TypeNode, value : Expr, otherwise : Expr) : Case
      name = fresh(local)
      @decided = true
      Case.new(at.line, at.col, Ident.new(at.line, at.col, local), [When.new(at.line, at.col, [TypePattern.new(at.line, at.col, name, type, narrows: true).as(Expr)], [expr(rename_expr(value, local, name))])], [otherwise] of Expr)
    end

    # `!x` on an optional is `x.nil?`.
    private def not_(e : Unary) : Expr
      return checked(e) if e.op == "-"
      if e.op == "!" && (term = single_term(e.operand, false)) && term.kind == :present && (subject = read(term))
        return Call.new(e.line, e.col, expr(subject), "nil?", [] of Expr, [] of NamedArg, nil, false, e.line, e.col)
      end
      inner = unwrapped(e.operand)
      if inner.is_a?(Binary) && (inner.op == "&&" || inner.op == "||")
        tested(inner)
        e.operand = Paren.new(e.line, e.col, truth(inner))
        return e
      end
      children(e)
    end

    # `x.try { |v| … }` runs the block when `x` is not nil, and is nil
    # otherwise.
    private def call(e : Call) : Expr
      key = {@file, e.name_line, e.name_col}
      @stand_ins[key]?.try { |other| @stand_ins[key] = children(other) }
      return BoolLit.new(e.line, e.col, false) if narrowed_nil?(e)
      recv = e.recv
      return conversion(e, recv) if recv && Rules::CONVERSIONS.has_key?(e.name) && e.args.empty? && e.named.empty? && !e.block
      if recv && e.name == "try" && e.args.size <= 1 && (e.block || e.args[0]?.is_a?(AmpMethod))
        type = optional(recv) || return children(e)
        name, body = try_body(e)
        @decided = true
        return Case.new(e.line, e.col, expr(recv), [When.new(e.line, e.col, [TypePattern.new(e.line, e.col, name, type, narrows: true).as(Expr)], stmts(body))], [NilLit.new(e.line, e.col).as(Expr)])
      end
      if recv && e.name == "string" && e.args.empty? && e.block.nil? && (shown = shown_nil(e, recv))
        return shown
      end
      children(e)
    end

    # `x.string` on a float, an optional, an `Array`, a `Hash` or a tuple:
    # printed as Crystal prints it.
    private def shown_nil(e : Expr, recv : Expr) : Expr?
      type = float_literal(recv) || type_of(recv).try { |printed| PonyType.parse(printed) } || return
      shown(recv, type, false)
    end

    private def try_body(e : Call) : {String, Array(Expr)}
      if block = e.block
        param = block.params[0]? || raise ParseError.new("`try` needs a block that takes the value", e.name_line, e.name_col)
        {param.name, block.body}
      else
        amp = e.args[0].as(AmpMethod)
        name = fresh("value")
        {name, [Call.new(e.line, e.col, Ident.new(e.line, e.col, name), amp.name, [] of Expr, [] of NamedArg, nil, false, e.line, e.col).as(Expr)]}
      end
    end

    private def float_literal(e : Expr) : TypeNode?
      NamedType.new(e.line, e.col, e.suffix || "F64") if e.is_a?(FloatLit)
    end

    # Each interpolated part prints as Crystal prints it: `nil` for nil,
    # a float with the digits that tell it from any other, and an `Array`, a `Hash` or a tuple with its elements.
    private def interpolation(e : StrLit) : Expr
      e.parts = e.parts.map do |part|
        next part unless part.is_a?(Expr)
        printed = literal?(part) ? nil : type_of(part)
        type = float_literal(part) || printed.try { |text| PonyType.parse(text) }
        rewritten = type ? shown(part, type, false) : nil
        (rewritten || expr(part)).as(String | Expr)
      end
      e
    end

    # The prelude's primitive that prints floats.
    FLOAT_TEXT = "SpkFloat"

    # A `String` showing `e`, of type `type`, when it needs more than
    # `string`: nil, a float, an `Array`, a `Hash` or a tuple; nil otherwise.
    # `quoted` shows a `String` in quotes, as an element.
    private def shown(e : Expr, type : TypeNode, quoted : Bool) : Expr?
      type = unseen(type)
      if type.is_a?(UnionType) && (rest = without_none(type))
        own_nil(type, e)
        name = fresh("s")
        @decided = true
        return Case.new(e.line, e.col, expr(e), [When.new(e.line, e.col, [TypePattern.new(e.line, e.col, name, rest).as(Expr)], [piece(Ident.new(e.line, e.col, name), rest, quoted)] of Expr)], [StrLit.new(e.line, e.col, ["nil"] of String | Expr).as(Expr)])
      end
      return unless type.is_a?(NamedType) || type.is_a?(TupleType)
      if type.is_a?(TupleType)
        @decided = true
        return tuple_shown(e, type)
      end
      case type.name
      when "F32", "F64"
        @decided = true
        Call.new(e.line, e.col, TypeRef.new(e.line, e.col, NamedType.new(e.line, e.col, FLOAT_TEXT)), type.name.downcase, [expr(e)] of Expr, [] of NamedArg, nil, true, e.line, e.col)
      when "Array"          then (element = type.args[0]?) && sequence_shown(e, element)
      when "HashMap", "Map" then (key = type.args[0]?) && (value = type.args[1]?) && hash_shown(e, key, value)
      end
    end

    # A `String` showing `e` as an element: `shown`, a quoted `String`, or
    # its `string`.
    # The text of a failure's value, once its type is known.
    private def inspected(e : Inspect) : Expr
      type = type_of(e.expr).try { |printed| PonyType.parse(printed) } || return e
      @decided = true
      @inspecting = true
      piece(e.expr, unseen(type), true)
    ensure
      @inspecting = false
    end

    @inspecting = false

    # The program's types without a `string` to show them by.
    private def textless : Set(String)
      @textless ||= @programs.flat_map(&.items.select(TypeDecl)).reject { |decl| decl.reopens || decl.methods.any?(&.name.==("string")) }.map(&.name).to_set
    end

    @textless : Set(String)?

    private def piece(e : Expr, type : TypeNode, quoted : Bool) : Expr
      if quoted && type.is_a?(NamedType) && type.name == "String"
        return StrLit.new(e.line, e.col, ["\"", e, "\""] of String | Expr)
      end
      if @inspecting && type.is_a?(NamedType) && textless.includes?(type.name)
        return StrLit.new(e.line, e.col, [type.name] of String | Expr)
      end
      shown(e, type, quoted) || Call.new(e.line, e.col, e, "string", [] of Expr, [] of NamedArg, nil, true, e.line, e.col)
    end

    private def without_none(type : UnionType) : TypeNode?
      rest = type.types.reject { |each| each.is_a?(NamedType) && each.name == "None" }
      return if rest.size == type.types.size || rest.empty?
      rest.size == 1 ? rest[0] : UnionType.new(type.line, type.col, rest)
    end

    # `[a, b]`: each element shown, between brackets.
    private def sequence_shown(e : Expr, element : TypeNode) : Expr
      @decided = true
      at = {e.line, e.col}
      seq, acc = collection_start(e, "[")
      item = fresh("e")
      index = fresh("i")
      body = [
        If.new(*at, Binary.new(*at, ">", Ident.new(*at, index), IntLit.new(*at, "0", nil)), [append(acc, StrLit.new(*at, [", "] of String | Expr))] of Expr, nil),
        append(acc, piece(Ident.new(*at, item), element, true)),
      ] of Expr
      seq << Call.new(*at, Ident.new(*at, seq_subject(seq)), "each_with_index", [] of Expr, [] of NamedArg, Lambda.new(*at, [Param.new(*at, item, nil, nil), Param.new(*at, index, nil, nil)], body), false, *at)
      collection_end(e, seq, acc, "]")
    end

    # `{k => v, …}`: each pair shown, between braces.
    private def hash_shown(e : Expr, key : TypeNode, value : TypeNode) : Expr
      @decided = true
      at = {e.line, e.col}
      seq, acc = collection_start(e, "{")
      first = fresh("first")
      seq << Assign.new(*at, Ident.new(*at, first), BoolLit.new(*at, true), nil)
      k = fresh("k")
      v = fresh("v")
      body = [
        If.new(*at, Ident.new(*at, first), [append(acc, StrLit.new(*at, [", "] of String | Expr))] of Expr, nil, negate: true),
        Assign.new(*at, Ident.new(*at, first), BoolLit.new(*at, false), nil),
        append(acc, piece(Ident.new(*at, k), key, true)),
        append(acc, StrLit.new(*at, [" => "] of String | Expr)),
        append(acc, piece(Ident.new(*at, v), value, true)),
      ] of Expr
      seq << Call.new(*at, Ident.new(*at, seq_subject(seq)), "each_with_index", [] of Expr, [] of NamedArg, Lambda.new(*at, [Param.new(*at, v, nil, nil), Param.new(*at, k, nil, nil)], body), false, *at)
      collection_end(e, seq, acc, "}")
    end

    # `{a, b}`: each member shown, between braces.
    private def tuple_shown(e : Expr, type : TupleType) : Expr
      at = {e.line, e.col}
      seq, acc = collection_start(e, "{")
      type.types.each_with_index do |member, i|
        seq << append(acc, StrLit.new(*at, [", "] of String | Expr)) if i > 0
        seq << append(acc, piece(FieldRead.new(*at, Ident.new(*at, seq_subject(seq)), "_#{i + 1}"), member, true))
      end
      collection_end(e, seq, acc, "}")
    end

    # The statements that bind the shown value once, and start the text
    # with `open`; and the text's local.
    private def collection_start(e : Expr, open : String) : {Array(Expr), String}
      at = {e.line, e.col}
      subject = fresh("value")
      acc = fresh("text")
      seq = [
        Assign.new(*at, Ident.new(*at, subject), expr(e), nil),
        Assign.new(*at, Ident.new(*at, acc), StrLit.new(*at, [open] of String | Expr), nil),
      ] of Expr
      {seq, acc}
    end

    private def seq_subject(seq : Array(Expr)) : String
      seq[0].as(Assign).target.as(Ident).name
    end

    private def collection_end(e : Expr, seq : Array(Expr), acc : String, close : String) : Expr
      seq << append(acc, StrLit.new(e.line, e.col, [close] of String | Expr))
      seq << Ident.new(e.line, e.col, acc)
      Sequence.new(e.line, e.col, seq)
    end

    private def append(acc : String, piece : Expr) : Expr
      OpAssign.new(piece.line, piece.col, Ident.new(piece.line, piece.col, acc), "+", piece)
    end

    # A hash literal's `K` and `V`: the union of its keys' types and of its
    # values' types, each a literal's own or read from a round.
    private def hash_literal(e : HashLit) : Expr
      unless e.key_type && e.value_type
        keys = e.keys.map { |key| entry_type(key) }
        values = e.values.map { |value| entry_type(value) }
        if keys.all? && values.all?
          e.key_type = union_of(e, keys.compact)
          e.value_type = union_of(e, values.compact)
          @decided = true
        end
      end
      children(e)
    end

    private def entry_type(e : Expr) : TypeNode?
      case e
      when IntLit   then NamedType.new(e.line, e.col, e.suffix || "I32", cap: "val")
      when FloatLit then NamedType.new(e.line, e.col, e.suffix || "F64", cap: "val")
      when StrLit   then NamedType.new(e.line, e.col, "String", cap: "val")
      when BoolLit  then NamedType.new(e.line, e.col, "Bool", cap: "val")
      else               (nested_literal(e) if collection?(e)) || type_of(e).try { |printed| PonyType.parse(printed) }
      end
    end

    private def union_of(at : Expr, types : Array(TypeNode)) : TypeNode
      distinct = types.uniq { |type| PonyType.to_pony(type) }
      distinct.size == 1 ? distinct[0] : UnionType.new(at.line, at.col, distinct)
    end

    private def literal?(e : Expr) : Bool
      e.is_a?(IntLit) || e.is_a?(FloatLit) || e.is_a?(StrLit) || e.is_a?(CharLit) || e.is_a?(BoolLit)
    end

    # The terms of a condition joined by `&&`, or nil while one waits for
    # its subject's type.
    private def terms(cond : Expr) : Array(Term)?
      parts = [] of Expr
      flatten(cond, parts)
      found = parts.map { |part| term(part) }
      return if found.any?(Nil)
      found.compact
    end

    private def flatten(e : Expr, into : Array(Expr), op : String = "&&") : Nil
      if e.is_a?(Binary) && e.op == op
        flatten(e.left, into, op)
        flatten(e.right, into, op)
      elsif e.is_a?(Paren) && e.expr.is_a?(Binary) && e.expr.as(Binary).op == op
        flatten(e.expr, into, op)
      else
        into << e
      end
    end

    # The one term of `cond`, inverted when `negate` is set; nil while it
    # waits, or when `cond` joins several.
    private def single_term(cond : Expr, negate : Bool) : Term?
      return if cond.is_a?(Binary) && cond.op == "&&"
      term = term(cond) || return
      return term unless negate
      case term.kind
      when :present then Term.new(:absent, term.expr, term.subject, term.local, term.type)
      when :absent  then Term.new(:present, term.expr, term.subject, term.local, term.type)
      else               Term.new(:plain, Unary.new(cond.line, cond.col, "!", term.expr))
      end
    end

    # What one term tests; nil while its subject's type is unknown.
    private def term(e : Expr) : Term?
      while e.is_a?(Paren) && !e.expr.is_a?(Binary)
        e = e.expr
      end
      case e
      when Unary
        return Term.new(:plain, e) unless e.op == "!"
        inner = term(e.operand) || return
        case inner.kind
        when :present then Term.new(:absent, e, inner.subject, inner.local, inner.type)
        when :absent  then Term.new(:present, e, inner.subject, inner.local, inner.type)
        else               Term.new(:plain, e)
        end
      when Call
        recv = e.recv
        return Term.new(:plain, e) if narrowed_nil?(e)
        if e.name == "nil?" && e.args.empty? && recv
          type = optional(recv)
          return Term.new(:plain, e) if type.nil? && @known.has_key?(recv.object_id)
          return unless type
          return Term.new(:absent, e, recv, local_name(recv), type)
        end
        maybe(e, e, nil)
      when Assign                                                    then assigned_term(e)
      when Ident                                                     then maybe(e, e, local_name(e))
      when IVarRef, FieldRead, Index, Sequence, RunOnce, Case, Begin then maybe(e, e, nil)
      else                                                                Term.new(:plain, e)
      end
    end

    # What `v = expr` or `@v = expr` tests: the value it assigns.
    private def assigned_term(e : Assign) : Term?
      target = e.target
      return Term.new(:plain, e) unless target.is_a?(Ident | IVarRef)
      maybe(e, e.value, target.is_a?(Ident) ? target.name : nil)
    end

    # A term whose `subject` may be a `Bool` or an optional, by its type.
    private def maybe(e : Expr, subject : Expr, local : String?) : Term?
      Walk.find(subject) do |x|
        settle(x) if x.is_a?(Case)
        false
      end
      return if unsettled_chain?(subject)
      printed = type_of(subject) || return
      return Term.new(:plain, e) if bool?(printed)
      type = without_nil(printed, subject)
      if type.is_a?(NamedType) && type.name == "Bool"
        raise ParseError.new("a `Bool?` condition is ambiguous: compare it, as in `x == true`", subject.line, subject.col)
      end
      if type.is_a?(UnionType) && type.types.any? { |each| each.is_a?(NamedType) && each.name == "Bool" }
        raise ParseError.new("a condition on `#{shown(printed)}` is ambiguous, as its `false` and its `nil` differ: compare it, or match it with `case`", subject.line, subject.col)
      end
      unless type
        return Term.new(:plain, BoolLit.new(e.line, e.col, true)) if e.is_a?(Ident) && e.name.matches?(NARROWED)
        what = subject.is_a?(Ident) ? "`#{subject.name}`" : "this value"
        raise ParseError.new("a condition needs a `Bool` or an optional, and #{what} is `#{shown(printed)}`", subject.line, subject.col)
      end
      Term.new(:present, e, subject, local, type)
    end

    # The name of a local narrowed already, which is never nil.
    NARROWED = /\Aspk_n\d+_/

    # Whether `e` is `x.nil?` with `x` narrowed already.
    private def narrowed_nil?(e : Call) : Bool
      recv = e.recv
      e.name == "nil?" && e.args.empty? && recv.is_a?(Ident) && recv.name.matches?(NARROWED)
    end

    private def local_name(e : Expr) : String?
      e.is_a?(Ident) && @locals.includes?(e.name) ? e.name : nil
    end

    # The terms joined by `&&`, each made a `Bool`.
    private def conjunction(at : Expr, terms : Array(Term)) : Expr
      tests = terms.map { |term| test(term) }
      tests.reduce { |left, right| Binary.new(at.line, at.col, "&&", left, right) }
    end

    # What reads a term's subject: for `v = expr`, the assignment.
    private def read(term : Term) : Expr?
      term.expr.is_a?(Assign) ? term.expr : term.subject
    end

    private def test(term : Term) : Expr
      subject = read(term)
      case term.kind
      when :present
        subject ? Unary.new(subject.line, subject.col, "!", Call.new(subject.line, subject.col, expr(subject), "nil?", [] of Expr, [] of NamedArg, nil, false, subject.line, subject.col)) : expr(term.expr)
      else
        expr(term.expr)
      end
    end

    # A condition made a `Bool`: an optional becomes a test for nil.
    private def truth(cond : Expr) : Expr
      chain = unwrapped(cond)
      if chain.is_a?(Binary) && (held = assigned_first(chain))
        return Paren.new(cond.line, cond.col, expr(held))
      end
      found = terms(cond) || return pending_chain(cond)
      conjunction(cond, found)
    end

    # The type of `e` without `Nil`, when `e` is optional; nil when it is
    # not, or while its type is unknown.
    private def optional(e : Expr) : TypeNode?
      printed = type_of(e) || return
      without_nil(printed, e)
    end

    # The printed type of `e`, from a round; nil, with a probe asked for,
    # while it is unknown.
    private def type_of(e : Expr) : String?
      return if @abandoned.includes?(e.object_id) || (e.is_a?(Ident) && @waiting.includes?(e.name)) || untyped_hash?(e)
      if known = @known[e.object_id]?
        return known
      end
      @column += 1
      pos = {e.line, @column}
      @probes[e.object_id] = pos
      @decided = true if @asked.add?(e.object_id)
      @subjects[{@file, *pos}] = e.object_id
      @unsure << e.object_id if e.is_a?(Ident) && @provisional.includes?(e.name)
      nil
    end

    private def stubbed_call?(e : Expr) : Bool
      while e.is_a?(Paren)
        e = e.expr
      end
      e.is_a?(Call) && !e.block.nil? && @stubbed.includes?(e.name)
    end

    private def bool?(printed : String) : Bool
      printed.starts_with?("Bool ") || printed == "Bool"
    end

    # The type printed as `printed`, of `at`, without `Nil`; nil when it has
    # none.
    private def without_nil(printed : String, at : Expr) : TypeNode?
      type = PonyType.parse(printed)
      return unless type.is_a?(UnionType)
      rest = type.types.reject { |each| each.is_a?(NamedType) && each.name == "None" }.map do |each|
        each.is_a?(NamedType) ? NamedType.new(each.line, each.col, each.name, each.args, each.cap, nil).as(TypeNode) : each
      end
      return if rest.size == type.types.size || rest.empty?
      own_nil(type, at)
      rest.size == 1 ? rest[0] : UnionType.new(type.line, type.col, rest)
    end

    # Raises when a member of the optional `type`, of `at`, is a type
    # parameter that may stand for an optional: its `nil` and a missing
    # value could not be told apart.
    private def own_nil(type : UnionType, at : Expr) : Nil
      type.types.each do |each|
        member = each.is_a?(ArrowType) ? each.right : each
        next unless member.is_a?(NamedType) && member.cap.try(&.starts_with?('#'))
        raise ParseError.new("`#{member.name}` may itself be an optional, so a missing value cannot be told from a `nil` one here: use the form that fails, as in `a[i]! rescue d`", at.line, at.col)
      end
    end

    private def shown(printed : String) : String
      PonyType.parse(printed).try { |type| PonyType.to_sparkle(Narrowing.capless(type)) } || printed
    end

    # `type` with the capabilities of its named types left out, as an error
    # message shows it.
    protected def self.capless(type : TypeNode) : TypeNode
      case type
      when NamedType then NamedType.new(type.line, type.col, type.name, type.args.map { |arg| capless(arg) })
      when UnionType then UnionType.new(type.line, type.col, type.types.map { |each| capless(each) })
      when TupleType then TupleType.new(type.line, type.col, type.types.map { |each| capless(each) })
      else                type
      end
    end

    private def fresh(name : String) : String
      @fresh += 1
      "spk_n#{@fresh}_#{name}"
    end

    private def rename(list : Array(Expr), from : String, to : String) : Array(Expr)
      renamer = Renamer.new(from, to)
      list.map { |e| renamer.expr(e) }
    end

    private def rename_expr(e : Expr, from : String, to : String) : Expr
      Renamer.new(from, to).expr(e)
    end
  end
end
