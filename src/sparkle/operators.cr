require "./prover"

module Sparkle
  # What an operator or an index changes when it runs a method of the
  # program's, as `list << x`, `a == b` and `grid[i]` do on an object.
  class Prover
    # The capabilities through which nothing can be changed.
    READ_CAPS = %w[box val tag]

    @operators = {} of String => {Bool, Set(String)?}

    # Forgets what running the operator `e` may change, once its operands
    # are evaluated: `terms` are theirs, and `recv` the one it is called on.
    private def operated(e : Expr, recv : Expr, terms : Array(Term) = [] of Term) : Nil
      return if @clause || !operates?(e, recv)
      @stirred = true
      terms.each { |term| passed(term, e) }
      havoc if operator_changes?(e, recv)
    end

    # What the operator `e` in a loop's body may change: arrays, and,
    # returned, whether this object.
    private def operator_in_loop(e : Binary | Unary | Index) : Bool
      recv = case e
             in Binary then e.left
             in Unary  then e.operand
             in Index  then e.recv
             end
      return false unless operates?(e, recv)
      forget_operand(e)
      operator_changes?(e, recv)
    end

    private def forget_operand(e : Binary | Unary | Index) : Nil
      given = case e
              in Binary then [e.right]
              in Index  then e.args
              in Unary  then [] of Expr
              end
      given.each { |arg| array_value(arg).try { |arr| passed(arr) } }
    end

    # Whether the operator `e` may run a method that changes something.
    private def operates?(e : Expr, recv : Expr) : Bool
      return false if recv.is_a?(IntLit | FloatLit | StrLit | ArrayLit) || !array_value(recv).nil? || plain?(recv)
      operator(e)[0]
    end

    # Whether running the operator `e` may change a field of this object;
    # forgets the arrays that it may change.
    private def operator_changes?(e : Expr, recv : Expr) : Bool
      recv.is_a?(SelfRef) || changed_through?(operator(e)[1])
    end

    # Whether a method of the program's that the operator `e` may run can
    # change something, and the types those methods reach, nil for any.
    private def operator(e : Expr) : {Bool, Set(String)?}
      name = operator_name(e) || return {false, nil}
      @operators[name] ||= begin
        reached = Set(String).new.as(Set(String)?)
        changing = false
        @named.each_value do |decl|
          decl.methods.each do |method|
            next unless method.name.rchop('!').rchop('?') == name && changing?(method)
            changing = true
            found = @reach.types(decl, method, mutates?(method))
            reached = found && reached ? reached | found : nil
          end
        end
        {changing, reached}
      end
    end

    # The name of the method that `e` runs, as its `def` has it.
    private def operator_name(e : Expr) : String?
      case e
      when Index  then "[]"
      when Unary  then e.op
      when Binary then e.op == "!=" ? "==" : e.op
      end
    end

    # Whether `m` can change its object, or one that it is given.
    private def changing?(m : Method) : Bool
      mutates?(m) || m.params.any? do |param|
        type = param.type
        !(type.is_a?(NamedType) && type.cap.in?(READ_CAPS)) && !@reach.harmless?(type)
      end
    end
  end
end
