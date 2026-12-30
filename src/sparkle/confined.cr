require "./prover"

module Sparkle
  # Methods whose changes to arrays all go through their object's own array
  # fields and their own array parameters, which `modifies` speaks of. A call
  # of one leaves every other array of the caller's as it was.
  class Prover
    # Calls that change nothing, on whatever they are made, unless the
    # program has a method of that name which changes its object.
    HARMLESS = (READS + Rules::CONVERSIONS.keys + PONY_CONVERSIONS.flat_map { |name| [name, "#{name}!"] } + Rules::LOOP_METHODS.to_a + %w[addc clone divc join mulc split string subc]).to_set

    # Whether `m`, called on a `decl`, changes no array but through a field
    # or a parameter. `seen` holds the methods being asked about, which may
    # call each other.
    private def direct?(decl : TypeDecl, m : Method, seen : Set(UInt64) = Set(UInt64).new) : Bool
      known = @direct[m.object_id]?
      return known unless known.nil?
      return true unless seen.add?(m.object_id)
      return false if @dispatch.overridden?(decl, m.name)
      body = m.body || return false
      reach = Direct.new(decl, m, body, seen)
      found = body.none? { |stmt| Walk.find(stmt) { |e| strays?(e, reach) } }
      @direct[m.object_id] = found if seen.first == m.object_id
      found
    end

    # The method that is asked about, and the ones on the way to it.
    private record Direct, decl : TypeDecl, method : Method, body : Array(Expr), seen : Set(UInt64)

    # Whether evaluating `e` itself may change an array that is none of the
    # method's own.
    private def strays?(e : Expr, on : Direct) : Bool
      case e
      when Call             then !stays?(e, on)
      when Assign, OpAssign then !assigns?(e.target, e.value, on)
      when Binary           then e.op == "<<" && !holds?(e.left, on)
      when Ident            then on.decl.methods.any? { |method| method.name == e.name && method.params.empty? && !method.self_recv && !direct?(on.decl, method, on.seen) }
      when Yield, AmpMethod then true
      else                       false
      end
    end

    private def assigns?(target : Expr, value : Expr, on : Direct) : Bool
      case target
      when Ident   then true
      when Index   then holds?(target.recv, on) || keyed?(target.recv, on)
      when IVarRef then !array?(field_of(on, target.name)) || source?(value, on)
      when TupleLit
        target.items.all? { |item| item.is_a?(Ident) || (item.is_a?(IVarRef) && !array?(field_of(on, item.name))) }
      else false
      end
    end

    private def stays?(e : Call, on : Direct) : Bool
      return true if e.post
      recv = e.recv
      if recv.nil? || recv.is_a?(SelfRef)
        m = on.decl.methods.find { |method| method.name == e.name && !method.self_recv } || return false
        given = m.params.map_with_index { |param, i| {param, e.named.find { |arg| arg.name == param.name }.try(&.value) || e.args[i]?} }
        return given.all? { |param, arg| !lends?(param.type) || (arg && source?(arg, on)) } && direct?(on.decl, m, on.seen)
      end
      return true if recv.is_a?(TypeRef) && Prover.new_array?(e)
      return true if holds?(recv, on) || (e.block.nil? && keyed?(recv, on))
      HARMLESS.includes?(e.name) && @named.each_value.none?(&.methods.any? { |method| method.name == e.name && mutates?(method) })
    end

    # Whether an argument for a parameter of the type `type` hands over
    # something that can be changed.
    private def lends?(type : TypeNode?) : Bool
      Reach.array(type).nil?
    end

    # Whether `e` is a field, parameter or local that holds an array of
    # plain values, one of the method's own or a new one.
    private def holds?(e : Expr, on : Direct) : Bool
      return false unless e.is_a?(IVarRef) || e.is_a?(Ident)
      type = e.is_a?(IVarRef) ? field_of(on, e.name) : on.method.params.find { |param| param.name == e.name }.try(&.type)
      return local?(e.name, on) if type.nil? && e.is_a?(Ident)
      type.is_a?(NamedType) && array?(type) && !Reach.array(type.args[0]?).nil?
    end

    # Whether each value given to the local `name` is an array of the
    # method's own, or a new one.
    private def local?(name : String, on : Direct) : Bool
      given = 0
      other = on.body.any? do |stmt|
        Walk.find(stmt) do |e|
          next false unless e.is_a?(Assign)
          target = e.target
          next target.items.any? { |item| item.is_a?(Ident) && item.name == name } if target.is_a?(TupleLit)
          next false unless target.is_a?(Ident) && target.name == name
          given += 1
          !source?(e.value, on, name)
        end
      end
      given > 0 && !other
    end

    # Whether `e` gives an array of the method's own, or a new one; `but`
    # is a local that does not count.
    private def source?(e : Expr, on : Direct, but : String? = nil) : Bool
      case e
      when Paren    then source?(e.expr, on, but)
      when ArrayLit then plain_items?(e)
      when Call     then (Prover.new_array?(e) && plain_array?(e)) || (e.name == "clone" && e.args.empty?)
      when IVarRef  then holds?(e, on)
      when Ident    then on.method.params.any? { |param| param.name == e.name } && holds?(e, on)
      else               false
      end
    end

    private def plain_items?(e : ArrayLit) : Bool
      of_type = e.of_type
      of_type ? !Reach.array(of_type).nil? : e.elems.all? { |item| item.is_a?(StrLit) || item.is_a?(IntLit) || item.is_a?(BoolLit) }
    end

    private def plain_array?(e : Call) : Bool
      type = e.recv.as(TypeRef).type.as(NamedType)
      !Reach.array(type.args[0]?).nil?
    end

    # Whether `e` is a field that holds a `Hash` or `Set` with plain keys:
    # what it stores is kept as it is.
    private def keyed?(e : Expr, on : Direct) : Bool
      type = e.is_a?(IVarRef) ? field_of(on, e.name) : nil
      type.is_a?(NamedType) && Reach::COLLECTIONS.includes?(type.name) && !Reach.array(type.args[0]?).nil?
    end

    private def field_of(on : Direct, name : String) : TypeNode?
      declarations(on.decl).flat_map(&.fields).find { |field| field.name == name }.try(&.type)
    end
  end
end
