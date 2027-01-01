require "./token"

module Sparkle
  CAPABILITIES = %w[iso trn ref val box tag]
  GENERIC_CAPS = %w[read send share alias any]
  ALL_CAPS     = CAPABILITIES + GENERIC_CAPS

  # Base of every AST node; `line` and `col` are 1-based positions in the
  # Sparkle source.
  abstract class Node
    property line : Int32
    property col : Int32

    def initialize(@line, @col)
    end

    # Whether `other` is the same code: positions, and the space within the
    # text of a clause, do not count.
    def alike?(other : Node) : Bool
      same?(other)
    end

    def self.alike?(a : Node, b : Node) : Bool
      a.alike?(b)
    end

    def self.alike?(a : Array, b : Array) : Bool
      a.size == b.size && a.zip(b).all? { |x, y| alike?(x, y) }
    end

    def self.alike?(a : String, b : String) : Bool
      a.delete(&.whitespace?) == b.delete(&.whitespace?)
    end

    def self.alike?(a, b) : Bool
      a == b
    end

    # Each node directly inside this one, types included.
    def each_node(&visit : Node -> Nil) : Nil
    end

    # Replaces each type written inside this one by what `change` gives.
    # Lists are changed in place.
    def change_types(change : TypeNode -> TypeNode) : Nil
    end

    protected def self.types(value : T, change : TypeNode -> TypeNode) : T forall T
      case value
      when TypeNode then return change.call(value).as(T)
      when Node     then value.change_types(change)
      when Array    then value.map! { |each| types(each, change) }
      when Tuple    then value.each { |each| types(each, change) }
      end
      value
    end

    protected def self.nodes(value, visit : Node -> Nil) : Nil
      case value
      when Node         then visit.call(value)
      when Array, Tuple then value.each { |each| nodes(each, visit) }
      end
    end
  end

  macro node(name, parent, *fields, &block)
    class {{ name }} < {{ parent }}
      {% for f in fields %}
        property {{ f.var }} : {{ f.type }}{% if !f.value.is_a?(Nop) %} = {{ f.value }}{% end %}
      {% end %}

      def initialize(line : Int32, col : Int32{% for f in fields %}, @{{ f.var }} : {{ f.type }}{% if !f.value.is_a?(Nop) %} = {{ f.value }}{% end %}{% end %})
        super(line, col)
      end

      def alike?(other : Node) : Bool
        return false unless other.is_a?({{ name }})
        {% for f in fields %}
          {% unless %w[name_line name_col last tests].includes?(f.var.stringify) %}
            return false unless Node.alike?(@{{ f.var }}, other.{{ f.var }})
          {% end %}
        {% end %}
        true
      end

      def each_node(&visit : Node -> Nil) : Nil
        {% for f in fields %}
          Node.nodes(@{{ f.var }}, visit)
        {% end %}
      end

      def change_types(change : TypeNode -> TypeNode) : Nil
        {% for f in fields %}
          @{{ f.var }} = Node.types(@{{ f.var }}, change)
        {% end %}
      end

      def_clone

      {{ block.body if block }}
    end
  end

  abstract class TypeNode < Node
  end

  # `cap` is the capability written before the name (Sparkle) or after it
  # (Pony); `eph` is "^" or "!".
  node NamedType, TypeNode, name : String, args : Array(TypeNode) = [] of TypeNode, cap : String? = nil, eph : String? = nil
  node CapType, TypeNode, cap : String
  node UnionType, TypeNode, types : Array(TypeNode)
  node IsectType, TypeNode, types : Array(TypeNode)
  node TupleType, TypeNode, types : Array(TypeNode)
  node ArrowType, TypeNode, left : TypeNode, right : TypeNode
  node ProcType, TypeNode, params : Array(TypeNode), ret : TypeNode?, cap : String? = nil, eph : String? = nil, partial : Bool = false

  abstract class Expr < Node
  end

  node Param, Node, name : String, type : TypeNode?, default : Expr?

  node IntLit, Expr, text : String, suffix : String?
  node FloatLit, Expr, text : String, suffix : String?
  node StrLit, Expr, parts : Array(String | Expr)
  node CharLit, Expr, text : String
  node BoolLit, Expr, value : Bool
  node NilLit, Expr
  node SelfRef, Expr
  node Ident, Expr, name : String
  node IVarRef, Expr, name : String
  node TypeRef, Expr, type : TypeNode
  node Paren, Expr, expr : Expr
  node NamedArg, Node, name : String, value : Expr
  # A block. `maintains` is a `loop do` body's clauses, and `checks` the
  # tests the contracts pass makes of them.
  node Lambda, Expr, params : Array(Param), body : Array(Expr), brace : Bool = false, maintains : Array(Clause) = [] of Clause, checks : Array(Expr) = [] of Expr
  node AmpMethod, Expr, name : String
  node Call, Expr, recv : Expr?, name : String, args : Array(Expr), named : Array(NamedArg), block : Lambda?, parens : Bool, name_line : Int32, name_col : Int32, post : Bool = false, converts : TypeNode? = nil
  node FieldRead, Expr, recv : Expr, name : String
  # `bang` is `a[i]!`, which may fail; `nilable` is `a[i]?`, nil instead.
  node Index, Expr, recv : Expr, args : Array(Expr), bang : Bool, nilable : Bool = false
  node Assign, Expr, target : Expr, value : Expr, type : TypeNode?, multiple : Bool = false
  node OpAssign, Expr, target : Expr, op : String, value : Expr, checked : TypeNode? = nil, wraps : TypeNode? = nil
  # `tests` marks an `||` whose value only decides a condition.
  node Binary, Expr, op : String, left : Expr, right : Expr, checked : TypeNode? = nil, wraps : TypeNode? = nil, tests : Bool = false
  node Unary, Expr, op : String, operand : Expr, checked : TypeNode? = nil
  node Ternary, Expr, cond : Expr, then_ : Expr, else_ : Expr
  node If, Expr, cond : Expr, then_ : Array(Expr), else_ : Array(Expr)?, negate : Bool = false, is_elsif : Bool = false, modifier : Bool = false
  # `while` or, when `inverted`, `until`. `maintains` is the body's
  # clauses, and `checks` the tests the contracts pass makes of them, run
  # before each test of the condition.
  node While, Expr, cond : Expr, body : Array(Expr), inverted : Bool = false, maintains : Array(Clause) = [] of Clause, checks : Array(Expr) = [] of Expr
  node TypePattern, Expr, name : String, type : TypeNode, narrows : Bool = false
  node PredicatePattern, Expr, name : String
  node TuplePattern, Expr, items : Array(Expr)
  # `guard`, made by `Narrowing`, is a condition the pattern must also meet.
  node When, Node, patterns : Array(Expr), body : Array(Expr), guard : Expr? = nil
  # `chained`, set by `Narrowing`, marks `x && c` while the type of `c`, and
  # so what the chain gives when `x` is nil, is unknown.
  node Case, Expr, subject : Expr, whens : Array(When), else_ : Array(Expr)?, exhaustive : Bool = false, chained : Bool = false
  node Begin, Expr, body : Array(Expr), rescue_body : Array(Expr)?, ensure_body : Array(Expr)?
  node Raise, Expr
  # `yield a, b` in a yielding method; see `Inliner`.
  node Yield, Expr, args : Array(Expr)
  # `unreachable`, which stops the program if it is reached. The `Inliner`
  # makes one with a `type`, the type of the value it stands for.
  node Unreachable, Expr, type : TypeNode? = nil
  # Made by the `Inliner`, never parsed: statements whose last is the value;
  # and statements run once, in which `next` ends the run, or, with a
  # `value` type, `break v` ends it with the value `v`.
  # A `Sequence` with `maintains` is one run of a block that has them;
  # `label` says which `yield` it stands for, when there are several.
  node Sequence, Expr, body : Array(Expr), maintains : Array(Clause) = [] of Clause, label : String = "", asks : Call? = nil, bound : Int32 = 0, reads : Bool = false
  # A loop's or block's `maintains` written after statements of its body,
  # which holds where it stands; `checks` are the tests the contracts pass
  # makes of `clauses`, which run in its place.
  node Checkpoint, Expr, clauses : Array(Clause), checks : Array(Expr) = [] of Expr
  node RunOnce, Expr, body : Array(Expr), value : TypeNode? = nil
  node Return, Expr, value : Expr?
  node Break, Expr, value : Expr? = nil
  # `leaves` marks the `next` that ends a block's run for its `break`.
  node Next, Expr, value : Expr? = nil, leaves : Bool = false
  node Consume, Expr, expr : Expr
  node Recover, Expr, cap : String?, body : Array(Expr)
  node ArrayLit, Expr, elems : Array(Expr), of_type : TypeNode?
  node TupleLit, Expr, items : Array(Expr)
  # `{k => v, …}`; the types are written (`of K => V`) or found by `Narrowing`.
  node HashLit, Expr, keys : Array(Expr), values : Array(Expr), key_type : TypeNode?, value_type : TypeNode?
  node RangeLit, Expr, from : Expr, to : Expr, exclusive : Bool
  node AsCast, Expr, expr : Expr, type : TypeNode
  node EnumRef, Expr, enum_name : String, member : String
  # `subject.should matcher(args)`, or `should_not`; `texts` is the source of
  # each argument. Only in a spec file, where `Specs` rewrites it.
  node Expectation, Expr, subject : Expr, negate : Bool, matcher : String, args : Array(Expr), texts : Array(String)
  # `expr` as text, for a failure's message: as printed inside an array, or
  # the name of its type when that has no `string`.
  node Inspect, Expr, expr : Expr
  # `old(expr)` and `result`, only inside a `guarantees` clause.
  node Old, Expr, expr : Expr
  node ResultRef, Expr

  # Where a capability was written, for `sparkle caps`.
  record CapUse, position : String, cap : String, line : Int32, col : Int32

  node Field, Node, name : String, type : TypeNode?, init : Expr?

  # Where the clause of a trait's or an interface's method was written;
  # `owner` is the method, as `Sink.put`.
  record Source, file : String, line : Int32, col : Int32, owner : String

  # What a `modifies` clause lists: fields and parameters that hold arrays,
  # and slots of one, `a[i]`.
  node Places, Expr, items : Array(Expr) do
    # Whether `name`, as `@count` or `xs`, is listed as a whole.
    def whole?(name : String) : Bool
      items.any? { |item| Places.name(item) == name }
    end

    # The index of each slot of the array `name` that is listed.
    def slots(name : String) : Array(Expr)
      items.compact_map { |item| item.args[0] if item.is_a?(Index) && Places.name(item.recv) == name }
    end

    # The name of the field or variable `e`, as it is written.
    def self.name(e : Expr) : String?
      case e
      when IVarRef then "@#{e.name}"
      when Ident   then e.name
      end
    end
  end

  # One condition of an `expects`, `guarantees` or `maintains` clause, with
  # its source text; `kind` is the clause's word. `source` is where a clause
  # that a type takes from a trait or an interface was written. A method's
  # `modifies` lines are one clause among its `guarantees`, whose condition
  # is a `Places`.
  node Clause, Node, kind : String, cond : Expr, text : String, source : Source? = nil

  # `&block : A, B -> C` in a method's parameters: the block's parameter
  # types and the type of its value.
  node BlockParam, Node, name : String, inputs : Array(TypeNode), output : TypeNode?

  # `kind` is "def", "be" (a message handler, written `on`) or "abstract"; `self_recv` marks `def self.name`.
  # `forall` names the types each call fixes (`forall B`).
  # A `trusted` method keeps its clauses' checks in every build, and the
  # prover takes what it cannot prove of it as given.
  node Method, Node, kind : String, cap : String?, self_recv : Bool, name : String, params : Array(Param), ret : TypeNode?, body : Array(Expr)?, name_line : Int32, name_col : Int32, expects : Array(Clause) = [] of Clause, guarantees : Array(Clause) = [] of Clause, block : BlockParam? = nil, forall : Array(String) = [] of String, trusted : Bool = false

  node TypeParam, Node, name : String, constraint : TypeNode?
  # `kind` is "class", "actor", …, or "module"; `reopens` marks a class
  # named after a Pony type, whose methods, like a module's, are inline-only.
  node Constant, Node, name : String, value : Expr, type : TypeNode? = nil
  node TypeDecl, Node, kind : String, cap : String?, name : String, tparams : Array(TypeParam), includes : Array(TypeNode), fields : Array(Field), methods : Array(Method), maintains : Array(Clause) = [] of Clause, reopens : Bool = false, constants : Array(Constant) = [] of Constant
  node AliasDecl, Node, name : String, type : TypeNode
  node RequireDecl, Node, path : String

  # `value` is the member's resolved integer value.
  node EnumMember, Node, name : String, value : Int64
  node EnumDecl, Node, name : String, members : Array(EnumMember)

  # `describe name do … end` and `it name do |done| … end`, in a spec file;
  # `last` is the line of the `end`.
  node SpecGroup, Node, name : String, items : Array(Node)
  node SpecCase, Node, name : String, body : Array(Expr), done : String?, pending : Bool, last : Int32

  # The primitive `_SpkContract` and the C functions it calls, which the
  # checks made by `Contracts` need once per package.
  node ContractSupport, Node

  class Program
    getter items : Array(Node)
    getter cap_uses : Array(CapUse)

    # Where the program first writes what only a spec file can.
    property spec : Node? = nil

    def initialize(@items, @cap_uses)
    end
  end
end
