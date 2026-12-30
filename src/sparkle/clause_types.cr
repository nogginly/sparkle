require "./ast"
require "./contracts"
require "./rules"
require "./smt"

module Sparkle
  # The integer types of a type's clauses, read from its declarations: the
  # type-check rounds see the checks made from a clause, not the clause.
  class ClauseTypes
    ARITHMETIC = {"+", "-", "*", "/", "%", "&+", "&-", "&*"}
    COMPARISON = {"==", "!=", "<", "<=", ">", ">="}
    SIZED      = {"Array", "String", "Hash"}

    # By `object_id`, the Pony type of each arithmetic operation in the
    # clauses of `decl`, its methods and their loops and blocks, and that of what each conversion
    # there converts. One that the declarations do not settle is left out.
    # `named` holds the program's types.
    def self.of(decl : TypeDecl, named : Hash(String, TypeDecl)) : Hash(UInt64, String)
      found = {} of UInt64 => String
      new(decl, nil, named, found).read(decl.maintains)
      decl.methods.each do |method|
        new(decl, method, named, found).read(method.expects + method.guarantees)
        new(decl, method, named, found, locals(method)).read(within(method))
      end
      found
    end

    # The clauses of the loops and blocks in `method`, and those that
    # stand among their statements.
    private def self.within(method : Method) : Array(Clause)
      clauses = [] of Clause
      each(method) do |e|
        case e
        when While      then clauses.concat(e.maintains)
        when Call       then e.block.try { |block| clauses.concat(block.maintains) }
        when Checkpoint then clauses.concat(e.clauses)
        end
      end
      clauses
    end

    # The integer types that the assignments in `method` show its locals
    # to have; nil for one whose assignments do not agree.
    private def self.locals(method : Method) : Hash(String, String?)
      types = {} of String => String?
      each(method) do |e|
        next unless e.is_a?(Assign | OpAssign) && (target = e.target).is_a?(Ident)
        type = e.is_a?(OpAssign) ? Smt.integer(e.checked || e.wraps) : Smt.integer(e.type) || assigned(e.value)
        next unless type
        types[target.name] = types.fetch(target.name, type) == type ? type : nil
      end
      types
    end

    private def self.assigned(e : Expr) : String?
      case e
      when IntLit then suffix(e)
      when Paren  then assigned(e.expr)
      when Unary  then Smt.integer(e.checked)
      when Binary then Smt.integer(e.checked || e.wraps)
      when Call   then converted(e) if e.recv && e.args.empty?
      end
    end

    private def self.each(method : Method, &visit : Expr -> Nil) : Nil
      method.body.try &.each do |stmt|
        Walk.find(stmt) do |e|
          visit.call(e)
          false
        end
      end
    end

    # The type that the literal `e` names, if an integer's.
    def self.suffix(e : IntLit) : String?
      e.suffix.try { |suffix| suffix if Smt::RANGES.has_key?(suffix) }
    end

    # The integer type that `e` converts to, if it is a conversion by name.
    protected def self.converted(e : Call) : String?
      target = Rules::CONVERSIONS[e.name]? || Prover::PONY_TARGETS[e.name]?
      target if target && Smt::RANGES.has_key?(target)
    end

    # The type of each parameter of the blocks around what is being read.
    @blocks = {} of String => TypeNode?

    # `locals` holds the integer types of the method's locals, when the
    # clauses stand in its body.
    def initialize(@decl : TypeDecl, @method : Method?, @named : Hash(String, TypeDecl), @found : Hash(UInt64, String), @locals : Hash(String, String?)? = nil)
    end

    def read(clauses : Array(Clause)) : Nil
      clauses.each { |clause| walk(clause.cond) }
    end

    # The integer type of `e`, once those within it are recorded.
    private def walk(e : Expr) : String?
      case e
      when IntLit     then ClauseTypes.suffix(e)
      when Paren, Old then walk(e.expr)
      when Unary      then keep(e, walk(e.operand))
      when Binary     then binary(e)
      when Call       then call(e)
      when Ternary    then ternary(e)
      when Index      then index(e)
      when Places     then places(e)
      else                 integer(declared(e))
      end
    end

    # The integer type that `type` is, or holds besides nil: a clause does
    # arithmetic on an optional only where it is narrowed.
    private def integer(type : TypeNode?) : String?
      return Smt.integer(type) unless type.is_a?(UnionType)
      rest = type.types.reject { |each| each.is_a?(NamedType) && each.name.in?("Nil", "None") }
      Smt.integer(rest[0]) if rest.size == 1
    end

    private def keep(e : Expr, type : String?) : String?
      @found[e.object_id] = type if type
      type
    end

    # The index of an array is a `USize`.
    private def index(e : Index) : String?
      walk(e.recv)
      e.args.each do |arg|
        known = walk(arg)
        settle(arg, "USize") if known.nil? && declared(e.recv).as?(NamedType).try(&.name) == "Array"
      end
      integer(declared(e))
    end

    private def places(e : Places) : Nil
      e.items.each { |item| walk(item) }
    end

    # Both sides of an operation have one type, so either gives the other's.
    private def binary(e : Binary) : String?
      left, right = walk(e.left), walk(e.right)
      return left || right if e.op == "||"
      return unless ARITHMETIC.includes?(e.op) || COMPARISON.includes?(e.op)
      type = left || right
      return if type.nil? || (left && right && left != right)
      settle(e.left, type) unless left
      settle(e.right, type) unless right
      keep(e, type) if ARITHMETIC.includes?(e.op)
    end

    # Both results of `c ? a : b` have one type, so either gives the other's.
    private def ternary(e : Ternary) : String?
      walk(e.cond)
      yes, no = walk(e.then_), walk(e.else_)
      type = yes || no
      return if type.nil? || (yes && no && yes != no)
      settle(e.then_, type) unless yes
      settle(e.else_, type) unless no
      type
    end

    # Gives `type` to the literals' arithmetic in `e`, which had none.
    private def settle(e : Expr, type : String) : Nil
      case e
      when Paren, Old then settle(e.expr, type)
      when Ternary
        settle(e.then_, type)
        settle(e.else_, type)
      when Unary
        keep(e, type)
        settle(e.operand, type)
      when Binary
        return unless ARITHMETIC.includes?(e.op)
        keep(e, type)
        settle(e.left, type)
        settle(e.right, type)
      end
    end

    private def call(e : Call) : String?
      recv = e.recv
      if (block = e.block) && recv
        return run(block, element(declared(recv)))
      end
      from = recv.try { |found| walk(found) }
      return unless e.args.empty? && e.named.empty?
      if recv && (target = ClauseTypes.converted(e))
        keep(e, from || ("I32" if recv.is_a?(IntLit)))
        return target
      end
      integer(declared(e))
    end

    private def run(block : Lambda, element : TypeNode?) : Nil
      saved = @blocks
      @blocks = saved.merge(block.params.to_h { |param| {param.name, block.params.size == 1 ? element : nil} })
      block.body.each { |e| walk(e) }
      nil
    ensure
      @blocks = saved if saved
    end

    # The place that `t[1]` reads in the tuple `t`.
    def self.part(e : Index) : Int32?
      place = e.args[0]?
      place.text.to_i? if place.is_a?(IntLit) && e.args.size == 1 && !e.bang && !e.nilable
    end

    # The type that the declarations give `e`, if any.
    private def declared(e : Expr) : TypeNode?
      case e
      when Paren, Old then declared(e.expr)
      when ResultRef  then @method.try(&.ret)
      when IVarRef    then @decl.fields.find { |field| field.name == e.name }.try(&.type)
      when Index
        type = declared(e.recv)
        type.is_a?(TupleType) ? ClauseTypes.part(e).try { |i| type.types[i]? } : element(type)
      when Ident
        return @blocks[e.name] if @blocks.has_key?(e.name)
        param = @method.try(&.params.find { |found| found.name == e.name })
        return param.type if param
        locals = @locals || return returned(@decl, e.name)
        locals[e.name]?.try { |type| NamedType.new(e.line, e.col, type) }
      when TypeRef
        type = e.type
        @decl.constants.find { |constant| constant.name == type.name }.try(&.type) if type.is_a?(NamedType)
      when Call then read(e)
      end
    end

    private def read(e : Call) : TypeNode?
      return if e.block || !e.args.empty? || !e.named.empty?
      recv = e.recv
      return returned(@decl, e.name) if recv.nil? || recv.is_a?(SelfRef)
      if recv.is_a?(TypeRef)
        return recv.type if e.name.in?("min_value", "max_value")
        type = recv.type
      else
        type = declared(recv)
      end
      return unless type.is_a?(NamedType)
      return element(type) if type.name == "Array" && e.name.in?("first?", "last?")
      if decl = @named[type.name]?
        found = returned(decl, e.name)
        return found if found || !SIZED.includes?(type.name)
      end
      NamedType.new(e.line, e.col, "USize") if e.name == "size" && SIZED.includes?(type.name)
    end

    private def returned(decl : TypeDecl, name : String) : TypeNode?
      decl.methods.find { |method| method.name == name && method.params.empty? }.try(&.ret)
    end

    private def element(type : TypeNode?) : TypeNode?
      type.args[0]? if type.is_a?(NamedType) && type.name == "Array"
    end
  end
end
