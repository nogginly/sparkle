require "./prover"

module Sparkle
  # An actor that a method makes, for as long as only that method has it.
  # Its first message finds it as its constructor left it. A constructor
  # runs after its caller goes on, so what it checks is known only there.
  class Prover
    # How an actor was made: its constructor, nil for one that it does not
    # declare, the parameters, and what the walk knew.
    private record Newborn, decl : TypeDecl, method : Method?, scope : Hash(String, Term), vars : Hash(String, Term)

    @newborns = {} of String => Newborn

    # `made`, the value of a call of the constructor `m`, as an actor that
    # is followed until its first message; `made` itself for any other type,
    # and for an actor that something else may reach first.
    private def newborn(made : Term, decl : TypeDecl, m : Method?, scope : Hash(String, Term)) : Term
      return made if decl.kind != "actor" || declarations(decl).size > 1 || Rules.inline_only?(decl)
      return made unless m.nil? || private_until_met?(decl, m)
      vars = @vars.dup
      id = new_object(decl)
      @newborns[id] = Newborn.new(decl, m, scope, vars)
      made.copy_with(object: id, present: "true")
    end

    # Whether the constructor `m` neither gives its actor to anyone nor
    # sends it a message, itself or through the methods it calls.
    private def private_until_met?(decl : TypeDecl, m : Method, seen : Set(UInt64) = Set(UInt64).new) : Bool
      return true unless seen.add?(m.object_id)
      called = Set(UInt64).new
      (m.body || return false).none? do |stmt|
        Walk.find(stmt) do |e|
          case e
          when Lambda  then true
          when SelfRef then !called.includes?(e.object_id)
          when Ident   then calls_out?(decl, e.name, seen)
          when Call
            recv = e.recv
            next false unless recv.nil? || recv.is_a?(SelfRef)
            called << recv.object_id if recv
            e.post || calls_out?(decl, e.name, seen)
          else false
          end
        end
      end
    end

    private def calls_out?(decl : TypeDecl, name : String, seen : Set(UInt64)) : Bool
      decl.methods.any? { |method| method.name == name && !method.self_recv && !private_until_met?(decl, method, seen) }
    end

    # The first message to the actor `id`: what it expects must hold of the
    # state its constructor leaves. The actor is followed no further.
    private def met(e : Call, target : {TypeDecl, Method, Bool}, id : String, scope : Hash(String, Term)) : Nil
      decl, m, _ = target
      born = @newborns[id]
      unless e.post && m.expects.any? { |clause| reads_state?(clause, m) }
        expects(e, decl, m, false, scope)
        return lose(id)
      end
      before = known
      left = constructed(born)
      go_back(before)
      before = known
      if left
        @facts.concat(left.facts)
        @assumed.concat(left.assumed)
        @vars = left.shared.merge(@vars)
      end
      expects(e, decl, m, false, left ? shared_vars(@vars).merge(scope).merge(left.fields) : scope)
      go_back(before)
      lose(id)
    end

    # What a constructor leaves: its actor's fields, the arrays, the facts
    # that hold once it has run, and the promises they rest on.
    private record Constructed, fields : Hash(String, Term), shared : Hash(String, Term), facts : Array(String), assumed : Set(String)

    # What `born`'s constructor leaves; nil when the walk cannot follow it,
    # or it never ends.
    private def constructed(born : Newborn) : Constructed?
      base, assumed = @facts.size, @assumed.dup
      @vars = born.vars.dup
      id = new_object(born.decl)
      in_place_of(born.decl, born.method, id, false, born.scope, true) || return
      Constructed.new(state(id), shared_vars(@vars), @facts[base..], @assumed - assumed)
    rescue PathEnd
    end
  end
end
