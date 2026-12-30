require "./ast"
require "./drops"
require "./rules"
require "./pony_type"

module Sparkle
  # Rewrites contract clauses (`expects`, `guarantees`, `maintains`) into
  # plain methods, before lowering. A method with clauses becomes a wrapper
  # that checks them around its body, renamed `_spk_name`; a constructor
  # checks them before and after its own body; a type's `maintains` becomes
  # the `box` method `_spk_maintains`. A failed check calls
  # `_SpkContract.fail`, which `ContractSupport` declares. Raises a
  # `ParseError` at a clause the rules forbid.
  class Contracts
    SUPPORT     = "_SpkContract"
    VIEW        = "spk_view"
    RESULT      = "spk_result"
    RESULT_VIEW = "spk_result_view"
    MAINTAINS   = "_spk_maintains"
    AFTER       = "spk_after"
    WITH_STATE  = %w[class actor struct]

    # Rewrites the types of `program`, read from the file named `file`.
    # Keeps every clause when `all` is set, otherwise only `expects`, and
    # leaves out the checks of the clauses `drops` names as proved. With
    # `drops`, a loop's or block's `maintains` that is not proved is kept
    # even without `all`, as what `drops` names may rest on it. A `trusted`
    # method keeps every clause.
    # Returns whether any check was generated.
    def self.apply(program : Program, file : String, all : Bool = true, drops : Drops? = nil) : Bool
      program.items.select(TypeDecl).map { |decl| new(File.basename(file), decl, all, drops, file).apply }.includes?(true)
    end

    # Raises a `ParseError` for a clause in `program` that stands where none
    # may, as `apply` does, and makes no checks.
    def self.validate(program : Program, file : String) : Nil
      program.items.select(TypeDecl).each { |decl| new(File.basename(file), decl, true, nil, file).validate }
    end

    # Whether `m` yields to a block.
    def self.yields?(m : Method) : Bool
      m.body.try(&.any? { |stmt| Walk.find(stmt, &.is_a?(Yield)) }) || false
    end

    # Whether `m` may change its object.
    def self.changes?(m : Method) : Bool
      m.cap == "ref" || (m.cap.nil? && Rules.mutating_name?(m.name))
    end

    # Whether a call of `m` has a value.
    def self.returns_value?(m : Method) : Bool
      ret = m.ret
      !m.self_recv && m.kind != "be" && !ret.nil? && PonyType.to_pony(ret) != "None"
    end

    # The declarations `_SpkContract.fail` needs, added to one program of a package.
    def self.support(program : Program) : Nil
      program.items << ContractSupport.new(1, 1)
    end

    # What an `expects` may ask an `iso` argument.
    SIZES = %w[size empty?]

    # The `iso` arguments of the method whose `expects` is being made.
    @isolated = Set(String).new
    @args = Hash(String, String).new
    @olds = [] of {String, Old, Expr}
    @result_used = false
    @view_used = false

    def initialize(@file : String, @decl : TypeDecl, @all : Bool, @drops : Drops?, @path : String)
    end

    def validate : Nil
      if Rules.inline_only?(@decl)
        @decl.methods.each { |method| (method.expects.first? || method.guarantees.first? || loop_clauses(method).first?).try { |clause| unsupported(clause, "an inline-only method") } }
        return
      end
      first = @decl.maintains.first?
      if first && !WITH_STATE.includes?(@decl.kind)
        raise ParseError.new("`maintains` is not supported in a #{@decl.kind} yet", first.line, first.col)
      end
      @decl.methods.each { |method| validate(method) }
    end

    def apply : Bool
      validate
      return false if Rules.inline_only?(@decl)
      maintains = @decl.maintains
      used = false
      any_checked = false
      methods = [] of Method
      @decl.methods.each do |method|
        kept = @all || method.trusted
        used = true if (kept || @drops) && loop_checks(method)
        if method.body.nil?
          methods << method
          next
        end
        guarantees = kept ? method.guarantees.reject { |clause| proved?([clause], Drops.guarantees(label(method))) } : [] of Clause
        checked = kept && !maintains.empty? && maintained?(method) && !proved?(maintains, Drops.after(label(method)))
        any_checked ||= checked
        if method.expects.empty? && guarantees.empty? && !checked
          methods << method
          next
        end
        used = true
        if method.self_recv
          methods << constructor(method, guarantees, checked)
        else
          methods.concat(wrapped(method, guarantees, checked))
        end
      end
      methods << maintains_method(maintains) if any_checked
      @decl.methods = methods
      used
    end

    # Whether `drops` lets the one check of `clauses` with `op` be left out.
    private def proved?(clauses : Array(Clause), op : String) : Bool
      drops = @drops || return false
      drops.drop_clauses?(@path, clauses, op)
    end

    private def validate(m : Method) : Nil
      first = m.expects.first? || m.guarantees.first?
      return unless first
      unsupported(first, "a yielding method") if Contracts.yields?(m)
      unsupported(first, "a `tag` method") if m.cap == "tag"
      validate_places(m)
      if (g = m.guarantees.first?) && m.kind == "be"
        raise ParseError.new("a message handler cannot have `#{g.kind}`: no caller sees its end", g.line, g.col)
      end
      return if m.body || Contracts.returns_value?(m)
      used = m.guarantees.find { |clause| Walk.find(clause.cond, &.is_a?(ResultRef)) } || return
      raise ParseError.new("`result` in a method that returns nothing", used.line, used.col)
    end

    private def unsupported(at : Clause, what : String) : NoReturn
      raise ParseError.new("clauses on #{what} are not supported yet", at.line, at.col)
    end

    private def reset : Nil
      @args = Hash(String, String).new
      @olds = [] of {String, Old, Expr}
      @keeps = [] of Expr
      @result_used = false
      @view_used = false
    end

    # Whether `maintains` is checked after `m`: a constructor, a handler,
    # or a public `ref` method that does not yield.
    private def maintained?(m : Method) : Bool
      return false if m.name.starts_with?('_') || m.kind == "abstract" || Contracts.yields?(m)
      m.self_recv || m.kind == "be" || Contracts.changes?(m)
    end

    private def label(m : Method) : String
      "#{@decl.name}.#{m.name}"
    end

    # The wrapper, then the body under its new name.
    private def wrapped(m : Method, guarantees : Array(Clause), checked : Bool) : Array(Method)
      partial = m.name.ends_with?('!')
      body_name = "_spk_#{Rules.pony_method_name(m.name, false)}#{partial ? "!" : ""}"
      body_cap = m.kind == "be" || Contracts.changes?(m) ? "ref" : m.cap
      params = m.params.map { |param| Param.new(param.line, param.col, param.name, param.type, nil) }
      body = Method.new(m.line, m.col, "def", body_cap, false, body_name, params, m.ret, m.body, m.name_line, m.name_col)

      value = Contracts.returns_value?(m)
      reset
      expects = conditions(m, m.expects)
      promises = conditions(m, guarantees)
      if @result_used && !value
        raise ParseError.new("`result` in a method that returns nothing", guarantees.first.line, guarantees.first.col)
      end

      stmts = views(m, !(m.expects.empty? && guarantees.empty?))
      stmts.concat(expects)
      stmts.concat(old_values(m))
      stmts.concat(@keeps)
      call : Expr = Call.new(m.line, m.col, nil, body_name, m.params.map { |param| argument(param) }, [] of NamedArg, nil, true, m.line, m.col)
      call = Begin.new(m.line, m.col, [call] of Expr, [maintains_call(m), Raise.new(m.line, m.col)] of Expr, nil) if partial && checked
      ret = m.ret
      if value && ret
        stmts << Assign.new(m.line, m.col, ident(m, RESULT), call, nil)
        stmts << Assign.new(m.line, m.col, ident(m, RESULT_VIEW), ident(m, RESULT), box_of(ret)) if @result_used
      else
        stmts << call
      end
      stmts.concat(promises)
      stmts << maintains_call(m) if checked
      stmts << Consume.new(m.line, m.col, ident(m, RESULT)) if value
      wrapper = Method.new(m.line, m.col, m.kind, m.cap, false, m.name, m.params, m.ret, stmts, m.name_line, m.name_col)
      [wrapper, body]
    end

    # Checks before and after the body, which a constructor cannot delegate.
    private def constructor(m : Method, guarantees : Array(Clause), checked : Bool) : Method
      body = m.body || [] of Expr
      if (checked || !guarantees.empty?) && (ret = find(body, &.is_a?(Return)))
        raise ParseError.new("`return` in a constructor with contracts is not supported yet", ret.line, ret.col)
      end
      reset
      expects = conditions(m, m.expects)
      if @view_used && (first = m.expects.first?)
        raise ParseError.new("a constructor's `expects` can only read its arguments", first.line, first.col)
      end
      promises = conditions(m, guarantees)
      if (word = @olds.first? ? "old" : (@result_used ? "result" : nil)) && (g = guarantees.first?)
        raise ParseError.new("`#{word}` cannot be used in a constructor's `guarantees`", g.line, g.col)
      end
      stmts = views(m, false)
      stmts.concat(expects)
      stmts.concat(body)
      stmts << Assign.new(m.line, m.col, ident(m, VIEW), SelfRef.new(m.line, m.col), view_type(m)) unless guarantees.empty?
      stmts.concat(promises)
      stmts << maintains_call(m) if checked
      Method.new(m.line, m.col, m.kind, m.cap, true, m.name, m.params, m.ret, stmts, m.name_line, m.name_col)
    end

    private def maintains_method(clauses : Array(Clause)) : Method
      first = clauses.first
      checks = clauses.map do |clause|
        message = StrLit.new(clause.line, clause.col, ["#{place(clause)}: contract failed after ", ident(clause, AFTER), ": maintains #{escape(clause.text)}"] of String | Expr)
        check(clause, clause.cond, message).as(Expr)
      end
      param = Param.new(first.line, first.col, AFTER, NamedType.new(first.line, first.col, "String"), nil)
      Method.new(first.line, first.col, "def", "box", false, MAINTAINS, [param], nil, checks, first.line, first.col)
    end

    private def maintains_call(m : Method) : Expr
      Call.new(m.line, m.col, nil, MAINTAINS, [StrLit.new(m.line, m.col, [label(m)] of String | Expr)] of Expr, [] of NamedArg, nil, true, m.line, m.col)
    end

    # `spk_view` and the argument aliases the conditions use.
    private def views(m : Method, view : Bool) : Array(Expr)
      stmts = [] of Expr
      stmts << Assign.new(m.line, m.col, ident(m, VIEW), SelfRef.new(m.line, m.col), view_type(m)) if view
      m.params.each do |param|
        name = @args[param.name]?
        type = param.type
        stmts << Assign.new(param.line, param.col, ident(param, name), ident(param, param.name), box_of(type)) if name && type
      end
      stmts
    end

    # The values that `old` keeps, each under a name declared where `m` is:
    # a name must not be used before its place in the source.
    private def old_values(m : Method) : Array(Expr)
      @olds.flat_map do |name, old, value|
        keep = Call.new(old.line, old.col, TypeRef.new(old.line, old.col, NamedType.new(old.line, old.col, SUPPORT)), "keep", [ident(old, name)] of Expr, [] of NamedArg, nil, true, old.line, old.col)
        [Assign.new(old.line, old.col, ident(m, name), value, nil), keep] of Expr
      end
    end

    private def view_type(m : Method) : TypeNode
      args = @decl.tparams.map { |tparam| NamedType.new(m.line, m.col, tparam.name).as(TypeNode) }
      NamedType.new(m.line, m.col, @decl.name, args, "box")
    end

    private def box_of(t : TypeNode) : TypeNode
      ArrowType.new(t.line, t.col, CapType.new(t.line, t.col, "box"), t)
    end

    private def argument(param : Param) : Expr
      arg = ident(param, param.name)
      type = param.type
      type.is_a?(NamedType) && (type.cap == "iso" || type.cap == "trn") ? Consume.new(param.line, param.col, arg) : arg
    end

    # One check per condition, each seeing `self` and the arguments read-only.
    private def conditions(m : Method, clauses : Array(Clause)) : Array(Expr)
      params = m.params.map(&.name).to_set
      isolated = m.params.select { |param| param.type.as?(NamedType).try(&.cap) == "iso" }.map(&.name).to_set
      clauses.flat_map do |clause|
        places = clause.cond
        next place_checks(m, clause, places, params) if places.is_a?(Places)
        @isolated = clause.kind == "expects" ? isolated : Set(String).new
        message = StrLit.new(clause.line, clause.col, ["#{place(clause)}: contract failed in #{Rules.without_holders(label(m))}: #{clause.kind} #{escape(clause.text)}"] of String | Expr)
        [check(clause, view(clause.cond.clone, params, Set(String).new), message).as(Expr)]
      end
    end

    # Each loop's and block's `maintains` in `m`, made into checks: a loop's
    # run before each test of its condition (spec, *`maintains` on a loop*),
    # a block's at the start and end of each run (*`maintains` in a block*).
    # Returns whether there were any.
    private def loop_checks(m : Method) : Bool
      found = false
      loops(m).each do |e|
        clauses = maintains_of(e).reject { |clause| proved?([clause], Drops::MAINTAINS) }
        next if clauses.empty?
        found = true
        make = -> { clauses.map { |clause| loop_check(m, clause) } }
        case e
        when While then e.checks = make.call
        when Call
          block = e.block || next
          if Contracts.endless?(e)
            block.checks = make.call
          else
            block.body = checked_runs(block.body, make, !Rules::LOOP_METHODS.includes?(e.name))
          end
        end
      end
      checkpoints(m).each do |point|
        clauses = point.clauses.reject { |clause| proved?([clause], Drops::MAINTAINS) }
        next if clauses.empty?
        found = true
        point.checks = clauses.map { |clause| loop_check(m, clause) }
      end
      found
    end

    # The checkpoints in `m`'s body (spec, *`maintains` after statements*).
    private def checkpoints(m : Method) : Array(Checkpoint)
      found = [] of Checkpoint
      (m.body || return found).each do |stmt|
        Walk.find(stmt) do |e|
          found << e if e.is_a?(Checkpoint)
          false
        end
      end
      found
    end

    # `loop do`, which is a loop, not a block.
    def self.endless?(call : Call) : Bool
      call.recv.nil? && call.name == "loop" && !!call.block.try(&.params.empty?)
    end

    private def loop_check(m : Method, clause : Clause) : Expr
      message = StrLit.new(clause.line, clause.col, ["#{place(clause)}: contract failed in #{label(m)}: maintains #{escape(clause.text)}"] of String | Expr)
      check(clause, clause.cond.clone, message).as(Expr)
    end

    # A block's body with the checks first, last and before each of its own
    # `next`s. When the block's value may be used, the last statement's
    # value and `next`'s are held while the checks run.
    private def checked_runs(body : Array(Expr), make : Proc(Array(Expr)), valued : Bool) : Array(Expr)
      out = make.call
      body.each_with_index do |stmt, i|
        if i < body.size - 1 || stmt.is_a?(Next | Break | Return | Raise | Unreachable)
          out.concat(own_nexts([stmt], make))
        elsif valued && kept?(stmt)
          name = kept_name
          out << Assign.new(stmt.line, stmt.col, Ident.new(stmt.line, stmt.col, name), own_next(stmt, make), nil)
          out.concat(make.call)
          out << Ident.new(stmt.line, stmt.col, name)
        else
          out.concat(own_nexts([stmt], make))
          out.concat(make.call)
        end
      end
      out.concat(make.call) if body.empty?
      out
    end

    # Whether a block's last statement has a value to hold.
    private def kept?(stmt : Expr) : Bool
      case stmt
      when While    then false
      when Assign   then !stmt.multiple && stmt.target.is_a?(Ident | IVarRef)
      when OpAssign then stmt.target.is_a?(Ident | IVarRef)
      else               true
      end
    end

    @kept = 0

    private def kept_name : String
      "spk_kept#{@kept += 1}"
    end

    # Statements with the checks spliced in before each `next` that ends
    # this block's run, in the branches of `if`, `case` and `begin`.
    private def own_nexts(list : Array(Expr), make : Proc(Array(Expr))) : Array(Expr)
      list.flat_map do |stmt|
        case stmt
        when Next then checked_next(stmt, make)
        when If
          stmt.cond = own_next(stmt.cond, make)
          stmt.then_ = own_nexts(stmt.then_, make)
          stmt.else_ = stmt.else_.try { |branch| own_nexts(branch, make) }
          [stmt.as(Expr)]
        when Case
          stmt.subject = own_next(stmt.subject, make)
          stmt.whens.each { |branch| branch.body = own_nexts(branch.body, make) }
          stmt.else_ = stmt.else_.try { |branch| own_nexts(branch, make) }
          [stmt.as(Expr)]
        when Begin
          stmt.body = own_nexts(stmt.body, make)
          stmt.rescue_body = stmt.rescue_body.try { |branch| own_nexts(branch, make) }
          stmt.ensure_body = stmt.ensure_body.try { |branch| own_nexts(branch, make) }
          [stmt.as(Expr)]
        else [own_next(stmt, make)]
        end
      end
    end

    # The checks, then the `next`, its value held while they run.
    private def checked_next(e : Next, make : Proc(Array(Expr))) : Array(Expr)
      value = e.value || return make.call + [e.as(Expr)]
      name = kept_name
      hold = Assign.new(e.line, e.col, Ident.new(e.line, e.col, name), value, nil).as(Expr)
      [hold] + make.call + [Next.new(e.line, e.col, Ident.new(e.line, e.col, name)).as(Expr)]
    end

    # `e` with the checks before each `next` inside an expression, such as
    # `x || next`, that ends this block's run; not one in a nested loop or
    # block.
    private def own_next(e : Expr, make : Proc(Array(Expr))) : Expr
      case e
      when Next  then Sequence.new(e.line, e.col, checked_next(e, make))
      when While then e
      when Call
        e.recv = e.recv.try { |recv| own_next(recv, make) }
        e.args.map! { |arg| own_next(arg, make) }
        e.named.each { |arg| arg.value = own_next(arg.value, make) }
        e
      else
        Walk.map_children(e) { |child| own_next(child, make) }
        e
      end
    end

    private def loop_clauses(m : Method) : Array(Clause)
      loops(m).flat_map { |e| maintains_of(e) } + checkpoints(m).flat_map(&.clauses)
    end

    private def maintains_of(e : Expr) : Array(Clause)
      case e
      when While then e.maintains
      when Call  then e.block.try(&.maintains) || [] of Clause
      else            [] of Clause
      end
    end

    # The loops and the calls with a block in `m`'s body.
    private def loops(m : Method) : Array(Expr)
      found = [] of Expr
      (m.body || return found).each do |stmt|
        Walk.find(stmt) do |e|
          found << e if e.is_a?(While) || (e.is_a?(Call) && e.block)
          false
        end
      end
      found
    end

    private def check(clause : Clause, cond : Expr, message : StrLit) : Expr
      fail = Call.new(clause.line, clause.col, TypeRef.new(clause.line, clause.col, NamedType.new(clause.line, clause.col, SUPPORT)), "fail", [message] of Expr, [] of NamedArg, nil, true, clause.line, clause.col)
      If.new(clause.line, clause.col, cond, [fail] of Expr, nil, true)
    end

    private def place(clause : Clause) : String
      if source = clause.source
        return "#{File.basename(source.file)}:#{source.line}:#{source.col}"
      end
      "#{@file}:#{clause.line}:#{clause.col}"
    end

    private def escape(text : String) : String
      text.gsub('\\', "\\\\").gsub('"', "\\\"")
    end

    private def ident(at : Node, name : String) : Ident
      Ident.new(at.line, at.col, name)
    end

    # `e` with `self`, fields and calls on `self` read through `spk_view`,
    # arguments through their aliases, and `result` and `old(...)` replaced
    # by the locals that hold them. `locals` are block parameters in scope.
    private def view(e : Expr, params : Set(String), locals : Set(String)) : Expr
      case e
      when SelfRef then viewed(e)
      when IVarRef then FieldRead.new(e.line, e.col, viewed(e), e.name)
      when ResultRef
        @result_used = true
        ident(e, RESULT_VIEW)
      when Old
        name = "spk_old_#{@olds.size + 1}"
        @olds << {name, e, view(e.expr, params, locals)}
        ident(e, name)
      when Ident
        return e if locals.includes?(e.name)
        if params.includes?(e.name)
          alias_name = @args[e.name] ||= "spk_arg_#{e.name}"
          return ident(e, alias_name)
        end
        Call.new(e.line, e.col, viewed(e), e.name, [] of Expr, [] of NamedArg, nil, true, e.line, e.col)
      when Lambda
        inner = locals + e.params.map(&.name).to_set
        e.body = e.body.map { |stmt| view(stmt, params, inner).as(Expr) }
        e
      else
        return e if e.is_a?(Call) && sizes?(e, locals)
        block = e.is_a?(Call) ? e.block : nil
        own = e.is_a?(Call) && e.recv.nil? && !locals.includes?(e.name) && !params.includes?(e.name)
        e.block = nil if e.is_a?(Call)
        Walk.map_children(e) { |child| view(child, params, locals) }
        e.recv = viewed(e) if own && e.is_a?(Call)
        e.block = view(block, params, locals).as(Lambda) if block && e.is_a?(Call)
        e
      end
    end

    # Whether `e` asks the size of an `iso` argument, which an alias could
    # not read: it asks the argument itself, which neither call changes.
    private def sizes?(e : Call, locals : Set(String)) : Bool
      recv = e.recv
      recv.is_a?(Ident) && @isolated.includes?(recv.name) && !locals.includes?(recv.name) && SIZES.includes?(e.name) && e.args.empty?
    end

    private def viewed(at : Node) : Ident
      @view_used = true
      ident(at, VIEW)
    end

    private def find(body : Array(Expr), &block : Expr -> Bool) : Expr?
      body.each do |stmt|
        found = Walk.find(stmt, &block)
        return found if found
      end
      nil
    end
  end

  # Visits the expressions directly inside an expression.
  module Walk
    # Replaces each expression directly inside `e` with the block's result.
    # Lists are changed in place, so a reference to one stays valid.
    def self.map_children(e : Expr, &f : Expr -> Expr) : Nil
      case e
      when StrLit
        e.parts.map! { |part| part.is_a?(Expr) ? f.call(part).as(String | Expr) : part.as(String | Expr) }
      when Paren, Consume, AsCast, Old, Inspect then e.expr = f.call(e.expr)
      when Call
        e.recv = e.recv.try { |recv| f.call(recv) }
        e.args.map! { |arg| f.call(arg) }
        e.named.each { |arg| arg.value = f.call(arg.value) }
        e.block.try { |block| block.body.map! { |stmt| f.call(stmt) } }
      when FieldRead then e.recv = f.call(e.recv)
      when Index
        e.recv = f.call(e.recv)
        e.args.map! { |arg| f.call(arg) }
      when Assign, OpAssign
        e.target = f.call(e.target)
        e.value = f.call(e.value)
      when Binary
        e.left = f.call(e.left)
        e.right = f.call(e.right)
      when Unary then e.operand = f.call(e.operand)
      when Expectation
        e.subject = f.call(e.subject)
        e.args.map! { |arg| f.call(arg) }
      when Ternary
        e.cond = f.call(e.cond)
        e.then_ = f.call(e.then_)
        e.else_ = f.call(e.else_)
      when RangeLit
        e.from = f.call(e.from)
        e.to = f.call(e.to)
      else map_statements(e, f)
      end
    end

    # The children of the expressions that hold statements or lists.
    private def self.map_statements(e : Expr, f : Expr -> Expr) : Nil
      block = ->(list : Array(Expr)) { list.map! { |stmt| f.call(stmt) } }
      case e
      when Checkpoint then e.checks = block.call(e.checks)
      when Lambda, While, Sequence, RunOnce, Recover
        e.cond = f.call(e.cond) if e.is_a?(While)
        e.checks = block.call(e.checks) if e.is_a?(While) || e.is_a?(Lambda)
        e.body = block.call(e.body)
      when If
        e.cond = f.call(e.cond)
        e.then_ = block.call(e.then_)
        e.else_ = e.else_.try { |list| block.call(list) }
      when Case
        e.subject = f.call(e.subject)
        e.whens.each do |branch|
          branch.patterns = block.call(branch.patterns)
          branch.body = block.call(branch.body)
        end
        e.else_ = e.else_.try { |list| block.call(list) }
      when Begin
        e.body = block.call(e.body)
        e.rescue_body = e.rescue_body.try { |list| block.call(list) }
        e.ensure_body = e.ensure_body.try { |list| block.call(list) }
      when Return, Break, Next then e.value = e.value.try { |value| f.call(value) }
      when Yield               then e.args = block.call(e.args)
      when ArrayLit            then e.elems = block.call(e.elems)
      when HashLit
        e.keys = block.call(e.keys)
        e.values = block.call(e.values)
      when TupleLit, TuplePattern, Places then e.items = block.call(e.items)
      end
    end

    # Visits each expression in `list`, and in those.
    def self.each(list : Array(Expr), &visit : Expr -> Nil) : Nil
      list.each do |stmt|
        find(stmt) do |e|
          visit.call(e)
          false
        end
      end
    end

    # The first expression in `e`, itself included, for which the block is true.
    def self.find(e : Expr, &block : Expr -> Bool) : Expr?
      return e if block.call(e)
      found = nil
      map_children(e) do |child|
        found ||= find(child, &block)
        child
      end
      found
    end
  end
end
