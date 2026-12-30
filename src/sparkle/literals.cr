require "./narrowing"

module Sparkle
  # The types of collections written out of literals only, which ponyc cannot
  # infer when one holds another (spec, *Literal defaults*).
  class Narrowing
    # The type of an array, a tuple or a hash of literals, `Array(Array(Int32))`
    # for `[[1], [2]]`; nil when a part is no literal or the parts differ.
    private def nested_literal(e : Expr) : TypeNode?
      at = {e.line, e.col}
      case e
      when ArrayLit
        element = e.of_type || joined(e.elems) || return
        NamedType.new(*at, "Array", [element] of TypeNode)
      when TupleLit
        literal_types(e.items).try { |items| TupleType.new(*at, items) }
      when HashLit
        key = e.key_type || joined(e.keys) || return
        value = e.value_type || joined(e.values) || return
        NamedType.new(*at, "Hash", [key, value] of TypeNode)
      when IntLit, FloatLit, StrLit, BoolLit then entry_type(e)
      when Unary                             then e.op == "-" ? nested_literal(e.operand) : nil
      end
    end

    private def joined(parts : Array(Expr)) : TypeNode?
      types = literal_types(parts)
      return if types.nil? || types.empty?
      all = types[0]
      types.each { |type| all = join(all, type) || return }
      all
    end

    private def literal_types(parts : Array(Expr)) : Array(TypeNode)?
      types = [] of TypeNode
      parts.each { |part| types << (nested_literal(part) || return) }
      types
    end

    # The type both literals take: `Float64` for an integer and a float.
    private def join(a : TypeNode, b : TypeNode) : TypeNode?
      if a.is_a?(TupleType) && b.is_a?(TupleType)
        join_all(a.types, b.types).try { |types| TupleType.new(a.line, a.col, types) }
      elsif a.is_a?(NamedType) && b.is_a?(NamedType)
        if a.name == b.name
          join_all(a.args, b.args).try { |args| NamedType.new(a.line, a.col, a.name, args, cap: a.cap) }
        elsif a.name.in?("I32", "F64") && b.name.in?("I32", "F64")
          a.name == "F64" ? a : b
        end
      end
    end

    private def join_all(a : Array(TypeNode), b : Array(TypeNode)) : Array(TypeNode)?
      return unless a.size == b.size
      types = [] of TypeNode
      a.zip(b) { |left, right| types << (join(left, right) || return) }
      types
    end

    # Types the literals of an assignment: those in one with a type take it,
    # and a first assignment of a literal that holds another gets one.
    private def type_literals(e : Assign) : Nil
      target = e.target
      if !e.type && !e.multiple && target.is_a?(Ident) && !@declared.includes?(target.name)
        if nests?(e.value)
          e.type = nested_literal(e.value)
          @decided = true if e.type
        else
          type_recovered(e.value)
        end
      end
      e.type.try { |type| fill(e.value, type) }
    end

    # Types the local that `e` declares as `String`, or its array of them,
    # when the value is text made when it runs: `iso` to ponyc, and not a
    # value that can be read in place. Whether it is one.
    private def made_text(e : Assign) : Bool
      value = e.value
      string = NamedType.new(e.line, e.col, "String")
      if made_text?(value)
        e.type = string
      elsif value.is_a?(ArrayLit) && value.of_type.nil? && value.elems.all? { |each| text?(each) } && value.elems.any? { |each| made_text?(each) }
        value.of_type = string
      else
        return false
      end
      true
    end

    # Whether `e` is text made when it runs, `"n = #{n}"`, on every path.
    private def made_text?(e : Expr) : Bool
      case e
      when StrLit  then !e.parts.all?(String)
      when Paren   then made_text?(e.expr)
      when Ternary then text?(e.then_) && text?(e.else_) && (made_text?(e.then_) || made_text?(e.else_))
      when If
        ends = [e.then_, e.else_].map { |list| list.try(&.last?) }
        ends.all? { |last| last && text?(last) } && ends.any? { |last| last && made_text?(last) }
      else false
      end
    end

    private def text?(e : Expr) : Bool
      e.is_a?(StrLit) || made_text?(e)
    end

    # Types the array of literals that `e`, a `recover` block, ends in.
    private def type_recovered(e : Expr) : Nil
      last = e.body.last? if e.is_a?(Recover)
      return unless last.is_a?(ArrayLit) && last.of_type.nil?
      type = nested_literal(last).as?(NamedType) || return
      last.of_type = type.args[0]
      fill(last, type)
      @decided = true
    end

    # Whether `e` is a collection literal that holds another.
    private def nests?(e : Expr) : Bool
      case e
      when ArrayLit then e.elems.any? { |each| collection?(each) }
      when TupleLit then e.items.any? { |each| collection?(each) }
      when HashLit  then e.values.any? { |each| collection?(each) }
      else               false
      end
    end
  end
end
