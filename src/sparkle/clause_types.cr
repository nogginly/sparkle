require "./ast"
require "./audit"
require "./rules"
require "./smt"

module Sparkle
  # The integer types of a type's clauses, read from its declarations: the
  # type-check rounds see the checks made from a clause, not the clause.
  class ClauseTypes
    WRAPPING = {"&+", "&-", "&*"}

    # By `object_id`, the Pony type that each `&+`, `&-` and `&*` in the
    # clauses of `decl` and its methods wraps in, and that of what each
    # conversion there converts. One that the declarations do not settle is
    # left out.
    def self.of(decl : TypeDecl) : Hash(UInt64, String)
      found = {} of UInt64 => String
      new(decl, nil, found).read(decl.maintains)
      decl.methods.each { |method| new(decl, method, found).read(method.expects + method.guarantees) }
      found
    end

    def initialize(@decl : TypeDecl, @method : Method?, @found : Hash(UInt64, String))
    end

    def read(clauses : Array(Clause)) : Nil
      clauses.each { |clause| walk(clause.cond) }
    end

    # The type of `e`, once those within it are recorded.
    private def walk(e : Expr) : String?
      case e
      when IntLit     then e.suffix.try { |suffix| suffix if Smt::RANGES.has_key?(suffix) }
      when Paren, Old then walk(e.expr)
      when Unary      then walk(e.operand)
      when Binary     then binary(e)
      when Call       then call(e)
      when ResultRef  then Smt.integer(@method.try(&.ret))
      when IVarRef    then Smt.integer(@decl.fields.find { |field| field.name == e.name }.try(&.type))
      when Ident      then named(e.name)
      end
    end

    private def binary(e : Binary) : String?
      left, right = walk(e.left), walk(e.right)
      type = left == right ? left : (left && right ? nil : left || right)
      if WRAPPING.includes?(e.op)
        @found[e.object_id] = type if type
        type
      elsif {"+", "-", "*", "/", "%"}.includes?(e.op)
        type
      end
    end

    private def call(e : Call) : String?
      recv = e.recv
      return if e.block || !e.args.empty? || !e.named.empty?
      return getter(e.name) if recv.nil? || recv.is_a?(SelfRef)
      target = Rules::CONVERSIONS[e.name]? || (Prover::PONY_TARGETS[e.name] if Audit::CONVERSIONS.includes?(e.name))
      from = walk(recv)
      if target
        @found[e.object_id] = from if from
        target if Smt::RANGES.has_key?(target)
      elsif e.name == "size" && array?(recv)
        "USize"
      end
    end

    private def named(name : String) : String?
      param = @method.try(&.params.find { |found| found.name == name })
      param ? Smt.integer(param.type) : getter(name)
    end

    private def getter(name : String) : String?
      Smt.integer(@decl.methods.find { |method| method.name == name && method.params.empty? }.try(&.ret))
    end

    private def array?(e : Expr) : Bool
      type = case e
             when IVarRef   then @decl.fields.find { |field| field.name == e.name }.try(&.type)
             when Ident     then @method.try(&.params.find { |found| found.name == e.name }).try(&.type)
             when ResultRef then @method.try(&.ret)
             end
      type.is_a?(NamedType) && type.name.in?("Array", "String")
    end
  end
end
