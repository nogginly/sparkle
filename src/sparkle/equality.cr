require "./narrowing"

module Sparkle
  # `==` and `!=`, which Pony has as a method of some types only: on
  # optionals, and by value on an `Array`, a `Hash` and a tuple (spec, *Nil*).
  class Narrowing
    # `x == nil` is `x is None`. With an optional on either side the
    # comparison becomes a `match` that compares the value, and two
    # collections are compared element by element. A literal on the left is
    # turned around, so that it takes the other side's type.
    private def equality(e : Binary) : Expr
      if e.left.is_a?(NilLit) || e.right.is_a?(NilLit)
        e.left = expr(e.left)
        e.right = expr(e.right)
        return Binary.new(e.line, e.col, e.op == "==" ? "is" : "isnt", e.left, e.right)
      end
      constant = ->(side : Expr) { literal?(side) || collection?(side) }
      e = Binary.new(e.line, e.col, e.op, e.right, e.left) if constant.call(e.left) && !constant.call(e.right)
      compared(e, type_of(e.left))
    end

    # The comparison `e`, whose left side has the type `left`, nil while it is
    # unknown.
    private def compared(e : Binary, left : String?) : Expr
      written = value?(e.right)
      right = written ? nil : type_of(e.right)
      written ||= @untyped.includes?(e.right.object_id) || @abandoned.includes?(e.right.object_id)
      value = left && without_nil(left, e.left)
      other = right && without_nil(right, e.right)
      type = left && PonyType.parse(left).try { |parsed| unseen(parsed) }
      right_type = right && PonyType.parse(right).try { |parsed| unseen(parsed) }
      e.left = expr(e.left)
      if collection?(e.right)
        return e unless type
        fill(e.right, type, arrays: true)
      end
      e.right = expr(e.right)
      if value
        written || right ? optional_equality(e, value, !other.nil?) : e
      elsif left && other
        flipped_equality(e, other)
      elsif type
        by_value(e, type, right_type) || negated(e, type)
      else
        e
      end
    end

    # `x != y` as `!(x == y)`, when `x`'s class defines only `==`.
    private def negated(e : Binary, type : TypeNode) : Expr
      return e unless e.op == "!=" && type.is_a?(NamedType) && equality_only.includes?(type.name)
      @decided = true
      Unary.new(e.line, e.col, "!", Paren.new(e.line, e.col, Binary.new(e.line, e.col, "==", e.left, e.right)))
    end

    # The program's types that define `==` and not `!=`.
    private def equality_only : Set(String)
      @equality_only ||= @programs.flat_map(&.items.select(TypeDecl)).select do |decl|
        names = decl.methods.map(&.name)
        names.includes?("==") && !names.includes?("!=")
      end.map(&.name).to_set
    end

    @equality_only : Set(String)?

    # `x == y` with `x` an optional of `type`: `y` compared with the value;
    # when `x` is nil, whether `y` is too, if it is `optional`.
    private def optional_equality(e : Binary, type : TypeNode, optional : Bool) : Expr
      @decided = true
      at = {e.line, e.col}
      name = fresh("value")
      never = BoolLit.new(*at, e.op == "!=")
      return present(e, e.left, name, type, e.right, never) unless optional || calls?(e.right)
      seq = [] of Expr
      left = bound(seq, e.left, at)
      right = bound(seq, e.right, at)
      absent = !optional ? never : Binary.new(*at, e.op == "==" ? "is" : "isnt", Ident.new(*at, right), NilLit.new(*at))
      seq << present(e, Ident.new(*at, left), name, type, Ident.new(*at, right), absent)
      seq.size == 1 ? seq[0] : Sequence.new(*at, seq)
    end

    # Whether `e` may have an effect, which happens whatever `x` is.
    private def calls?(e : Expr) : Bool
      !Walk.find(e) { |x| x.is_a?(Call) || x.is_a?(FieldRead) || x.is_a?(Assign) || x.is_a?(OpAssign) }.nil?
    end

    # `x == y` with only `y` an optional, of `type`.
    private def flipped_equality(e : Binary, type : TypeNode) : Expr
      @decided = true
      at = {e.line, e.col}
      seq = [] of Expr
      left = bound(seq, e.left, at)
      seq << present(e, e.right, fresh("value"), type, Ident.new(*at, left), BoolLit.new(*at, e.op == "!="))
      seq.size == 1 ? seq[0] : Sequence.new(*at, seq)
    end

    # `subject`'s value, as `name`, compared with `against`; `absent` for nil.
    private def present(e : Binary, subject : Expr, name : String, type : TypeNode, against : Expr, absent : Expr) : Expr
      at = {e.line, e.col}
      pattern = TypePattern.new(*at, name, type, narrows: true)
      compared = Binary.new(*at, e.op, Ident.new(*at, name), against)
      Case.new(*at, subject, [When.new(*at, [pattern.as(Expr)], [compared.as(Expr)])], [absent] of Expr)
    end

    # The local that holds `e`: its own name, or a new one set in `seq`,
    # declared `at` the comparison, before its uses as ponyc sees them.
    private def bound(seq : Array(Expr), e : Expr, at : {Int32, Int32}, type : TypeNode? = nil) : String
      return e.name if e.is_a?(Ident) && @locals.includes?(e.name)
      name = fresh("side")
      seq << Assign.new(*at, Ident.new(*at, name), e, type)
      name
    end

    # Two collections compared element by element; nil when the left side,
    # of `type`, is no collection, or the right side's type, `other`, is
    # still unknown.
    private def by_value(e : Binary, type : TypeNode, other : TypeNode?) : Expr?
      kind = kind_of(type) || return
      literal = collection?(e.right)
      return unless literal || other || literal?(e.right)
      return if other && !(other.is_a?(NamedType) || other.is_a?(TupleType))
      unless literal ? literal_kind(e.right) == kind : other && kind_of(other) == kind
        what = other ? "`#{written(other)}`" : "this literal"
        raise ParseError.new("`#{written(type)}` and #{what} are never equal: `==` compares two values of one type", e.line, e.col)
      end
      @decided = true
      at = {e.line, e.col}
      seq = [] of Expr
      left = bound(seq, e.left, at)
      right = bound(seq, e.right, at, literal && type.is_a?(TupleType) ? type : nil)
      if type.is_a?(TupleType)
        seq << members_equal(e, left, right, type.types.size)
      else
        same = fresh("same")
        sizes = {left, right}.map { |side| Call.new(*at, Ident.new(*at, side), "size", [] of Expr, [] of NamedArg, nil, true, *at).as(Expr) }
        seq << Assign.new(*at, Ident.new(*at, same), Binary.new(*at, "==", *sizes), nil)
        seq.concat(kind == "Array" ? elements_equal(e, left, right, same) : entries_equal(e, left, right, same))
        seq << Ident.new(*at, same)
      end
      seq << Unary.new(*at, "!", Paren.new(*at, seq.pop)) if e.op == "!="
      seq.size == 1 ? seq[0] : Sequence.new(*at, seq)
    end

    # What `type` is compared as: `Array`, `HashMap`, a tuple's size, or nil.
    private def kind_of(type : TypeNode) : (String | Int32)?
      case type
      when TupleType then type.types.size
      when NamedType
        case type.name
        when "Array"                  then "Array"
        when "HashMap", "Hash", "Map" then "HashMap"
        end
      end
    end

    private def literal_kind(e : Expr) : (String | Int32)?
      case e
      when ArrayLit then "Array"
      when HashLit  then "HashMap"
      when TupleLit then e.items.size
      end
    end

    private def members_equal(e : Binary, left : String, right : String, size : Int32) : Expr
      at = {e.line, e.col}
      members = (1..size).map do |i|
        Binary.new(*at, "==", FieldRead.new(*at, Ident.new(*at, left), "_#{i}"), FieldRead.new(*at, Ident.new(*at, right), "_#{i}")).as(Expr)
      end
      members.reduce { |all, member| Binary.new(*at, "&&", all, member) }
    end

    # The loop that clears `same` at the first index whose elements differ.
    private def elements_equal(e : Binary, left : String, right : String, same : String) : Array(Expr)
      at = {e.line, e.col}
      index = fresh("i")
      element = ->(side : String) { Index.new(*at, Ident.new(*at, side), [Ident.new(*at, index).as(Expr)], true).as(Expr) }
      more = Binary.new(*at, "<", Ident.new(*at, index), Call.new(*at, Ident.new(*at, left), "size", [] of Expr, [] of NamedArg, nil, true, *at))
      step = Assign.new(*at, Ident.new(*at, index), Binary.new(*at, "&+", Ident.new(*at, index), IntLit.new(*at, "1", nil)), nil)
      [
        Assign.new(*at, Ident.new(*at, index), IntLit.new(*at, "0", nil), NamedType.new(*at, "USize")),
        While.new(*at, Binary.new(*at, "&&", Ident.new(*at, same), more), [compare(e, same, element.call(left), element.call(right)), step] of Expr),
      ] of Expr
    end

    # The loop that clears `same` at the first entry of `left` that `right`
    # lacks or has with another value.
    private def entries_equal(e : Binary, left : String, right : String, same : String) : Array(Expr)
      at = {e.line, e.col}
      key = fresh("k")
      value = fresh("v")
      found = Index.new(*at, Ident.new(*at, right), [Ident.new(*at, key).as(Expr)], true)
      body = [If.new(*at, Ident.new(*at, same), [compare(e, same, Ident.new(*at, value), found)] of Expr, nil)] of Expr
      block = Lambda.new(*at, [Param.new(*at, value, nil, nil), Param.new(*at, key, nil, nil)], body)
      [Call.new(*at, Ident.new(*at, left), "each_with_index", [] of Expr, [] of NamedArg, block, false, *at)] of Expr
    end

    # `same = left == right`, false when either cannot be read.
    private def compare(e : Binary, same : String, left : Expr, right : Expr) : Expr
      at = {e.line, e.col}
      set = ->(value : Expr) { Assign.new(*at, Ident.new(*at, same), value, nil).as(Expr) }
      Begin.new(*at, [set.call(Binary.new(*at, "==", left, right))], [set.call(BoolLit.new(*at, false))], nil)
    end

    # Gives the collection literal `e`, and those in it, the types that
    # `type` has: the hashes only, unless `arrays`, as ponyc gives an array
    # literal the type its context wants.
    private def fill(e : Expr, type : TypeNode, arrays : Bool = false) : Nil
      if type.is_a?(UnionType)
        kind = literal_kind(e) || return
        type.types.find { |each| kind_of(each) == kind }.try { |each| fill(e, each, arrays) }
      elsif e.is_a?(TupleLit) && type.is_a?(TupleType)
        e.items.zip?(type.types) { |item, member| fill(item, member, arrays) if member }
      elsif type.is_a?(NamedType) && kind_of(type) == literal_kind(e)
        case e
        when ArrayLit
          e.of_type ||= type.args[0]? if arrays
          type.args[0]?.try { |element| e.elems.each { |each| fill(each, element, arrays) } }
        when HashLit
          e.key_type ||= type.args[0]?
          e.value_type ||= type.args[1]?
          type.args[1]?.try { |value| e.values.each { |each| fill(each, value, arrays) } }
        end
      end
    end

    private def collection?(e : Expr) : Bool
      !literal_kind(e).nil?
    end

    # Whether `e` is made of literals, so it has no type of its own and is
    # not nil.
    private def value?(e : Expr) : Bool
      case e
      when Paren  then value?(e.expr)
      when Unary  then value?(e.operand)
      when Binary then value?(e.left) && value?(e.right)
      else             literal?(e) || collection?(e)
      end
    end

    # `type` without the viewpoint it is read through, as `this->T` in a
    # method that only reads the object.
    private def unseen(type : TypeNode) : TypeNode
      type.is_a?(ArrowType) ? unseen(type.right) : type
    end

    private def written(type : TypeNode) : String
      PonyType.to_sparkle(Narrowing.capless(type)).gsub(/HashMap\((.*), HashEq\(.*?\)\)/) { "Hash(#{$~[1]})" }
    end
  end
end
