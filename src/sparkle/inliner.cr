require "./ast"
require "./parser"
require "./pony_type"
require "./renamer"

module Sparkle
  # Inlines `yield` (spec, *yield*). A method whose body yields is never
  # compiled; each call to it with a block, in statement position, is
  # replaced by a copy of its body in which `yield a` binds the block's
  # parameters to `a` and runs the block's body. Which method a call reaches
  # is decided by its receiver's type, which the driver reads from a
  # type-checking round; `sites` lists the calls still to decide.
  #
  # Copied nodes take synthetic positions on the call's line, with columns
  # from `SYNTHETIC_COLUMN` up in program order. They are distinct, so the
  # field-or-method loop can tell them apart, and in order, as ponyc's
  # declaration-before-use check needs. `origins` maps each one back to the
  # yielding method's own position, for error messages.
  class Inliner
    SYNTHETIC_COLUMN = 100_000

    # Where a copied node came from, and the call it was copied into, or,
    # for a clause a type takes from what it includes (`taken`), the method.
    record Origin, file : String, line : Int32, col : Int32, call_file : String, call_line : Int32, call_col : Int32, taken : Bool = false

    # A call with a block to a method named like a yielding method, inside
    # type `owner` in `file`: the statement `body[index]`, or, when `setter`
    # is given, an expression that `setter` replaces. The last statement of a
    # list has both, since its value may be the list's. `chain` lists the
    # yielding methods it was copied out of, to catch one that reaches itself.
    record Site, file : String, call : Call, body : Array(Expr)?, index : Int32, owner : String, chain : Array(Method), setter : Proc(Expr, Nil)? = nil do
      def value? : Bool
        !setter.nil?
      end
    end

    getter origins : Hash({String, Int32, Int32}, Origin)
    # Notes for errors at a position in the caller, such as a `break` value
    # that is not of the method's return type.
    getter notes = {} of {String, Int32, Int32} => String

    # Calls, by name position, decided not to reach a yielding method.
    getter plain = Set({String, Int32, Int32}).new

    # The probe that stands for a call, by its name position, for one round:
    # see `decide`.
    getter probes = {} of {String, Int32, Int32} => Expr

    # A method a call can be replaced by: a yielding method, or an inline-only
    # method of a module or a reopened Pony type. `owner` is the type the
    # receiver must have; `params` reads the type variables of the method's
    # declaration in terms of the owner's type parameters.
    record Entry, method : Method, file : String, owner : TypeDecl, params : Hash(String, TypeNode)

    @yielders = {} of {String, String} => Entry
    @inline_names = Set(String).new
    @probed = {} of {String, Int32, Int32} => Hash(String, TypeNode)
    @asked = Set({String, Int32, Int32}).new
    @probe_names = {} of String => {String, Int32, Int32}
    @probe_outputs = {} of {String, Int32, Int32} => String
    @probe_receivers = {} of {String, Int32, Int32} => String
    @types = {} of String => TypeDecl
    @chains = {} of Call => Array(Method)
    @fresh = 0
    @column = SYNTHETIC_COLUMN

    # `origins` holds the synthetic positions that the programs already have.
    def initialize(files : Array(String), programs : Array(Program), origins = {} of {String, Int32, Int32} => Origin)
      @origins = origins.dup
      @column = origins.each_key.max_of?(&.[2]) || SYNTHETIC_COLUMN
      modules = {} of String => {TypeDecl, String}
      programs.each_with_index do |program, i|
        program.items.each { |item| modules[item.name] = {item, files[i]} if item.is_a?(TypeDecl) && item.kind == "module" }
      end
      programs.each_with_index do |program, i|
        program.items.each do |item|
          next unless item.is_a?(TypeDecl) && item.kind != "module"
          @types[item.name] = item unless item.reopens
          item.methods.each do |method|
            next unless item.reopens || ((body = method.body) && yields?(body))
            add(item, method, files[i], identity(item))
          end
          next unless item.reopens
          item.includes.each do |included|
            next unless included.is_a?(NamedType) && (found = modules[included.name]?)
            mod, file = found
            params = mod.tparams.each_with_index.to_h { |tparam, k| {tparam.name, included.args[k]? || NamedType.new(tparam.line, tparam.col, tparam.name).as(TypeNode)} }
            mod.methods.each { |method| add(item, method, file, params) unless @yielders[{item.name, method.name}]? }
          end
        end
      end
      @files = files
      @programs = programs
    end

    private def add(owner : TypeDecl, method : Method, file : String, params : Hash(String, TypeNode)) : Nil
      @yielders[{owner.name, method.name}] = Entry.new(method, file, owner, params)
      @inline_names << method.name if owner.reopens
    end

    private def identity(decl : TypeDecl) : Hash(String, TypeNode)
      decl.tparams.to_h { |tparam| {tparam.name, NamedType.new(tparam.line, tparam.col, tparam.name).as(TypeNode)} }
    end

    # The names of the yielding methods, which the lowerer stubs while any
    # call to one is undecided.
    def names : Set(String)
      @yielders.keys.map(&.[1]).to_set
    end

    def yielding? : Bool
      !@yielders.empty?
    end

    # The undecided calls, and any call to a yielding method's name used as
    # a value, which `decide` rejects once its type is known.
    def sites : Array(Site)
      names = self.names
      found = [] of Site
      @programs.each_with_index do |program, i|
        program.items.each do |item|
          next unless item.is_a?(TypeDecl)
          item.methods.each do |method|
            next if @yielders[{item.name, method.name}]?
            method.body.try { |body| collect(body, names, @files[i], item.name, found) }
          end
        end
      end
      found
    end

    # Replaces the call at `site` with a copy of the method that
    # `receiver_type` (as ponyc prints it; nil for a call on `self`, or
    # when the type is not known yet) has, or marks the call plain when it
    # has none. A method with `forall` types first gets a probe, which the
    # next round lowers in the call's place; the call is decided once the
    # probe's type is read (`probed`). Returns whether the call was decided
    # or probed, so that a call whose receiver's type is unknown waits.
    def decide(site : Site, receiver_type : String?) : Bool
      call = site.call
      key = {site.file, call.name_line, call.name_col}
      receiver_type = nil if receiver_type && unknown?(receiver_type)
      receiver_type ||= @probe_receivers[key]?
      return false if call.recv && receiver_type.nil?
      receiver = receiver_type.try { |printed| PonyType.parse(printed) }
      owner = receiver_type ? type_name(receiver_type) : site.owner
      entry = owner && @yielders[{owner, call.name}]?
      unless entry
        @plain << {site.file, call.name_line, call.name_col}
        return true
      end
      m = entry.method
      if site.chain.includes?(m)
        raise ParseError.new("`#{call.name}` reaches itself through a block; a yielding method cannot", call.name_line, call.name_col)
      end
      types = concrete(entry, receiver)
      unless m.forall.empty?
        if found = @probed[key]?
          types.merge!(found)
        else
          return false if @probes.has_key?(key)
          receiver_type.try { |printed| @probe_receivers[key] = printed }
          return probe(site, entry, types, key)
        end
      end
      @probes.delete(key)
      outdated(call)
      copier = Copier.new(self, site, m, entry.file, next_tag, types, receiver, entry.owner)
      if setter = site.setter
        setter.call(copier.value)
      else
        body = site.body || raise "a statement site has a body"
        body[site.index, 1] = copier.statements
      end
      true
    end

    # Drops the probes of the calls whose block holds `call`, which is about
    # to be replaced there; `decide` makes them anew.
    private def outdated(call : Call) : Nil
      @probes.reject! do |_, probe|
        Walk.find(probe) { |e| e.is_a?(Call) && !e.same?(call) && {e.name, e.name_line, e.name_col} == {call.name, call.name_line, call.name_col} }
      end
    end

    # Whether the call at `site` reaches a method to copy, by its receiver's
    # type, or cannot be said not to, while that is unknown.
    def reaches?(site : Site, receiver_type : String?) : Bool
      return true if receiver_type.nil? || unknown?(receiver_type)
      owner = type_name(receiver_type)
      !owner.nil? && @yielders.has_key?({owner, site.call.name})
    end

    # Whether ponyc printed `type` for an expression it could not type, as
    # in a round where an earlier call was still stubbed.
    private def unknown?(type : String) : Bool
      type.includes?("<type error>") || type.includes?("to_infer") || type == "function"
    end

    # Marks the undecided `sites` plain, when no round can decide them, so
    # that ponyc reports what is wrong with them.
    def give_up(sites : Array(Site)) : Nil
      sites.each { |site| @plain << {site.file, site.call.name_line, site.call.name_col} }
      @probes.clear
    end

    # Records the type ponyc gave each probe local, by its name. A fresh
    # `iso` or `trn` value, such as an interpolated string, is taken with
    # its type's own capability, as a local takes it, unless the block ends
    # with a `recover` or `consume`, which asks for one.
    def probed(types : Hash(String, String)) : Nil
      types.each do |name, printed|
        key = @probe_names[name]? || next
        found = PonyType.parse(printed) || next
        found = NamedType.new(found.line, found.col, found.name, found.args) if found.is_a?(NamedType) && found.cap.in?("iso", "trn") && !@asked.includes?(key)
        @probed[key] = {@probe_outputs[key] => found}
      end
    end

    # Whether a value of `type` is the same read through any view.
    protected def self.shared?(type : TypeNode) : Bool
      type.is_a?(NamedType) && type.cap.in?("val", "tag")
    end

    # The method's type variables as the receiver's type arguments give them,
    # read as the receiver is: `this->Array[Dog ref]` holds `this->Dog ref`.
    private def concrete(entry : Entry, receiver : TypeNode?) : Hash(String, TypeNode)
      owner_args = {} of String => TypeNode
      view, seen = receiver.is_a?(ArrowType) ? {receiver.left, receiver.right} : {nil, receiver}
      if seen.is_a?(NamedType)
        entry.owner.tparams.zip(seen.args) do |tparam, arg|
          owner_args[tparam.name] = view && !Inliner.shared?(arg) ? ArrowType.new(arg.line, arg.col, view, arg) : arg
        end
      end
      return owner_args if entry.params.empty?
      entry.params.transform_values { |type| Types.substitute(type, owner_args) }.merge(owner_args)
    end

    # The probe for `site`: a loop over an empty array of the block's
    # parameter types, whose body binds the block's value to `spk_probe_<n>`.
    private def probe(site : Site, entry : Entry, types : Hash(String, TypeNode), key : {String, Int32, Int32}) : Bool
      call = site.call
      m = entry.method
      block = call.block
      signature = m.block
      unless block && signature && (output = signature.output).is_a?(NamedType) && m.forall.includes?(output.name)
        raise ParseError.new("`#{call.name}` needs a block whose value's type is one of its `forall` names", call.name_line, call.name_col)
      end
      Inliner.loose_break(block.body).try do |jump|
        raise ParseError.new("`break` in a block whose `yield` value is used is not supported yet", jump.line, jump.col)
      end
      at = {call.line, call.col}
      inputs = signature.inputs.map { |type| Types.substitute(type, types) }
      element = inputs.size == 1 ? inputs[0] : TupleType.new(*at, inputs).as(TypeNode)
      @asked << key if block.body.last?.is_a?(Recover | Consume)
      name = "spk_probe_#{@probe_names.size + 1}"
      @probe_names[name] = key
      @probe_outputs[key] = output.name
      binds = [] of Expr
      params = block.params
      if params.size == 1
        loop_param = params[0].name
      else
        loop_param = "spk_p"
        params.each_with_index { |param, k| binds << Assign.new(*at, Ident.new(*at, param.name), FieldRead.new(*at, Ident.new(*at, loop_param), "_#{k + 1}"), nil) }
      end
      body = Inliner.without_next_values(block.body.clone)
      if params.size == 1 && element.is_a?(TupleType)
        body = body.map { |stmt| Copier.tuple_index(stmt, loop_param) }
      end
      binds << Assign.new(*at, Ident.new(*at, name), Sequence.new(*at, body), nil)
      binds << NilLit.new(*at)
      empty = Call.new(*at, TypeRef.new(*at, NamedType.new(*at, "Array", [element] of TypeNode)), "new", [] of Expr, [] of NamedArg, nil, true, *at)
      loop_block = Lambda.new(*at, [Param.new(*at, loop_param, nil, nil)], binds)
      @probes[key] = Call.new(*at, empty, "each", [] of Expr, [] of NamedArg, loop_block, false, *at)
      true
    end

    # The first `break` in `body` outside a loop or block of its own.
    protected def self.loose_break(body : Array(Expr)) : Break?
      body.each do |e|
        return e if e.is_a?(Break)
        found = nil
        Copier.map_branches(e) do |list|
          found ||= loose_break(list)
          list
        end
        return found if found
      end
      nil
    end

    # `body` with each loose `next v` made a bare `next`, so that a probe's
    # value is the block's last statement.
    protected def self.without_next_values(body : Array(Expr)) : Array(Expr)
      body.map do |e|
        if e.is_a?(Next)
          Next.new(e.line, e.col).as(Expr)
        else
          Copier.map_branches(e) { |list| without_next_values(list) }
          e
        end
      end
    end

    # Drops the yielding methods, once no call to one is left to decide.
    def finish : Nil
      @types.each_value { |decl| decl.methods.reject! { |method| @yielders[{decl.name, method.name}]? } }
      @probes.clear
    end

    protected def position(file : String, line : Int32, col : Int32, site : Site) : {Int32, Int32}
      @column += 1
      at = {site.call.line, @column}
      @origins[{site.file, at[0], at[1]}] = Origin.new(file, line, col, site.file, site.call.name_line, site.call.name_col)
      at
    end

    protected def chain(call : Call, methods : Array(Method)) : Nil
      @chains[call] = methods
    end

    # An accessor, Pony's `fun spk_yf_n(): this->T => _n`, with the capability of `m`, added once;
    # public, so that a copy in another package can call it.
    protected def accessor(owner : String, field : String, m : Method, at : Node) : String
      name = "spk_yf_#{field}"
      decl = @types[owner]
      return name if decl.methods.any? { |x| x.name == name }
      f = decl.fields.find { |x| x.name == field } || raise ParseError.new("`@#{field}` is not a field of #{owner}", at.line, at.col)
      type = f.type || raise ParseError.new("`@#{field}` has no type", f.line, f.col)
      ret = ArrowType.new(f.line, f.col, NamedType.new(f.line, f.col, "this"), type)
      decl.methods << Method.new(f.line, f.col, "def", m.cap, false, name, [] of Param, ret, [IVarRef.new(f.line, f.col, field)] of Expr, f.line, f.col)
      name
    end

    @splats = 0

    # A fresh number for a tuple taken apart into a block's parameters.
    protected def next_splat : Int32
      @splats += 1
    end

    protected def next_tag : String
      @fresh += 1
      "y#{@fresh}_"
    end

    private def type_name(printed : String) : String?
      type = PonyType.parse(printed)
      while type.is_a?(ArrowType)
        type = type.right
      end
      return type.name if type.is_a?(NamedType)
      name = printed.split("->").last.split(/[\[ ]/).first
      name.empty? ? nil : name
    end

    private def collect(body : Array(Expr), names : Set(String), file : String, owner : String, found : Array(Site)) : Nil
      body.each_with_index do |e, i|
        if site?(e, names, file)
          tail = i == body.size - 1 ? ->(x : Expr) { body[i] = x; nil } : nil
          found << Site.new(file, e.as(Call), body, i, owner, @chains[e]? || [] of Method, tail)
        end
        slots(e) do |child, setter|
          if site?(child, names, file)
            found << Site.new(file, child.as(Call), nil, 0, owner, @chains[child]? || [] of Method, setter)
          end
          value_sites(child, names, file, owner, found)
        end
        each_body(e) { |inner| collect(inner, names, file, owner, found) }
      end
    end

    # The sites in value position inside `e`, and in the statement lists of
    # those values, such as the copy of an inlined call.
    private def value_sites(e : Expr, names : Set(String), file : String, owner : String, found : Array(Site)) : Nil
      each_body(e) { |inner| collect(inner, names, file, owner, found) }
      slots(e) do |child, setter|
        if site?(child, names, file)
          found << Site.new(file, child.as(Call), nil, 0, owner, @chains[child]? || [] of Method, setter)
        end
        value_sites(child, names, file, owner, found)
      end
    end

    # A call with a block to a yielding method's name, or any call to an
    # inline-only method's name.
    private def site?(e : Expr, names : Set(String), file : String) : Bool
      e.is_a?(Call) && (!e.block.nil? || @inline_names.includes?(e.name)) && names.includes?(e.name) && !@plain.includes?({file, e.name_line, e.name_col})
    end

    # Each expression `e` holds in a value position, with a setter that
    # replaces it there. Statement lists are left to `each_body`.
    private def slots(e : Expr, & : Expr, Proc(Expr, Nil) -> Nil) : Nil
      places(e).each { |place| yield place[0], place[1] }
      if one = single_slot(e)
        yield one[0], one[1]
        return
      end
      case e
      when Call
        e.recv.try { |recv| yield recv, ->(x : Expr) : Nil { e.recv = x } }
        e.args.each_index { |i| yield e.args[i], ->(x : Expr) : Nil { e.args[i] = x } }
        e.named.each { |arg| yield arg.value, ->(x : Expr) : Nil { arg.value = x } }
      when Index
        yield e.recv, ->(x : Expr) : Nil { e.recv = x }
        e.args.each_index { |i| yield e.args[i], ->(x : Expr) : Nil { e.args[i] = x } }
      when Binary
        yield e.left, ->(x : Expr) : Nil { e.left = x }
        yield e.right, ->(x : Expr) : Nil { e.right = x }
      when Ternary
        yield e.cond, ->(x : Expr) : Nil { e.cond = x }
        yield e.then_, ->(x : Expr) : Nil { e.then_ = x }
        yield e.else_, ->(x : Expr) : Nil { e.else_ = x }
      when RangeLit
        yield e.from, ->(x : Expr) : Nil { e.from = x }
        yield e.to, ->(x : Expr) : Nil { e.to = x }
      when ArrayLit then e.elems.each_index { |i| yield e.elems[i], ->(x : Expr) : Nil { e.elems[i] = x } }
      when HashLit
        e.keys.each_index { |i| yield e.keys[i], ->(x : Expr) : Nil { e.keys[i] = x } }
        e.values.each_index { |i| yield e.values[i], ->(x : Expr) : Nil { e.values[i] = x } }
      when TupleLit then e.items.each_index { |i| yield e.items[i], ->(x : Expr) : Nil { e.items[i] = x } }
      when StrLit
        e.parts.each_index do |i|
          part = e.parts[i]
          yield part, ->(x : Expr) : Nil { e.parts[i] = x } if part.is_a?(Expr)
        end
      end
    end

    # The value slots of what `e`, an assignment, writes: `xs` and `i` in
    # `xs[i]! = v`, and `x` in `x.name = v`.
    private def places(e : Expr) : Array({Expr, Proc(Expr, Nil)})
      found = [] of {Expr, Proc(Expr, Nil)}
      target = e.target if e.is_a?(Assign | OpAssign)
      case target
      when Index
        found << {target.recv, ->(x : Expr) : Nil { target.recv = x }}
        target.args.each_index { |i| found << {target.args[i], ->(x : Expr) : Nil { target.args[i] = x }} }
      when FieldRead then found << {target.recv, ->(x : Expr) : Nil { target.recv = x }}
      end
      found
    end

    # The one value slot of a node that has one, with its setter.
    private def single_slot(e : Expr) : {Expr, Proc(Expr, Nil)}?
      case e
      when Paren               then {e.expr, ->(x : Expr) : Nil { e.expr = x }}
      when FieldRead           then {e.recv, ->(x : Expr) : Nil { e.recv = x }}
      when Assign              then {e.value, ->(x : Expr) : Nil { e.value = x }}
      when OpAssign            then {e.value, ->(x : Expr) : Nil { e.value = x }}
      when Unary               then {e.operand, ->(x : Expr) : Nil { e.operand = x }}
      when If                  then {e.cond, ->(x : Expr) : Nil { e.cond = x }}
      when While               then {e.cond, ->(x : Expr) : Nil { e.cond = x }}
      when Case                then {e.subject, ->(x : Expr) : Nil { e.subject = x }}
      when Consume             then {e.expr, ->(x : Expr) : Nil { e.expr = x }}
      when AsCast              then {e.expr, ->(x : Expr) : Nil { e.expr = x }}
      when Return, Break, Next then e.value.try { |value| {value, ->(x : Expr) : Nil { e.value = x }} }
      end
    end

    private def each_body(e : Expr, & : Array(Expr) -> Nil) : Nil
      case e
      when If                then yield e.then_; e.else_.try { |blk| yield blk }
      when While             then yield e.checks; yield e.body
      when Case              then e.whens.each { |branch| yield branch.body }; e.else_.try { |blk| yield blk }
      when Begin             then yield e.body; e.rescue_body.try { |blk| yield blk }; e.ensure_body.try { |blk| yield blk }
      when Recover           then yield e.body
      when Call              then e.block.try { |blk| yield blk.checks; yield blk.body }
      when Lambda            then yield e.checks; yield e.body
      when Sequence, RunOnce then yield e.body
      when Checkpoint        then yield e.checks
      end
    end

    private def yields?(body : Array(Expr)) : Bool
      body.any? { |e| yields?(e) }
    end

    private def yields?(e : Expr) : Bool
      return true if e.is_a?(Yield)
      found = false
      slots(e) { |child, _| found ||= yields?(child) }
      each_body(e) { |inner| found ||= yields?(inner) }
      found
    end

    # A copy of one yielding method's body for one call.
    private class Copier
      @locals : Set(String)
      @receiver : String
      @loops = 0
      # A local set when the block `break`s or the method `return`s, so the
      # rest of the copy is skipped; nil when neither happens.
      @flag : String? = nil
      # Loose `next`s and `break`s in the block: those outside a loop or
      # block of its own.
      @nexts = [] of Next
      @breaks = [] of Break
      # A local of type `(R | None)` that keeps the value a `break v` or
      # `return v` gives the call, when the call's value is used.
      @out : String? = nil
      @out_type : TypeNode? = nil

      # `types` gives the type each type variable of the method stands for;
      # `owner` is the type that declares the method.
      # How many statements of the copy bind its receiver and arguments.
      @bound = 0

      def initialize(@inliner : Inliner, @site : Site, @method : Method, @file : String, @tag : String, @types : Hash(String, TypeNode) = {} of String => TypeNode, @receiver_type : TypeNode? = nil, @owner : TypeDecl? = nil)
        @receiver = "#{@tag}self"
        @locals = @method.params.map(&.name).to_set
        @tuples = {} of String => TupleType
        @method.body.try { |body| declared(body) }
      end

      # `N`, a constant of the method's type, as `D::N`, so that the copy
      # reads that type's value in any caller.
      private def own_constant(e : TypeRef) : Expr?
        type, owner = e.type, @owner
        return unless owner && type.is_a?(NamedType) && type.args.empty? && type.cap.nil?
        EnumRef.new(*at(e), owner.name, type.name) if owner.constants.any? { |constant| constant.name == type.name }
      end

      # Whether the receiver is a local holding an `iso` or `trn` value, which
      # cannot be held a second time: the copy uses the local itself. A
      # value just made, such as `xs.clone`, is ephemeral (`iso^`) instead.
      private def unique_local? : Bool
        t = @receiver_type
        t.is_a?(NamedType) && {"iso", "trn"}.includes?(t.cap) && t.eph.nil?
      end

      # The type of the local that holds the receiver: none, so that it is
      # inferred, unless the receiver is a unique `iso` or `trn` value, such
      # as `xs.clone`, which the copy holds as `ref` so that it can read it
      # more than once.
      private def held(at : {Int32, Int32}) : TypeNode?
        t = @receiver_type
        return unless t.is_a?(NamedType) && {"iso", "trn"}.includes?(t.cap)
        NamedType.new(*at, t.name, t.args, "ref", nil)
      end

      # The copy, for a call whose value is used: a `Sequence` whose last
      # statement gives the method's value.
      def value : Expr
        call = @site.call
        Sequence.new(call.line, call.col, statements, asks: asks, bound: @bound, reads: reads?)
      end

      # The methods of an array whose answer the prover knows more of than
      # their bodies tell it.
      ASKS = %w[includes? index sort sort_by map select reject]

      # For one of `ASKS`, the call that the copy stands for, on its own
      # locals. One whose block may `break` gives something else.
      private def asks : Call?
        call = @site.call
        return unless ASKS.includes?(call.name) && (call.block.nil? || call.block.try(&.body.none? { |stmt| Walk.find(stmt, &.is_a?(Break)) }))
        at = {call.line, call.col}
        args = @method.params.map { |param| Ident.new(*at, @tag + param.name).as(Expr) }
        Call.new(*at, Ident.new(*at, @receiver), call.name, args, [] of NamedArg, nil, true, call.name_line, call.name_col)
      end

      # The prelude's methods that only read an array of plain values.
      READERS = %w[includes? index sort join sum min? max? first? last? empty?]

      # Whether the copy, past its bound locals, changes nothing that the
      # caller can see.
      private def reads? : Bool
        call = @site.call
        type = @receiver_type
        type = type.right if type.is_a?(ArrowType)
        return false unless call.block.nil? && READERS.includes?(call.name) && type.is_a?(NamedType) && type.name == "Array"
        !Reach.array(type.args[0]?).nil?
      end

      # The receiver and arguments bound to fresh locals, then the copied body.
      def statements : Array(Expr)
        call = @site.call
        block = call.block
        block.try { |blk| loose_jumps(blk.body) }
        body = @method.body || [] of Expr
        returns = method_returns(body)
        at = {call.line, call.col}
        flag = (!@breaks.empty? || !returns.empty?) ? "#{@tag}done" : nil
        @flag = flag
        if @site.value? && (@breaks.any?(&.value) || returns.any?(&.value))
          ret = @method.ret
          if ret.nil? && @site.body.nil?
            raise ParseError.new("`break` or `return` with a value, where the call's value is used, needs `#{call.name}` to declare its return type", call.name_line, call.name_col)
          end
          if ret
            @out = "#{@tag}out"
            @out_type = ty(ret)
          end
        end
        recv = call.recv || SelfRef.new(*at)
        out = [] of Expr
        if recv.is_a?(Ident) && unique_local?
          @receiver = recv.name
        else
          out << Assign.new(*at, Ident.new(*at, @receiver), recv, held(at))
        end
        @method.params.each_with_index do |param, i|
          arg = call.args[i]? || param.default || raise ParseError.new("`#{call.name}` needs an argument for `#{param.name}`", call.name_line, call.name_col)
          out << Assign.new(*at, Ident.new(*at, @tag + param.name), arg, ty(param.type))
        end
        if call.args.size > @method.params.size
          raise ParseError.new("`#{call.name}` takes #{@method.params.size} arguments, not #{call.args.size}", call.name_line, call.name_col)
        end
        @bound = out.size
        out << Assign.new(*at, Ident.new(*at, flag), BoolLit.new(*at, false), nil) if flag
        if (holder = @out) && (type = @out_type)
          held = Copier.nilable?(type) ? type : UnionType.new(*at, [type, NamedType.new(*at, "Nil")] of TypeNode)
          out << Assign.new(*at, Ident.new(*at, holder), NilLit.new(*at), held)
        end
        out.concat(stmts(body, @site.value?))
      end

      # Notes the block's `next`s and `break`s outside a loop or block of
      # their own. `return` in the block needs nothing: the block runs in the
      # caller.
      private def loose_jumps(body : Array(Expr)) : Nil
        body.each do |e|
          case e
          when Next  then @nexts << e
          when Break then @breaks << e
          else            Copier.map_branches(e) { |list| loose_jumps(list); list }
          end
        end
      end

      # Replaces each statement list of `e` that runs in its own flow, the
      # branches of `if`, `case` and `begin` but not loops or blocks, by
      # what the block gives for it.
      protected def self.map_branches(e : Expr, & : Array(Expr) -> Array(Expr)) : Nil
        case e
        when If
          e.then_ = yield e.then_
          e.else_ = e.else_.try { |blk| yield blk }
        when Case
          e.whens.each do |branch|
            branch.body = yield branch.body
          end
          e.else_ = e.else_.try { |blk| yield blk }
        when Begin
          e.body = yield e.body
          e.rescue_body = e.rescue_body.try { |blk| yield blk }
          e.ensure_body = e.ensure_body.try { |blk| yield blk }
        end
      end

      # Whether `type` is written as a union with `Nil`, such as `A?`.
      protected def self.nilable?(type : TypeNode) : Bool
        type.is_a?(UnionType) && type.types.any? { |each| (each.is_a?(NamedType) && each.name == "Nil") || nilable?(each) }
      end

      # The `return`s in `body`, outside a lambda.
      private def method_returns(body : Array(Expr)) : Array(Return)
        body.flat_map do |e|
          case e
          when Return then [e]
          when While  then method_returns(e.body)
          when If     then method_returns(e.then_) + method_returns(e.else_ || [] of Expr)
          when Case   then e.whens.flat_map { |branch| method_returns(branch.body) } + method_returns(e.else_ || [] of Expr)
          when Call   then Rules::LOOP_METHODS.includes?(e.name) ? method_returns(e.block.try(&.body) || [] of Expr) : [] of Return
          else             [] of Return
          end
        end
      end

      private def returns?(body : Array(Expr)) : Bool
        !method_returns(body).empty?
      end

      # Whether `e` can end the copy early: it yields to a block that
      # `break`s, or it is or holds a `return`.
      private def ends_early?(e : Expr) : Bool
        return false unless @flag
        e.is_a?(Return) || returns?([e]) || (!@breaks.empty? && holds_yield?(e))
      end

      private def holds_yield?(e : Expr) : Bool
        return true if e.is_a?(Yield)
        case e
        when While then e.body.any? { |x| holds_yield?(x) }
        when If    then e.then_.any? { |x| holds_yield?(x) } || (e.else_.try { |blk| blk.any? { |x| holds_yield?(x) } } || false)
        when Case  then e.whens.any? { |branch| branch.body.any? { |x| holds_yield?(x) } } || (e.else_.try { |blk| blk.any? { |x| holds_yield?(x) } } || false)
        when Call  then e.block.try { |blk| blk.body.any? { |x| holds_yield?(x) } } || false
        else            false
        end
      end

      private def declared(body : Array(Expr)) : Nil
        body.each do |e|
          case e
          when Assign
            target = e.target
            @locals << target.name if target.is_a?(Ident)
          when OpAssign
            target = e.target
            @locals << target.name if target.is_a?(Ident)
          when Call
            e.block.try { |blk| blk.params.each { |param| @locals << param.name } }
          when Case
            e.whens.each { |branch| branch.patterns.each { |param| @locals << param.name if param.is_a?(TypePattern) } }
          end
          sub = [] of Array(Expr)
          case e
          when If      then sub << e.then_; e.else_.try { |blk| sub << blk }
          when While   then sub << e.body
          when Case    then e.whens.each { |branch| sub << branch.body }; e.else_.try { |blk| sub << blk }
          when Begin   then sub << e.body; e.rescue_body.try { |blk| sub << blk }; e.ensure_body.try { |blk| sub << blk }
          when Recover then sub << e.body
          when Call    then e.block.try { |blk| sub << blk.body }
          when Lambda  then sub << e.body
          end
          sub.each { |blk| declared(blk) }
        end
      end

      private def at(e : Node) : {Int32, Int32}
        @inliner.position(@file, e.line, e.col, @site)
      end

      # Copies a statement list. After a statement that can end the copy
      # early, the rest is skipped once the flag is set: by `break` inside a
      # loop of the copy, or by wrapping the rest in `unless` outside one;
      # when the list gives the call's value (`value`), the rest is instead
      # the `else` of an `if` whose `then` gives the early value.
      private def stmts(body : Array(Expr), value : Bool = false) : Array(Expr)
        out = [] of Expr
        body.each_with_index do |e, i|
          out.concat(e.is_a?(Yield) ? yield_block(e) : (e.is_a?(Return) ? method_return(e) : [copy(e)]))
          flag = @flag
          next unless flag && ends_early?(e)
          at = {@site.call.line, @site.call.col}
          if @loops > 0
            out << If.new(*at, Ident.new(*at, flag), [Break.new(*at)] of Expr, nil)
          else
            rest = stmts(body[(i + 1)..], value)
            if value
              out << If.new(*at, Ident.new(*at, flag), [early_value] of Expr, rest.empty? ? [NilLit.new(*at).as(Expr)] : rest)
            elsif !rest.empty?
              out << If.new(*at, Ident.new(*at, flag), rest, nil, negate: true)
            end
            break
          end
        end
        out
      end

      # The call's value once it ends early: the value kept by `break v` or
      # `return v`, narrowed to the method's return type when no bare
      # `break` or `return` could have ended it instead.
      private def early_value : Expr
        at = {@site.call.line, @site.call.col}
        holder = @out
        type = @out_type
        return NilLit.new(*at) unless holder && type
        bare = @breaks.any?(&.value.nil?) || method_returns(@method.body || [] of Expr).any?(&.value.nil?)
        return Ident.new(*at, holder) if bare || Copier.nilable?(type)
        name = "#{@tag}early"
        Case.new(*at, Ident.new(*at, holder), [When.new(*at, [TypePattern.new(*at, name, type).as(Expr)], [Ident.new(*at, name).as(Expr)])], [Unreachable.new(*at, type).as(Expr)])
      end

      # `return` in the method ends the copy: its value is kept, the flag is
      # set, and `stmts` skips the rest.
      private def method_return(e : Return) : Array(Expr)
        flag = @flag || raise "a returning method has a flag"
        at = {@site.call.line, @site.call.col}
        out = e.value.try { |value| keep(copy(value)) } || [] of Expr
        out << Assign.new(*at, Ident.new(*at, flag), BoolLit.new(*at, true), nil)
      end

      # The statements for the value of a `break v` or `return v`: kept for
      # the call's value when it is used, otherwise evaluated for its effects.
      private def keep(value : Expr, at : {Int32, Int32} = {@site.call.line, @site.call.col}) : Array(Expr)
        if holder = @out
          [Assign.new(*at, Ident.new(*at, holder), value, nil)] of Expr
        else
          effects(value)
        end
      end

      # Notes, at `break v` and at `v`, that `v` must be of the method's
      # return type: the call's type is not widened to hold it.
      private def note_break(e : Break) : Nil
        value = e.value || return
        type = @out_type || return
        note = "`break` gives `#{@site.call.name}` its value, which must be its return type, `#{PonyType.to_sparkle(type)}`, or nothing"
        {e, value}.each { |node| @inliner.notes[{@site.file, node.line, node.col}] = note }
      end

      # `value` as a statement, or nothing when evaluating it has no effect.
      private def effects(value : Expr) : Array(Expr)
        case value
        when IntLit, FloatLit, CharLit, BoolLit, NilLit, Ident, SelfRef then [] of Expr
        else                                                                 [value] of Expr
        end
      end

      # `yield a, b`: the block's parameters bound to `a` and `b`, then a
      # fresh copy of its body. The parameters take names of their own, so
      # that they hide, and never change, the caller's locals of the same name.
      private def yield_block(e : Yield, value : TypeNode? = nil) : Array(Expr)
        block = @site.call.block || raise ParseError.new("`#{@site.call.name}` needs a block", @site.call.name_line, @site.call.name_col)
        params = block.params.map(&.name)
        splat = e.args.size == 1 && block.params.size > 1
        if block.params.size > e.args.size && !splat
          raise ParseError.new("the block takes #{block.params.size} parameters, but `yield` passes #{e.args.size}", block.line, block.col)
        end
        # The binding takes the call's position, which comes before the
        # block's body, however many rounds of inlining it has been through.
        # One value given to several parameters is a tuple, taken apart.
        call = @site.call
        if splat
          tuple = "#{@tag}tuple#{@inliner.next_splat}"
          bind = [Assign.new(call.line, call.col, Ident.new(call.line, call.col, tuple), copy(e.args[0]), nil).as(Expr)]
          block.params.each_with_index do |param, i|
            bind << Assign.new(call.line, call.col, Ident.new(call.line, call.col, block_name(param.name)), FieldRead.new(call.line, call.col, Ident.new(call.line, call.col, tuple), "_#{i + 1}"), param.type)
          end
        else
          bind = block.params.map_with_index do |param, i|
            Assign.new(call.line, call.col, Ident.new(call.line, call.col, block_name(param.name)), copy(e.args[i]), param.type).as(Expr)
          end
        end
        body = block.body.clone
        params.each do |param|
          renamer = Renamer.new(param, block_name(param), until_assigned: false)
          body = body.map { |stmt| renamer.expr(stmt) }
        end
        tuple_params(block.params.map(&.name), splat).each do |name|
          body = body.map { |stmt| Copier.tuple_index(stmt, name) }
        end
        body.each { |stmt| @inliner.chain_calls(stmt, @site.chain) }
        # `next` ends this run of the block and `break` the whole call, so the
        # run is a `RunOnce`, whose `continue` leaves it; when the run gives
        # the block's value, `break v` leaves it with `v`.
        unless @nexts.empty? && @breaks.empty?
          body = [(value ? RunOnce.new(call.line, call.col, run_jumps(body, true), ty(value)) : RunOnce.new(call.line, call.col, run_jumps(body, false))).as(Expr)]
        end
        return bind + body if block.maintains.empty?
        # A run of a block with `maintains`, marked for `sparkle prove` with
        # the clauses where they were written.
        [Sequence.new(call.line, call.col, bind + body, block.maintains, yield_label(e)).as(Expr)]
      end

      # Which of the method's `yield`s `e` is, as `, yield 2 of 2 in twice`,
      # when it has more than one.
      private def yield_label(e : Yield) : String
        yields = [] of Expr
        (@method.body || [] of Expr).each do |stmt|
          Walk.find(stmt) do |found|
            yields << found if found.is_a?(Yield)
            false
          end
        end
        index = yields.index(&.same?(e))
        yields.size > 1 && index ? ", yield #{index + 1} of #{yields.size} in #{@method.name}" : ""
      end

      # The copied names of the block's parameters that hold tuples, by the
      # types the method's block signature gives them.
      private def tuple_params(names : Array(String), splat : Bool) : Array(String)
        return [] of String if splat
        inputs = @method.block.try(&.inputs) || return [] of String
        names.each_with_index.compact_map do |name, i|
          input = inputs[i]?
          input && ty(input).is_a?(TupleType) ? block_name(name) : nil
        end.to_a
      end

      # `e` with `t[i]`, for the local `t` and an integer literal `i`, read
      # as Pony's `t._1`, as Crystal indexes a tuple.
      def self.tuple_index(e : Expr, name : String) : Expr
        if e.is_a?(Index) && (recv = e.recv).is_a?(Ident) && recv.name == name && e.args.size == 1 && !e.bang && !e.nilable
          arg = e.args[0]
          return FieldRead.new(e.line, e.col, recv, "_#{arg.text.to_i + 1}") if arg.is_a?(IntLit)
        end
        Walk.map_children(e) { |child| tuple_index(child, name) }
        e
      end

      # The block's loose jumps, for one run: `break` keeps its value, sets
      # the flag and ends the run; `next v` ends the run with `v` when the
      # run gives the block's value (`valued`), and otherwise evaluates `v`
      # and ends it.
      private def run_jumps(body : Array(Expr), valued : Bool) : Array(Expr)
        body.flat_map do |e|
          case e
          when Break
            flag = @flag || raise "a breaking block has a flag"
            out = e.value.try { |value| keep(value, {e.line, e.col}) } || [] of Expr
            note_break(e)
            out << Assign.new(e.line, e.col, Ident.new(e.line, e.col, flag), BoolLit.new(e.line, e.col, true), nil)
            out << Next.new(e.line, e.col, nil, true)
          when Next
            value = e.value
            next [Break.new(e.line, e.col, value).as(Expr)] if valued && value
            (value ? effects(value) : [] of Expr) + [Next.new(e.line, e.col).as(Expr)]
          else
            Copier.map_branches(e) { |list| run_jumps(list, valued) }
            [e.as(Expr)]
          end
        end
      end

      # `yield a` used as a value: the block's last statement gives it, or a
      # `next v`, which needs the block's type from the method's signature.
      private def yield_value(e : Yield) : Expr
        call = @site.call
        @breaks.first?.try { |jump| raise ParseError.new("`break` in a block whose `yield` value is used is not supported yet", jump.line, jump.col) }
        output = nil
        unless @nexts.empty?
          @nexts.find(&.value.nil?).try { |jump| raise ParseError.new("`next` needs a value here: `#{call.name}` uses the block's value", jump.line, jump.col) }
          output = @method.block.try(&.output) || raise ParseError.new("`next` with a value needs `#{call.name}` to declare its block's type, as `&block : A -> T`", @nexts[0].line, @nexts[0].col)
        end
        Sequence.new(call.line, call.col, yield_block(e, output))
      end

      @block_tag : String? = nil

      private def block_name(name : String) : String
        tag = @block_tag ||= @inliner.next_tag
        "#{tag}#{name}"
      end

      private def copy_all(es : Array(Expr)) : Array(Expr)
        es.map { |x| copy(x) }
      end

      private def copy_lambda(b : Lambda) : Lambda
        pos = at(b)
        params = b.params.map { |param| Param.new(*at(param), @tag + param.name, ty(param.type), param.default.try { |value| copy(value) }) }
        Lambda.new(*pos, params, stmts(b.body), b.brace, clauses(b.maintains), stmts(b.checks))
      end

      private def clauses(list : Array(Clause)) : Array(Clause)
        list.map { |clause| Clause.new(*at(clause), clause.kind, copy(clause.cond), clause.text) }
      end

      private def self_call(e : Node, name : String, args : Array(Expr), named : Array(NamedArg), block : Lambda?) : Call
        pos = at(e)
        Call.new(*pos, Ident.new(*pos, @receiver), name, args, named, block, true, *pos)
      end

      # `a < b` for two locals declared with a type that is a tuple in this
      # copy, `later : B`: Pony's tuples have no `<`, so item by item.
      private def tuples_less(e : Binary) : Expr?
        left, right = e.left, e.right
        return unless e.op == "<" && left.is_a?(Ident) && right.is_a?(Ident)
        type = @tuples[left.name]?
        less(e, type, copy(left), copy(right)) if type && @tuples.has_key?(right.name)
      end

      # `a < b` by the first item in which they differ. Only `<` is asked of
      # an item, so an earlier one is equal when neither is less.
      private def less(e : Expr, type : TypeNode, a : Expr, b : Expr) : Expr
        pos = at(e)
        return Paren.new(*pos, Binary.new(*pos, "<", a, b)) unless type.is_a?(TupleType)
        pairs = type.types.map_with_index { |item, i| {item, FieldRead.new(*pos, a, "_#{i + 1}"), FieldRead.new(*pos, b, "_#{i + 1}")} }
        last = pairs.pop
        pairs.reverse.reduce(less(e, *last)) do |rest, (item, x, y)|
          same = Unary.new(*pos, "!", less(e, item, y.clone, x.clone))
          later = Paren.new(*pos, Binary.new(*pos, "&&", same, rest))
          Paren.new(*pos, Binary.new(*pos, "||", less(e, item, x, y), later)).as(Expr)
        end
      end

      private def copy(e : Expr) : Expr
        case e
        in IntLit    then IntLit.new(*at(e), e.text, e.suffix)
        in FloatLit  then FloatLit.new(*at(e), e.text, e.suffix)
        in StrLit    then StrLit.new(*at(e), e.parts.map { |part| part.is_a?(Expr) ? copy(part).as(String | Expr) : part.as(String | Expr) })
        in CharLit   then CharLit.new(*at(e), e.text)
        in BoolLit   then BoolLit.new(*at(e), e.value)
        in NilLit    then NilLit.new(*at(e))
        in SelfRef   then Ident.new(*at(e), @receiver)
        in Ident     then @locals.includes?(e.name) ? Ident.new(*at(e), @tag + e.name) : self_call(e, e.name, [] of Expr, [] of NamedArg, nil)
        in IVarRef   then self_call(e, @inliner.accessor(site_owner, e.name, @method, e), [] of Expr, [] of NamedArg, nil)
        in TypeRef   then own_constant(e) || TypeRef.new(*at(e), ty(e.type))
        in Paren     then Paren.new(*at(e), copy(e.expr))
        in Lambda    then copy_lambda(e)
        in AmpMethod then AmpMethod.new(*at(e), e.name)
        in Call      then copy_call(e)
        in FieldRead then FieldRead.new(*at(e), copy(e.recv), e.name)
        in Index     then Index.new(*at(e), copy(e.recv), copy_all(e.args), e.bang, e.nilable)
        in Assign
          raise ParseError.new("writing a field in a yielding method is not supported yet", e.line, e.col) if e.target.is_a?(IVarRef)
          type = ty(e.type)
          e.target.as?(Ident).try { |name| @tuples[name.name] = type if type.is_a?(TupleType) }
          Assign.new(*at(e), copy(e.target), copy(e.value), type)
        in OpAssign
          raise ParseError.new("writing a field in a yielding method is not supported yet", e.line, e.col) if e.target.is_a?(IVarRef)
          OpAssign.new(*at(e), copy(e.target), e.op, copy(e.value))
        in Binary           then tuples_less(e) || Binary.new(*at(e), e.op, copy(e.left), copy(e.right))
        in Unary            then Unary.new(*at(e), e.op, copy(e.operand))
        in Ternary          then Ternary.new(*at(e), copy(e.cond), copy(e.then_), copy(e.else_))
        in If               then If.new(*at(e), copy(e.cond), stmts(e.then_), e.else_.try { |blk| stmts(blk) }, e.negate, e.is_elsif, e.modifier)
        in While            then loop_body { While.new(*at(e), copy(e.cond), stmts(e.body), e.inverted, clauses(e.maintains), stmts(e.checks)) }
        in TypePattern      then TypePattern.new(*at(e), @tag + e.name, ty(e.type))
        in PredicatePattern then PredicatePattern.new(*at(e), e.name)
        in TuplePattern     then TuplePattern.new(*at(e), copy_all(e.items))
        in Case             then Case.new(*at(e), copy(e.subject), e.whens.map { |branch| When.new(*at(branch), copy_all(branch.patterns), stmts(branch.body), branch.guard.try { |guard| copy(guard) }) }, e.else_.try { |blk| stmts(blk) }, e.exhaustive, e.chained)
        in Begin            then Begin.new(*at(e), stmts(e.body), e.rescue_body.try { |blk| stmts(blk) }, e.ensure_body.try { |blk| stmts(blk) })
        in Raise            then Raise.new(*at(e))
        in Unreachable      then Unreachable.new(*at(e), ty(e.type))
        in Yield            then yield_value(e)
        in Return           then raise ParseError.new("`return` inside an expression in a yielding method is not supported yet", e.line, e.col)
        in Sequence         then Sequence.new(*at(e), stmts(e.body), e.maintains, e.label, e.asks.try { |call| copy(call).as(Call) }, e.bound, e.reads)
        in Checkpoint       then Checkpoint.new(*at(e), clauses(e.clauses), stmts(e.checks))
        in RunOnce          then RunOnce.new(*at(e), stmts(e.body))
        in Break, Next
          raise ParseError.new("`#{e.class.name.split("::").last.downcase}` outside a loop in a yielding method is not supported yet", e.line, e.col) if @loops == 0
          e.is_a?(Break) ? Break.new(*at(e)) : Next.new(*at(e), nil, e.leaves)
        in Consume  then Consume.new(*at(e), copy(e.expr))
        in Recover  then Recover.new(*at(e), e.cap, stmts(e.body))
        in ArrayLit then ArrayLit.new(*at(e), copy_all(e.elems), ty(e.of_type))
        in TupleLit then TupleLit.new(*at(e), copy_all(e.items))
        in HashLit  then HashLit.new(*at(e), copy_all(e.keys), copy_all(e.values), ty(e.key_type), ty(e.value_type))
        in RangeLit then RangeLit.new(*at(e), copy(e.from), copy(e.to), e.exclusive)
        in AsCast   then AsCast.new(*at(e), copy(e.expr), ty(e.type))
        in EnumRef  then EnumRef.new(*at(e), e.enum_name, e.member)
        in Inspect  then Inspect.new(*at(e), copy(e.expr))
        in Expr     then raise "the inliner does not copy #{e.class}"
        end
      end

      private def copy_call(e : Call) : Expr
        pos = at(e)
        name_pos = at(Ident.new(e.name_line, e.name_col, e.name))
        recv = e.recv.try { |value| copy(value) } || Ident.new(*pos, @receiver)
        named = e.named.map { |arg| NamedArg.new(*at(arg), arg.name, copy(arg.value)) }
        block = e.block.try do |blk|
          Rules::LOOP_METHODS.includes?(e.name) ? loop_body { copy_lambda(blk) } : copy_lambda(blk)
        end
        copied = Call.new(*pos, recv, e.name, copy_all(e.args), named, block, e.parens || e.recv.nil?, *name_pos, e.post)
        @inliner.chain(copied, @site.chain + [@method])
        copied
      end

      private def ty(t : TypeNode) : TypeNode
        @types.empty? ? t : Types.substitute(t, @types)
      end

      private def ty(t : Nil) : Nil
        nil
      end

      private def loop_body(&)
        @loops += 1
        begin
          yield
        ensure
          @loops -= 1
        end
      end

      private def site_owner : String
        call = @site.call
        @inliner.owner_of(@method) || raise ParseError.new("no type for `#{call.name}`", call.name_line, call.name_col)
      end
    end

    protected def owner_of(m : Method) : String?
      @yielders.each { |key, value| return key[0] if value.method.same?(m) }
      nil
    end

    # Records that calls in `stmt` came from a block run by `chain`.
    protected def chain_calls(stmt : Expr, chain : Array(Method)) : Nil
      if stmt.is_a?(Call)
        @chains[stmt] = chain
        stmt.block.try { |blk| blk.body.each { |inner| chain_calls(inner, chain) } }
      end
      each_body(stmt) { |inner| inner.each { |x| chain_calls(x, chain) } }
    end
  end

  # Type nodes with type variables replaced.
  module Types
    # `t` with each `NamedType` named in `map`, and with no arguments of its
    # own, replaced by its value; a capability written on the variable is
    # kept when the value has none.
    def self.substitute(t : TypeNode, map : Hash(String, TypeNode)) : TypeNode
      case t
      when NamedType
        if t.args.empty? && (value = map[t.name]?)
          return value unless value.is_a?(NamedType) && t.cap && value.cap.nil?
          return NamedType.new(value.line, value.col, value.name, value.args, t.cap, t.eph)
        end
        NamedType.new(t.line, t.col, t.name, t.args.map { |arg| substitute(arg, map) }, t.cap, t.eph)
      when UnionType then UnionType.new(t.line, t.col, t.types.map { |each| substitute(each, map) })
      when IsectType then IsectType.new(t.line, t.col, t.types.map { |each| substitute(each, map) })
      when TupleType then TupleType.new(t.line, t.col, t.types.map { |each| substitute(each, map) })
      when ArrowType then ArrowType.new(t.line, t.col, substitute(t.left, map), substitute(t.right, map))
      when ProcType  then ProcType.new(t.line, t.col, t.params.map { |each| substitute(each, map) }, t.ret.try { |ret| substitute(ret, map) }, t.cap, t.eph, t.partial)
      else                t
      end
    end
  end
end
