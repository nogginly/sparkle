require "./ast"
require "./rules"
require "./pony_type"
require "./ponyc/tree"
require "./contracts"
require "./drops"

module Sparkle
  # Lowers a Sparkle program to ponyc AST nodes, in the shape ponyc's parser
  # builds for the equivalent Pony. Constructs it cannot lower yet
  # raise a `ParseError` at their position.
  class Lowerer
    alias Node = Ponyc::Tree::Node
    alias Tk = Ponyc::Tk

    ENTITIES = {"actor" => Tk::ACTOR, "class" => Tk::CLASS, "struct" => Tk::STRUCT, "primitive" => Tk::PRIMITIVE, "trait" => Tk::TRAIT, "interface" => Tk::INTERFACE}

    BINARY = {
      "+" => Tk::PLUS, "-" => Tk::MINUS, "*" => Tk::MULTIPLY, "/" => Tk::DIVIDE, "%" => Tk::REM,
      "&+" => Tk::PLUS, "&-" => Tk::MINUS, "&*" => Tk::MULTIPLY,
      "==" => Tk::EQ, "!=" => Tk::NE, "<" => Tk::LT, "<=" => Tk::LE, ">" => Tk::GT, ">=" => Tk::GE,
      ">>" => Tk::RSHIFT, "&" => Tk::AND, "|" => Tk::OR, "^" => Tk::XOR, "is" => Tk::IS, "isnt" => Tk::ISNT,
    }

    LOGICAL = {"&&" => Tk::AND, "||" => Tk::OR}

    ESCAPES = {'a' => '\a', 'b' => '\b', 'e' => '\e', 'f' => '\f', 'n' => '\n', 'r' => '\r', 't' => '\t', 'v' => '\v', '\\' => '\\', '"' => '"'}

    CHAR_ESCAPES = ESCAPES.reject('"').merge({'\'' => '\'', '0' => '\0'})

    HEX_ESCAPES = {'x' => 2, 'u' => 4, 'U' => 6}

    LITERAL_ARITHMETIC = %w[+ - * / % &+ &- &*]

    # The `_SpkContract` helper for each checked operator, and the `Integer`
    # method it calls.
    CHECKED = {"+" => {"add", "addc"}, "-" => {"sub", "subc"}, "*" => {"mul", "mulc"}, "/" => {"div", "divc"}, "%" => {"rem", "remc"}}

    CHAR_HEX_ESCAPES = {'x' => 2}

    GENERIC_CAP_TOKENS = {"read" => Tk::CAP_READ, "send" => Tk::CAP_SEND, "share" => Tk::CAP_SHARE, "alias" => Tk::CAP_ALIAS, "any" => Tk::CAP_ANY}

    @scope = Set(String).new
    @literal_default : String? = nil
    @ivars = Set(String).new
    @method_names = Set(String).new
    @collections = false
    @bound = 0
    @loop_condition = false
    @own_type = ""
    @own_constants = Set(String).new

    # `calls` holds the positions of the bare `x.name`s that are method calls;
    # `primed` is `Rules.primed_params` and `predicates` is
    # `Rules.enum_predicates`, both over the package.
    def initialize(@tree : Ponyc::Tree, @calls : Set({Int32, Int32}) = Set({Int32, Int32}).new, @primed : Hash(String, Set(String)) = Hash(String, Set(String)).new, @predicates : Rules::Predicates = Rules::Predicates.new)
    end

    @file = ""
    @uses = [] of String
    @stub_names = Set(String).new
    @plain = Set({String, Int32, Int32}).new
    @probes = {} of {String, Int32, Int32} => Expr
    @narrowing = {} of UInt64 => {Int32, Int32}
    @drops : Drops? = nil

    # Lowers a program whose yielding methods are not inlined yet, for a
    # type-checking round: `yield a` is `a`, and a call to a method named
    # in `names` drops its block, unless its name position is in `plain`.
    def stub(names : Set(String), plain : Set({String, Int32, Int32}), probes : Hash({String, Int32, Int32}, Expr) = {} of {String, Int32, Int32} => Expr) : self
      @stub_names = names
      @plain = plain
      @probes = probes
      self
    end

    # Lowers each expression in `probes`, by object id, inside a sequence at
    # the position given, whose type a round reports (see `Narrowing`).
    def narrowing(probes : Hash(UInt64, {Int32, Int32})) : self
      @narrowing = probes
      self
    end

    # Lowers the checks `drops` names as plain operations.
    def drops(drops : Drops?) : self
      @drops = drops
      self
    end

    # The packages every file has a `use` of, by path or key.
    def packages(uses : Array(String)) : self
      @uses = uses
      self
    end

    # Appends the type declarations of `program`, read from `source` and
    # named `file` in error messages, to the tree.
    def lower(program : Program, file : String, source : String) : Nil
      @tree.open(file, source)
      @file = file
      @collections = false
      program.items.each do |item|
        case item
        when TypeDecl
          @tree.add(entity(item)) unless Rules.inline_only?(item)
          format_support(at(item)) if item.name == Narrowing::FLOAT_TEXT
          @tree.add(constants(item)) unless item.constants.empty?
        when EnumDecl        then enum_decl(item).each { |node| @tree.add(node) }
        when AliasDecl       then @tree.add(type_alias(item.name, type(item.type), at(item)))
        when RequireDecl     then next
        when ContractSupport then contract_support(at(item))
        else                      unsupported(item, "this declaration")
        end
      end
      uses = @uses.dup
      uses << "collections" if @collections && !uses.includes?("collections")
      uses.reverse_each { |path| @tree.use(path) }
    end

    FORMAT = "SpkFormat"

    # `primitive SpkFormat` with `exponent(to, size, places, x)`, which
    # writes `x` as `d.ddde±xx` at `to`, through C's `snprintf`. Added
    # beside the prelude's `SpkFloat`, which calls it.
    private def format_support(pos : {Int32, Int32}) : Nil
      bytes = -> { @tree.nominal("Pointer", pos, [nominal("U8", pos)], Tk::TAG) }
      list = [{"to", bytes.call}, {"size", nominal("USize", pos)}, {"places", nominal("I32", pos)}, {"x", nominal("F64", pos)}]
      args = [reference("to", pos), reference("size", pos), method_call_at(pos, @tree.named(Tk::STRING, "%.*e", pos), "cstring"), reference("places", pos), reference("x", pos)]
      write = plain_fun("exponent", params(list, pos), [ffi_call("snprintf", pos, args)], pos)
      @tree.add(@tree.node(Tk::PRIMITIVE, pos, [id(FORMAT, pos), none, none, none, @tree.node(Tk::MEMBERS, pos, [write]), none, none], scope: true))
      @tree.use_ffi(ffi_decl("snprintf", nominal("I32", pos), pos, params([{"to", bytes.call}, {"size", nominal("USize", pos)}, {"fmt", bytes.call}], pos, variadic: true)))
    end

    # `primitive _SpkContract` with `fail(message)`, which prints `message`
    # on standard error and exits with status 1, `keep(value: Any val)`,
    # which only type-checks, and `absurd[_SpkT](): _SpkT`, a value never reached,
    # which fails if it is; then the C functions `fail` calls. Added once
    # per package.
    private def contract_support(pos : {Int32, Int32}) : Nil
      return if @tree.support?
      @tree.support = true
      string = nominal("String", pos)
      bytes = -> { @tree.nominal("Pointer", pos, [nominal("U8", pos)], Tk::TAG) }
      fail_body = [
        ffi_call("fprintf", pos, [ffi_call("pony_os_stderr", pos), method_call_at(pos, @tree.named(Tk::STRING, "%s\n", pos), "cstring"), method_call_at(pos, reference("message", pos), "cstring")]),
        ffi_call("exit", pos, [@tree.node(Tk::CALL, pos, [reference("I32", pos), @tree.node(Tk::POSITIONALARGS, pos, [@tree.node(Tk::SEQ, pos, [@tree.int(1, pos)])]), none, none])]),
      ]
      members = [
        plain_fun("fail", params([{"message", string}], pos), fail_body, pos),
        plain_fun("keep", params([{"value", @tree.nominal("Any", pos, cap: Tk::VAL)}], pos), [reference("None", pos)], pos),
        absurd_fun(pos),
      ]
      CHECKED.each_value { |name, method| members << checked_fun(name, method, pos) }
      members << checked_fun("neg", "subc", pos)
      members << conversion_fun("convert", "Integer", pos)
      members << conversion_fun("convert_float", "FloatingPoint", pos)
      @tree.add(@tree.node(Tk::PRIMITIVE, pos, [id(Contracts::SUPPORT, pos), none, none, none, @tree.node(Tk::MEMBERS, pos, members), none, none], scope: true))
      @tree.use_ffi(ffi_decl("exit", nominal("None", pos), pos, params([{"status", nominal("I32", pos)}], pos)))
      @tree.use_ffi(ffi_decl("pony_os_stderr", @tree.nominal("Pointer", pos, [nominal("U8", pos)]), pos, none))
      @tree.use_ffi(ffi_decl("fprintf", nominal("I32", pos), pos, params([{"stream", bytes.call}, {"fmt", bytes.call}], pos, variadic: true)))
    end

    # `fun name[_SpkT: Integer[_SpkT] val](a: _SpkT, b: _SpkT, at: String): _SpkT`, which returns
    # `a.method(b)` and calls `fail` with `at` when it overflows; `div` and
    # `rem` first fail on a zero `b`. `neg` takes no `b` and returns
    # `(a - a).subc(a)`. Zero is `b - b`, as a literal cannot be a `_SpkT`.
    private def checked_fun(name : String, method : String, pos : {Int32, Int32}) : Node
      t = -> { nominal("_SpkT", pos) }
      ref = ->(local : String) { reference(local, pos) }
      constraint = @tree.nominal("Integer", pos, [t.call], Tk::VAL)
      type_params = @tree.node(Tk::TYPEPARAMS, pos, [@tree.node(Tk::TYPEPARAM, pos, [id("_SpkT", pos), constraint, none])])
      unary = name == "neg"
      list = [{"a", t.call}]
      list << {"b", t.call} unless unary
      list << {"at", nominal("String", pos)}
      fail = ->(message : String) do
        text = @tree.node(Tk::PLUS, pos, [ref.call("at"), @tree.named(Tk::STRING, ": #{message}", pos), none])
        call = @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [reference(Contracts::SUPPORT, pos), id("fail", pos)]), @tree.node(Tk::POSITIONALARGS, pos, [@tree.node(Tk::SEQ, pos, [text])]), none, none])
        @tree.node(Tk::SEQ, pos, [call], scope: true)
      end
      when_ = ->(cond : Node, message : String) { @tree.node(Tk::IF, pos, [@tree.node(Tk::SEQ, pos, [cond]), fail.call(message), none], scope: true) }
      body = [] of Node
      if name == "div" || name == "rem"
        zero = @tree.node(Tk::SEQ, pos, [@tree.node(Tk::MINUS, pos, [ref.call("b"), ref.call("b"), none])])
        body << when_.call(@tree.node(Tk::EQ, pos, [ref.call("b"), zero, none]), "division by zero")
      end
      recv = unary ? @tree.node(Tk::SEQ, pos, [@tree.node(Tk::MINUS, pos, [ref.call("a"), ref.call("a"), none])]) : ref.call("a")
      operand = @tree.node(Tk::SEQ, pos, [ref.call(unary ? "a" : "b")])
      call = @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [recv, id(method, pos)]), @tree.node(Tk::POSITIONALARGS, pos, [operand]), none, none])
      body << @tree.node(Tk::ASSIGN, pos, [@tree.node(Tk::LET, pos, [id("c", pos), none]), call])
      body << when_.call(@tree.node(Tk::DOT, pos, [ref.call("c"), id("_2", pos)]), "arithmetic overflow")
      body << @tree.node(Tk::DOT, pos, [ref.call("c"), id("_1", pos)])
      @tree.node(Tk::FUN, pos, [none, id(name, pos), type_params, params(list, pos), t.call, none, none, @tree.node(Tk::SEQ, pos, body), none], scope: true)
    end

    # `fun convert[_SpkS: (Integer[_SpkS] val & Number), _SpkD: (Integer[_SpkD] val & Number)](x: _SpkS, at: String): _SpkD`,
    # which returns `_SpkD.from[_SpkS](x)` and calls `fail` with `at` unless turning
    # it back gives `x` with its sign. `convert_float`, from a
    # `FloatingPoint`, fails unless turning it back gives `x.trunc()`, and
    # on NaN.
    private def conversion_fun(name : String, source : String, pos : {Int32, Int32}) : Node
      ref = ->(local : String) { reference(local, pos) }
      paren = ->(node : Node) { @tree.node(Tk::SEQ, pos, [node]) }
      bound = ->(param : String, kind : String) do
        constraint = @tree.node(Tk::ISECTTYPE, pos, [@tree.nominal(kind, pos, [nominal(param, pos)], Tk::VAL), nominal("Number", pos)])
        @tree.node(Tk::TYPEPARAM, pos, [id(param, pos), constraint, none])
      end
      from = ->(to : String, of : String, value : Node) do
        method = @tree.node(Tk::QUALIFY, pos, [@tree.node(Tk::DOT, pos, [ref.call(to), id("from", pos)]), @tree.node(Tk::TYPEARGS, pos, [nominal(of, pos)])])
        @tree.node(Tk::CALL, pos, [method, @tree.node(Tk::POSITIONALARGS, pos, [@tree.node(Tk::SEQ, pos, [value])]), none, none])
      end
      binary = ->(kind : Tk, left : Node, right : Node) { @tree.node(kind, pos, [left, right, none]) }
      negative = ->(local : String) { binary.call(Tk::LT, ref.call(local), paren.call(binary.call(Tk::MINUS, ref.call(local), ref.call(local)))) }
      type_params = @tree.node(Tk::TYPEPARAMS, pos, [bound.call("_SpkS", source), bound.call("_SpkD", "Integer")])
      cond = if name == "convert"
               binary.call(Tk::OR, paren.call(binary.call(Tk::NE, from.call("_SpkS", "_SpkD", ref.call("r")), ref.call("x"))), paren.call(binary.call(Tk::NE, paren.call(negative.call("x")), paren.call(negative.call("r")))))
             else
               nan = @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [ref.call("x"), id("nan", pos)]), none, none, none])
               trunc = @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [ref.call("x"), id("trunc", pos)]), none, none, none])
               binary.call(Tk::OR, nan, paren.call(binary.call(Tk::NE, from.call("_SpkS", "_SpkD", ref.call("r")), trunc)))
             end
      text = @tree.node(Tk::PLUS, pos, [ref.call("at"), @tree.named(Tk::STRING, ": arithmetic overflow", pos), none])
      fail = @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [reference(Contracts::SUPPORT, pos), id("fail", pos)]), @tree.node(Tk::POSITIONALARGS, pos, [@tree.node(Tk::SEQ, pos, [text])]), none, none])
      body = [
        @tree.node(Tk::ASSIGN, pos, [@tree.node(Tk::LET, pos, [id("r", pos), none]), from.call("_SpkD", "_SpkS", ref.call("x"))]),
        @tree.node(Tk::IF, pos, [@tree.node(Tk::SEQ, pos, [cond]), @tree.node(Tk::SEQ, pos, [fail], scope: true), none], scope: true),
        ref.call("r"),
      ]
      list = params([{"x", nominal("_SpkS", pos)}, {"at", nominal("String", pos)}], pos)
      @tree.node(Tk::FUN, pos, [none, id(name, pos), type_params, list, nominal("_SpkD", pos), none, none, @tree.node(Tk::SEQ, pos, body), none], scope: true)
    end

    # `_SpkContract.name[type](args…, "file:line:col")`, for a checked
    # operator at `e`.
    private def checked_call(name : String, type : TypeNode, args : Array(Node), e : Expr) : Node
      pos = at(e)
      contract_support(pos)
      method = @tree.node(Tk::DOT, pos, [reference(Contracts::SUPPORT, pos), id(name, pos)])
      callee = @tree.node(Tk::QUALIFY, pos, [method, @tree.node(Tk::TYPEARGS, pos, [type(type)])])
      args += [@tree.named(Tk::STRING, "#{File.basename(@file)}:#{e.line}:#{e.col}", pos)]
      @tree.node(Tk::CALL, pos, [callee, @tree.node(Tk::POSITIONALARGS, pos, args.map { |arg| @tree.node(Tk::SEQ, pos, [arg]) }), none, none])
    end

    # `left op right`, through a `_SpkContract` helper when `checked` gives
    # the integer type.
    # `x.to_u8`, `x` of type `from`: a checked `_SpkContract.convert` to an
    # integer, or Pony's `f64()` or `f32()` to a float.
    private def conversion(c : Call, recv : Expr, from : TypeNode) : Node
      target = Rules::CONVERSIONS[c.name]
      name_at = {c.name_line, c.name_col}
      if target.starts_with?('F') || dropped?(c, c.name, !recv.is_a?(IntLit))
        return @tree.node(Tk::CALL, name_at, [@tree.node(Tk::DOT, name_at, [receiver(recv), id(target.downcase, name_at)]), none, none, none])
      end
      helper = from.is_a?(NamedType) && from.name.starts_with?('F') ? "convert_float" : "convert"
      pos = at(c)
      contract_support(pos)
      method = @tree.node(Tk::DOT, pos, [reference(Contracts::SUPPORT, pos), id(helper, pos)])
      callee = @tree.node(Tk::QUALIFY, pos, [method, @tree.node(Tk::TYPEARGS, pos, [type(from), nominal(target, pos)])])
      args = [expr(recv), @tree.named(Tk::STRING, "#{File.basename(@file)}:#{c.line}:#{c.col}", pos)]
      @tree.node(Tk::CALL, pos, [callee, @tree.node(Tk::POSITIONALARGS, pos, args.map { |arg| @tree.node(Tk::SEQ, pos, [arg]) }), none, none])
    end

    # Whether the check of `op` at `e` is left out; `possible` is false
    # where the plain operation would not compile alike.
    private def dropped?(e : Expr, op : String, possible : Bool) : Bool
      drops = @drops || return false
      drops.drop?(@file, e, op, possible)
    end

    # An op-assignment's probe, if it has one, holds the operation.
    private def arithmetic(op : String, kind : Tk, checked : TypeNode?, left : Node, right : Node, e : Expr) : Node
      if checked && (helper = CHECKED[op]?) && !dropped?(e, op, !(e.is_a?(Binary) && e.left.is_a?(IntLit) && e.right.is_a?(IntLit)))
        return checked_call(helper[0], checked, [left, right], e)
      end
      plain = @tree.node(kind, at(e), [left, right, none])
      pos = e.is_a?(OpAssign) ? @narrowing[e.object_id]? : nil
      pos ? @tree.node(Tk::SEQ, pos, [plain]) : plain
    end

    private def absurd_fun(pos : {Int32, Int32}) : Node
      t = -> { nominal("_SpkT", pos) }
      type_params = @tree.node(Tk::TYPEPARAMS, pos, [@tree.node(Tk::TYPEPARAM, pos, [id("_SpkT", pos), none, none])])
      fail = fail_call("unreachable code was reached", pos)
      body = [fail, absurd_call(t.call, pos)]
      @tree.node(Tk::FUN, pos, [none, id("absurd", pos), type_params, none, @tree.nominal("_SpkT", pos, [] of Node, nil, Tk::EPHEMERAL), none, none, @tree.node(Tk::SEQ, pos, body), none], scope: true)
    end

    # `_SpkContract.absurd[type]()`.
    private def absurd_call(type : Node, pos : {Int32, Int32}) : Node
      method = @tree.node(Tk::DOT, pos, [reference(Contracts::SUPPORT, pos), id("absurd", pos)])
      @tree.node(Tk::CALL, pos, [@tree.node(Tk::QUALIFY, pos, [method, @tree.node(Tk::TYPEARGS, pos, [type])]), none, none, none])
    end

    # A value the `Inliner` made, or a written `unreachable`: the program
    # stops, naming the place; then control leaves the method, so that the
    # expression has no type and fits where any is wanted. A constructor
    # may leave only when its fields are set, so they are. The last
    # statement of a method cannot be a `return`, and gives a value instead.
    private def unreachable(e : Unreachable) : Node
      pos = at(e)
      if made = e.type
        contract_support(pos)
        return absurd_call(type(made), pos)
      end
      body = @body || raise ParseError.new("`unreachable` belongs in a method's body", e.line, e.col)
      contract_support(pos)
      returned = body.returns.try { |type| absurd_call(type(type), pos) }
      steps = [fail_call("#{File.basename(@file)}:#{e.line}:#{e.col}: unreachable code was reached", pos)]
      body.unset.each { |field| steps << @tree.node(Tk::ASSIGN, pos, [reference(ivar(field.name), pos), absurd_call(type(field.type || unsupported(field, "a field without a type")), pos)]) }
      if body.last == e.object_id
        steps << returned if returned
      else
        steps << @tree.node(Tk::RETURN, pos, [returned ? @tree.node(Tk::SEQ, pos, [returned]) : none])
      end
      @tree.node(Tk::SEQ, pos, steps)
    end

    # What `unreachable` needs to know of the method or lambda it is in: the
    # type it returns, if any, the fields its constructor must set, and its
    # last statement.
    private record Body, returns : TypeNode?, unset : Array(Field), last : UInt64?

    # Runs the block, which lowers the body `stmts`.
    private def in_body(stmts : Array(Expr), returns : TypeNode?, unset : Array(Field) = [] of Field, &)
      outer = @body
      last = stmts.last?
      while last.is_a?(Paren)
        last = last.expr
      end
      @body = Body.new(returns, unset, last.try(&.object_id))
      yield
    ensure
      @body = outer
    end

    @body : Body? = nil
    @unset = [] of Field

    # `_SpkContract.fail(message)`.
    private def fail_call(message : String, pos : {Int32, Int32}) : Node
      @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [reference(Contracts::SUPPORT, pos), id("fail", pos)]), @tree.node(Tk::POSITIONALARGS, pos, [@tree.node(Tk::SEQ, pos, [@tree.named(Tk::STRING, message, pos)])]), none, none])
    end

    private def run_once(e : RunOnce) : Node
      else_ = e.value.try { |type| @tree.node(Tk::SEQ, at(e), [unreachable(Unreachable.new(e.line, e.col, type))], scope: true) } || none
      @tree.node(Tk::REPEAT, at(e), [seq(e, e.body, !e.value.nil?), @tree.node(Tk::SEQ, at(e), [@tree.node(Tk::TRUE, at(e))], scope: true), else_], scope: true)
    end

    private def plain_fun(name : String, params : Node, body : Array(Node), pos : {Int32, Int32}) : Node
      @tree.node(Tk::FUN, pos, [none, id(name, pos), none, params, none, none, none, @tree.node(Tk::SEQ, pos, body), none], scope: true)
    end

    private def params(list : Array({String, Node}), pos : {Int32, Int32}, variadic : Bool = false) : Node
      nodes = list.map { |name, type| @tree.node(Tk::PARAM, pos, [id(name, pos), type, none]) }
      nodes << @tree.node(Tk::ELLIPSIS, pos) if variadic
      @tree.node(Tk::PARAMS, pos, nodes)
    end

    private def ffi_decl(name : String, ret : Node, pos : {Int32, Int32}, params : Node) : Node
      @tree.node(Tk::FFIDECL, pos, [id(name, pos), @tree.node(Tk::TYPEARGS, pos, [ret]), params, none, none], scope: true)
    end

    private def ffi_call(name : String, pos : {Int32, Int32}, args : Array(Node) = [] of Node) : Node
      positional = args.empty? ? none : @tree.node(Tk::POSITIONALARGS, pos, args.map { |arg| @tree.node(Tk::SEQ, pos, [arg]) })
      @tree.node(Tk::FFICALL, pos, [id(name, pos), none, positional, none, none])
    end

    private def method_call_at(pos : {Int32, Int32}, recv : Node, name : String) : Node
      @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [recv, id(name, pos)]), none, none, none])
    end

    private def unsupported(node : ::Sparkle::Node, what : String) : NoReturn
      raise ParseError.new("the AST path does not lower #{what} yet", node.line, node.col)
    end

    private def at(node : ::Sparkle::Node) : {Int32, Int32}
      {node.line, node.col}
    end

    private def none : Node
      @tree.none
    end

    private def id(name : String, at : {Int32, Int32}) : Node
      @tree.named(Tk::ID, name, at)
    end

    # One primitive per member, then the type alias that unions them.
    private def enum_decl(d : EnumDecl) : Array(Node)
      nodes = d.members.map { |member| enum_member(d, member) }
      pos = at(d)
      union = d.members.map { |member| nominal("#{d.name}#{member.name}", pos) }.reduce { |left, right| @tree.node(Tk::UNIONTYPE, pos, [left, right]) }
      nodes << type_alias(d.name, union, pos)
    end

    # `type name is aliased`.
    private def type_alias(name : String, aliased : Node, pos : {Int32, Int32}) : Node
      @tree.node(Tk::TYPE, pos, [id(name, pos), none, none, @tree.node(Tk::PROVIDES, pos, [aliased]), @tree.node(Tk::MEMBERS, pos), none, none], scope: true)
    end

    private def enum_member(d : EnumDecl, member : EnumMember) : Node
      pos = at(member)
      text = @tree.node(Tk::CALL, pos, [@tree.node(Tk::DOT, pos, [@tree.named(Tk::STRING, member.name, pos), id("clone", pos)]), none, none, none])
      methods = [
        enum_fun("value", nominal("I32", pos), enum_value(member.value, pos), pos),
        enum_fun("string", @tree.nominal("String", pos, Array(Node).new, Tk::ISO, Tk::EPHEMERAL), text, pos),
        enum_comparison("eq", d, false, pos),
        enum_comparison("ne", d, true, pos),
      ]
      methods.concat(d.members.map { |other| enum_predicate(other, other == member, pos) })
      @tree.node(Tk::PRIMITIVE, pos, [id("#{d.name}#{member.name}", pos), none, none, none, @tree.node(Tk::MEMBERS, pos, methods), none, none], scope: true)
    end

    private def enum_value(value : Int, pos : {Int32, Int32}) : Node
      return @tree.int(value.to_u64, pos) unless value < 0
      @tree.node(Tk::UNARY_MINUS, pos, [@tree.int((-value.to_i64).to_u64, pos)])
    end

    # `fun eq(that: E): Bool => that is this`, or its negation.
    private def enum_comparison(name : String, d : EnumDecl, negated : Bool, pos : {Int32, Int32}) : Node
      same = @tree.node(Tk::IS, pos, [reference("that", pos), @tree.node(Tk::THIS, pos)])
      body = negated ? @tree.node(Tk::NOT, pos, [@tree.node(Tk::SEQ, pos, [same])]) : same
      params = @tree.node(Tk::PARAMS, pos, [@tree.node(Tk::PARAM, pos, [id("that", pos), nominal(d.name, pos), none])])
      enum_fun(name, nominal("Bool", pos), body, pos, params)
    end

    # `fun is_red(): Bool => true`, or `false` for another member.
    private def enum_predicate(member : EnumMember, same : Bool, pos : {Int32, Int32}) : Node
      name = Rules.pony_method_name(Rules.predicate(member.name), false)
      enum_fun(name, nominal("Bool", pos), @tree.node(same ? Tk::TRUE : Tk::FALSE, pos), pos)
    end

    private def enum_fun(name : String, ret : Node, body : Node, pos : {Int32, Int32}, params : Node = none) : Node
      @tree.node(Tk::FUN, pos, [none, id(name, pos), none, params, ret, none, none, @tree.node(Tk::SEQ, pos, [body]), none], scope: true)
    end

    # The primitive that holds a type's constants, one method each.
    private def constants(d : TypeDecl) : Node
      members = d.constants.map do |constant|
        pos = at(constant)
        literal = nominal(constant_type(constant), pos)
        ret = constant.type.try { |declared| type(declared) } || literal
        @tree.node(Tk::FUN, pos, [none, id(Rules.constant_method(constant.name), pos), none, none, ret, none, none, @tree.node(Tk::SEQ, pos, [expr(constant.value)]), none], scope: true)
      end
      @tree.node(Tk::PRIMITIVE, at(d), [id(Rules.constant_holder(d.name), at(d)), none, none, none, @tree.node(Tk::MEMBERS, at(d), members), none, none], scope: true)
    end

    # The type of a constant's literal, as a first assignment would have it.
    private def constant_type(c : Constant) : String
      value = c.value
      value = value.operand if value.is_a?(Unary) && value.op == "-"
      suffix = value.is_a?(IntLit) || value.is_a?(FloatLit) ? value.suffix : nil
      return suffix if suffix
      case value
      when IntLit   then "I32"
      when FloatLit then "F64"
      when StrLit   then "String"
      when BoolLit  then "Bool"
      else               raise ParseError.new("a constant's value must be a literal for now: `#{c.name} = 3`, `#{c.name} = 2.5` or `#{c.name} = \"text\"`", c.line, c.col)
      end
    end

    # A read of constant `name` of type `owner`.
    private def constant_read(owner : String, name : String, pos : {Int32, Int32}) : Node
      callee = @tree.node(Tk::DOT, pos, [reference(Rules.constant_holder(owner), pos), id(Rules.constant_method(name), pos)])
      @tree.node(Tk::CALL, pos, [callee, none, none, none])
    end

    private def entity(d : TypeDecl) : Node
      @own_type = d.name
      @own_constants = d.constants.map(&.name).to_set
      @ivars = d.fields.map(&.name).to_set
      @unset = d.fields.reject(&.init)
      @method_names = d.methods.map { |method| Rules.pony_method_name(method.name, method.self_recv) }.to_set
      members = d.fields.map { |field| field(field) }
      members << implicit_constructor(d) if Rules.implicit_constructor?(d)
      members.concat(d.methods.map { |method| method(method) })
      tparams = d.tparams.empty? ? none : @tree.node(Tk::TYPEPARAMS, at(d), d.tparams.map { |tparam| type_param(tparam) })
      provides = d.includes.empty? ? none : @tree.node(Tk::PROVIDES, at(d), [d.includes.map { |trait| type(trait) }.reduce { |left, right| @tree.node(Tk::ISECTTYPE, at(d), [left, right]) }])
      cap = d.cap
      cap_node = cap ? @tree.node(capability(d, cap), at(d)) : none
      @tree.node(ENTITIES[d.kind], at(d), [
        id(d.name, at(d)), tparams, cap_node, provides, @tree.node(Tk::MEMBERS, at(d), members), none, none,
      ], scope: true)
    end

    # A constraint written as a bare capability is `Any` with that capability.
    private def type_param(p : TypeParam) : Node
      constraint = p.constraint
      bound = case constraint
              when nil     then none
              when CapType then @tree.nominal("Any", at(constraint), [] of Node, capability(constraint, constraint.cap))
              else              type(constraint)
              end
      @tree.node(Tk::TYPEPARAM, at(p), [id(p.name, at(p)), bound, none])
    end

    private def capability(at : ::Sparkle::Node, cap : String) : Tk
      GENERIC_CAP_TOKENS[cap]? || (CAPABILITIES.includes?(cap) ? Tk.parse?(cap.upcase) : nil) || unsupported(at, "this capability")
    end

    # A parameter, binding or local; primed when it equals a method name of
    # the enclosing type, because Pony forbids that overlap.
    private def local(name : String) : String
      n = Rules.pony_ident(name)
      @method_names.includes?(n) ? "#{n}'" : n
    end

    # A field's Pony name, `_name`; primed when it equals a method name of
    # the enclosing type, as a Pony trait's `_listener()` beside `@listener`.
    private def ivar(name : String) : String
      n = "_#{name}"
      @method_names.includes?(n) ? "#{n}'" : n
    end

    private def field(f : Field) : Node
      @scope = Set(String).new
      type = f.type || unsupported(f, "a field without a type")
      init = f.init
      @tree.node(Tk::FVAR, at(f), [id(ivar(f.name), at(f)), type(type), init ? expr(init) : none, none])
    end

    private def implicit_constructor(d : TypeDecl) : Node
      constructor(d, id("create", at(d)), none, [reference("None", at(d))])
    end

    private def constructor(at : ::Sparkle::Node, name : Node, params : Node, body : Array(Node)) : Node
      @tree.node(Tk::NEW, at(at), [none, name, none, params, none, none, none, @tree.node(Tk::SEQ, at(at), body), none], scope: true)
    end

    private def method(m : Method) : Node
      constructor = m.self_recv
      raise ParseError.new(Rules::CONSTRUCTOR_RETURN, m.name_line, m.name_col) if constructor && m.ret
      kind = m.kind == "be" ? Tk::BE : (constructor ? Tk::NEW : Tk::FUN)
      cap = m.cap
      cap ||= "ref" if !constructor && m.kind != "be" && Rules.mutating_name?(m.name)
      cap_node = cap ? @tree.node(capability(m, cap), at(m)) : @tree.node(Tk::NONE, at(m))
      name_at = {m.name_line, m.name_col}
      @scope = Set(String).new
      params = m.params.map do |param|
        type = param.type || unsupported(param, "a parameter without a type")
        default = param.default
        @tree.node(Tk::PARAM, at(param), [id(local(param.name), at(param)), type(type), default ? @tree.node(Tk::SEQ, at(default), [expr(default)], scope: true) : none])
      end
      @scope = m.params.map(&.name).to_set
      ret = m.ret
      returns_value = !constructor && m.kind != "be" && !(ret.nil? || PonyType.to_pony(ret) == "None")
      body = method_body(m, returns_value)
      partial = m.name.ends_with?('!') || m.name == "[]!"
      @tree.node(kind, at(m), [
        cap_node, id(Rules.pony_method_name(m.name, constructor), name_at), none,
        params.empty? ? none : @tree.node(Tk::PARAMS, at(m), params),
        ret ? type(ret) : none, none, partial ? @tree.node(Tk::QUESTION, at(m)) : none, body, none,
      ], scope: true)
    end

    private def method_body(m : Method, returns_value : Bool) : Node
      stmts = m.body || return none
      in_body(stmts, returns_value ? m.ret : nil, m.self_recv ? @unset : [] of Field) { seq(m, stmts, returns_value, scope: false) }
    end

    # A type: named, with its type arguments, capability and ephemeral
    # marker; a union, intersection or tuple; a viewpoint (`this->A`); a
    # `Proc`; or a capability alone, which stands for `Any` with it.
    private def type(t : TypeNode) : Node
      case t
      when NamedType then named_type(t)
      when UnionType then pairs(t, t.types, Tk::UNIONTYPE)
      when IsectType then pairs(t, t.types, Tk::ISECTTYPE)
      when TupleType then @tree.node(Tk::TUPLETYPE, at(t), t.types.map { |member| type(member) })
      when ArrowType then @tree.node(Tk::ARROW, at(t), [viewpoint(t.left), type(t.right)])
      when ProcType  then proc_type(t)
      when CapType   then @tree.nominal("Any", at(t), [] of Node, capability(t, t.cap))
      else                unsupported(t, "this type")
      end
    end

    private def named_type(t : NamedType) : Node
      cap = t.cap
      name = PonyType::TO_PONY[t.name]? || t.name
      @collections = true if PonyType::COLLECTIONS.includes?(name)
      @tree.nominal(name, at(t), t.args.map { |arg| type(arg) }, cap && capability(t, cap), ephemeral(t.eph))
    end

    private def ephemeral(eph : String?) : Tk?
      case eph
      when "^" then Tk::EPHEMERAL
      when "!" then Tk::ALIASED
      end
    end

    # `A | B | C` nests as `(A | B) | C`, as ponyc's parser builds it.
    private def pairs(t : TypeNode, types : Array(TypeNode), kind : Tk) : Node
      types.map { |member| type(member) }.reduce { |left, right| @tree.node(kind, at(t), [left, right]) }
    end

    # The left of `->`: `this`, or a capability such as `box`.
    private def viewpoint(left : TypeNode) : Node
      return @tree.node(Tk::THISTYPE, at(left)) if left.is_a?(NamedType) && left.name == "this" && left.args.empty?
      return @tree.node(capability(left, left.cap), at(left)) if left.is_a?(CapType)
      type(left)
    end

    # `Proc(A, B)` is `{(A): B}`; a `Nil` return type is left out.
    private def proc_type(t : ProcType) : Node
      ret = t.ret
      ret_node = ret.nil? || (ret.is_a?(NamedType) && ret.name == "Nil" && ret.args.empty?) ? none : type(ret)
      params = t.params.empty? ? none : @tree.node(Tk::PARAMS, at(t), t.params.map { |param| type(param) })
      cap = t.cap
      eph = ephemeral(t.eph)
      @tree.node(Tk::LAMBDATYPE, at(t), [
        none, none, none, params, ret_node,
        t.partial ? @tree.node(Tk::QUESTION, at(t)) : none,
        cap ? @tree.node(capability(t, cap), at(t)) : none,
        eph ? @tree.node(eph, at(t)) : none,
      ])
    end

    private def nominal(name : String, at : {Int32, Int32}) : Node
      @tree.nominal(name, at)
    end

    private def reference(name : String, at : {Int32, Int32}) : Node
      @tree.node(Tk::REFERENCE, at, [id(name, at)])
    end

    # A statement, or the value of the method when `value` is set.
    private def statement(e : Expr, value : Bool) : Node
      case e
      when Assign   then assign(e, value)
      when OpAssign then op_assign(e, value)
      when If       then if_(e, value)
      when Case     then case_(e, value)
      when Begin    then begin_(e, value)
      else               expr(e)
      end
    end

    # Names declared inside the block are forgotten after it.
    private def scoped(names : Array(String) = [] of String, &)
      saved = @scope.dup
      @scope.concat(names)
      result = yield
      @scope = saved
      result
    end

    # A `seq` of `stmts`, `None` when empty; the last is the value when `value` is set.
    private def seq(at : ::Sparkle::Node, stmts : Array(Expr), value : Bool, names : Array(String) = [] of String, scope : Bool = true) : Node
      ends = value && stmts.last?.is_a?(Checkpoint)
      stmts = stmts.flat_map { |stmt| stmt.is_a?(Checkpoint) ? stmt.checks : [stmt] }
      children = scoped(names) { stmts.map_with_index { |stmt, i| statement(stmt, value && i == stmts.size - 1) } }
      children << reference("None", at(at)) if ends
      children << reference("None", at(at)) if children.empty?
      @tree.node(Tk::SEQ, at(at), children, scope: scope)
    end

    private def single(e : Expr) : Node
      @tree.node(Tk::SEQ, at(e), [expr(e)])
    end

    # `(not (cond))`.
    private def negated(e : Expr) : Node
      @tree.node(Tk::SEQ, at(e), [@tree.node(Tk::NOT, at(e), [single(e)])])
    end

    # An `elsif` is an `if` in the else slot; `unless` negates the condition.
    private def if_(e : If, value : Bool) : Node
      cond = e.negate ? negated(e.cond) : single(e.cond)
      @tree.node(Tk::IF, at(e), [cond, seq(e, e.then_, value), else_branch(e, value)], scope: true)
    end

    private def else_branch(e : If, value : Bool) : Node
      stmts = e.else_
      return none unless stmts
      nxt = stmts.first
      stmts.size == 1 && nxt.is_a?(If) && nxt.is_elsif ? if_(nxt, value) : seq(e, stmts, value)
    end

    private def ternary(e : Ternary) : Node
      cond = without_literal_default { single(e.cond) }
      @tree.node(Tk::IF, at(e), [cond, seq(e, [e.then_], true), seq(e, [e.else_], true)], scope: true)
    end

    private def begin_(e : Begin, value : Bool) : Node
      rescue_body = e.rescue_body
      ensure_body = e.ensure_body
      kind = value && rescue_body.nil? && !Rules.can_fail?(e.body) ? Tk::TRY_NO_CHECK : Tk::TRY
      @tree.node(kind, at(e), [
        seq(e, e.body, value),
        rescue_body ? seq(e, rescue_body, value) : unhandled(e, value),
        ensure_body ? seq(e, ensure_body, false) : none,
      ])
    end

    # What follows a failure in a `begin` with no `rescue`: the failure goes
    # on, after `ensure`. A body that cannot fail needs only an `else` that
    # adds nothing to the type of its value.
    private def unhandled(e : Begin, value : Bool) : Node
      if Rules.can_fail?(e.body)
        @tree.node(Tk::SEQ, at(e), [@tree.node(Tk::ERROR, at(e), [none])], scope: true)
      elsif value
        @tree.node(Tk::SEQ, at(e), [unreachable(Unreachable.new(e.line, e.col))], scope: true)
      else
        none
      end
    end

    private def while_(e : While) : Node
      outer = @loop_condition
      @loop_condition = true
      cond = e.inverted ? negated(e.cond) : single(e.cond)
      @loop_condition = outer
      @tree.node(Tk::WHILE, at(e), [checked_condition(e, e.checks, cond), seq(e, e.body, false), none], scope: true)
    end

    # A loop's condition after the checks of its `maintains`, which run
    # each time it is tested.
    private def checked_condition(at : ::Sparkle::Node, checks : Array(Expr), cond : Node) : Node
      return cond if checks.empty?
      @tree.node(Tk::SEQ, at(at), checks.map { |check| statement(check, false) } + [cond])
    end

    # `while true do ... end`.
    private def endless(c : Call, block : Lambda) : Node
      cond = @tree.node(Tk::SEQ, at(c), [@tree.node(Tk::TRUE, at(c))])
      @tree.node(Tk::WHILE, at(c), [checked_condition(c, block.checks, cond), seq(c, block.body, false), none], scope: true)
    end

    private def case_(e : Case, value : Bool) : Node
      subject = e.subject
      cases = e.whens.flat_map { |branch| when_(branch, value) }
      other = e.else_
      match = @tree.node(Tk::MATCH, at(e), [
        single(subject),
        @tree.node(Tk::CASES, at(e), cases, scope: true),
        other ? seq(e, other, value) : none,
      ], scope: true)
      @tree.annotate(match, "exhaustive", at(e)) if e.exhaustive
      match
    end

    # One `case` per pattern; only the last has the body, as `| 1 | 2 =>` has.
    private def when_(branch : When, value : Bool) : Array(Node)
      scoped do
        branch = tuple_capture(branch)
        patterns = branch.patterns.map { |pattern| pattern(pattern) }
        guard = branch.guard.try { |cond| single(cond) } || none
        body = seq(branch, branch.body, value, scope: false)
        patterns.map_with_index { |pattern, i| @tree.node(Tk::CASE, at(branch), [pattern, i == patterns.size - 1 ? guard : none, i == patterns.size - 1 ? body : none], scope: true) }
      end
    end

    # A branch whose one pattern binds a tuple, `v : {A, B}`, which Pony
    # cannot capture whole: the pattern captures the parts, and the body
    # first puts them back together as `v`.
    private def tuple_capture(branch : When) : When
      only = branch.patterns.size == 1 ? branch.patterns[0] : nil
      return branch unless only.is_a?(TypePattern) && (tuple = only.type).is_a?(TupleType)
      parts = tuple.types.map_with_index { |type, i| TypePattern.new(only.line, only.col, "#{only.name}_spk_#{i + 1}", type).as(Expr) }
      joined = TupleLit.new(only.line, only.col, parts.map { |part| Ident.new(part.line, part.col, part.as(TypePattern).name).as(Expr) })
      body = [Assign.new(only.line, only.col, Ident.new(only.line, only.col, only.name), joined, nil).as(Expr)] + branch.body
      When.new(branch.line, branch.col, [TuplePattern.new(only.line, only.col, parts).as(Expr)], body, branch.guard)
    end

    private def pattern(e : Expr) : Node
      case e
      when TuplePattern     then @tree.node(Tk::TUPLE, at(e), e.items.map { |item| @tree.node(Tk::SEQ, at(item), [pattern(item)]) })
      when TypePattern      then type_pattern(e)
      when EnumRef          then @tree.node(Tk::LET, at(e), [id("_", at(e)), nominal("#{e.enum_name}#{e.member}", at(e))])
      when PredicatePattern then @tree.node(Tk::LET, at(e), [id("_", at(e)), nominal(Rules.resolve_predicate(e, @predicates), at(e))])
      when Ident            then reference(e.name == "_" ? "_" : local(e.name), at(e))
      else                       expr(e)
      end
    end

    # `let name: Type`, which binds `name` in the branch.
    private def type_pattern(e : TypePattern) : Node
      @scope << e.name
      @tree.node(Tk::LET, at(e), [id(local(e.name), at(e)), type(e.type)])
    end

    private def unparen(e : Expr) : Expr
      e.is_a?(Paren) ? unparen(e.expr) : e
    end

    private def tuple(at : ::Sparkle::Node, items : Array(Expr)) : Node
      return single(items.first) if items.size == 1
      @tree.node(Tk::TUPLE, at(at), items.map { |item| single(item) })
    end

    private def binary(e : Binary) : Node
      return push(e) if e.op == "<<"
      if kind = LOGICAL[e.op]?
        return @tree.node(kind, at(e), [operand(e.left), operand(e.right), none])
      end
      kind = BINARY[e.op]? || unsupported(e, "this operator")
      identity = kind == Tk::IS || kind == Tk::ISNT
      if checked = e.checked
        return arithmetic(e.op, kind, checked, operand(e.left), operand(e.right), e)
      end
      ordered(e.left, [e.right], operand(e.left)) do |left|
        @tree.node(kind, at(e), identity ? [left, operand(e.right)] : [left, operand(e.right), none])
      end
    end

    private def keyword(e : NilLit | BoolLit) : Node
      e.is_a?(BoolLit) ? @tree.node(e.value ? Tk::TRUE : Tk::FALSE, at(e)) : reference("None", at(e))
    end

    private def operation(e : Binary | Unary | Consume) : Node
      case e
      when Binary then binary(e)
      when Unary  then unary(e)
      else             @tree.node(Tk::CONSUME, at(e), [none, expr(e.expr)])
      end
    end

    private def unary(e : Unary) : Node
      if (checked = e.checked) && e.op == "-" && !dropped?(e, "neg", !e.operand.is_a?(IntLit))
        return checked_call("neg", checked, [operand(e.operand)], e)
      end
      kind = case e.op
             when "!" then Tk::NOT
             when "-" then Tk::UNARY_MINUS
             else          unsupported(e, "this operator")
             end
      @tree.node(kind, at(e), [operand(e.operand)])
    end

    private def push(e : Binary) : Node
      name_at = at(e)
      ordered(e.left, [e.right], expr(e.left)) do |left|
        callee = @tree.node(Tk::DOT, name_at, [left, id("push", name_at)])
        args = @tree.node(Tk::POSITIONALARGS, name_at, [@tree.node(Tk::SEQ, at(e.right), [expr(e.right)])])
        @tree.node(Tk::CALL, name_at, [callee, args, none, none])
      end
    end

    # `a...b` or `a..b` in `USize`, empty when `b` is below `a`: Pony's `Range`
    # would count down, and one with a step of 0 is empty. Each bound is
    # computed once, unless they are known to be in order.
    private def range(e : RangeLit) : Node
      pos = at(e)
      return range(pos, expr(e.from), expr(e.to), e.exclusive) if in_order?(e)
      names = {e.from, e.to}.map do |bound|
        @bound += 1
        {"spk_r#{@bound}", bound}
      end
      binds = names.map do |name, bound|
        place = @tree.node(Tk::LET, pos, [id(name, pos), nominal("USize", pos)])
        @tree.node(Tk::ASSIGN, pos, [place, expr(bound)])
      end
      from, to = names.map { |name, _| reference(name, pos) }
      below = @tree.node(Tk::LT, pos, [reference(names[1][0], pos), reference(names[0][0], pos), none])
      steps = {0_u64, 1_u64}.map { |step| @tree.node(Tk::SEQ, pos, [@tree.int(step, pos)], scope: true) }
      step = @tree.node(Tk::IF, pos, [@tree.node(Tk::SEQ, pos, [below]), steps[0], steps[1]], scope: true)
      @tree.node(Tk::SEQ, pos, [binds[0], binds[1], range(pos, from, to, e.exclusive, step)])
    end

    # Whether the range starts at 0, or at a literal that is not above the
    # literal it ends at.
    private def in_order?(e : RangeLit) : Bool
      from, to = unparen(e.from), unparen(e.to)
      return false unless from.is_a?(IntLit)
      low = digits(from)
      low == 0 || (to.is_a?(IntLit) && low <= digits(to))
    end

    private def digits(e : IntLit) : UInt128
      e.text.delete('_').to_u128(prefix: true)
    end

    private def range(at : {Int32, Int32}, from : Node, to : Node, exclusive : Bool, step : Node? = nil) : Node
      @collections = true
      type = @tree.node(Tk::QUALIFY, at, [reference("Range", at), @tree.node(Tk::TYPEARGS, at, [nominal("USize", at)])])
      callee = @tree.node(Tk::DOT, at, [type, id(exclusive ? "till" : "through", at)])
      args = [from, to, step].compact.map { |arg| @tree.node(Tk::SEQ, at, [arg]) }
      @tree.node(Tk::CALL, at, [callee, @tree.node(Tk::POSITIONALARGS, at, args), none, none])
    end

    # `loop`, `each`, `each_with_index` and `times` with a block become loops,
    # nil for any other call.
    private def loop_sugar(c : Call, recv : Expr?, block : Lambda) : Node?
      return unless c.args.empty? && c.named.empty?
      return endless(c, block) if recv.nil? && c.name == "loop"
      return unless recv && Rules::LOOP_METHODS.includes?(c.name)
      names = block.params.map(&.name)
      return unless c.name == "each_with_index" ? names.size == 2 : names.size <= 1
      for_loop(c, recv, block)
    end

    private def for_loop(c : Call, recv : Expr, block : Lambda) : Node
      names = block.params.map(&.name)
      iterable = @tree.node(Tk::SEQ, at(c), [loop_iterable(c, recv)])
      binding = loop_binding(c, block)
      @tree.node(Tk::FOR, at(c), [binding, iterable, seq(c, block.body, false, names, scope: false), none])
    end

    private def loop_iterable(c : Call, recv : Expr) : Node
      case c.name
      when "each"
        inner = unparen(recv)
        return range(inner) if inner.is_a?(RangeLit)
        method_call(c, receiver(recv), "values")
      when "each_with_index" then method_call(c, receiver(recv), "pairs")
      else                        range(at(c), @tree.int(0_u64, at(c)), expr(recv), true)
      end
    end

    # `recv.name()`.
    private def method_call(at : ::Sparkle::Node, recv : Node, name : String) : Node
      @tree.node(Tk::CALL, at(at), [@tree.node(Tk::DOT, at(at), [recv, id(name, at(at))]), none, none, none])
    end

    # The loop variable, or `(index, element)` for `each_with_index`.
    private def loop_binding(c : Call, block : Lambda) : Node
      params = block.params
      lets = params.map { |param| @tree.node(Tk::LET, at(c), [id(local(param.name), at(param)), none]) }
      return lets.first? || @tree.node(Tk::LET, at(c), [id("_", at(c)), none]) unless c.name == "each_with_index"
      @tree.node(Tk::TUPLE, at(c), lets.reverse.map { |let| @tree.node(Tk::SEQ, at(c), [let]) })
    end

    # In value position the assignment becomes `(target = value; target)`.
    private def assign(e : Assign, value : Bool) : Node
      raise ParseError.new(Rules::MULTIPLE_ASSIGN_VALUE, e.line, e.col) if value && e.multiple
      target = e.target
      if target.is_a?(IVarRef)
        unsupported(e, "a typed field assignment") if e.type
        name = ivar(target.name)
        result = @tree.node(Tk::ASSIGN, at(e), [reference(name, at(target)), expr(e.value)])
        return value ? with_value(e, result, reference(name, at(target))) : result
      end
      return other_assign(e, target, value) unless target.is_a?(Ident)
      rhs = assigned(e, target)
      name = local(target.name)
      left = if @scope.includes?(target.name)
               reference(name, at(target))
             else
               @scope << target.name
               default = e.value
               declared = e.type
               literal = declared ? nil : literal_default(default) || branches_default(default)
               type = if declared
                        type(declared)
                      elsif default.is_a?(TupleLit) && (tuple = tuple_default(default))
                        tuple
                      elsif literal && default.is_a?(ArrayLit)
                        @tree.nominal("Array", at(target), [nominal(literal, at(target))])
                      elsif literal
                        nominal(literal, at(target))
                      elsif enum_name = enum_default(default) || branches(default).try { |values| same_enum(values) }
                        whole = nominal(enum_name, at(target))
                        default.is_a?(ArrayLit) ? @tree.nominal("Array", at(target), [whole]) : whole
                      else
                        none
                      end
               @tree.node(Tk::VAR, at(target), [id(name, at(target)), type])
             end
      result = @tree.node(Tk::ASSIGN, at(e), [left, rhs])
      value ? with_value(e, result, reference(name, at(target))) : result
    end

    # The value `e` gives to the local `target`.
    private def assigned(e : Assign, target : Ident) : Node
      tuple = mixed_tuple(e.value) unless e.type || @scope.includes?(target.name)
      tuple || expr(e.value)
    end

    # An assignment to an index, a setter or a field of another object; it has no value.
    private def other_assign(e : Assign, target : Expr, value : Bool) : Node
      raise ParseError.new(Rules::NON_VALUE_ASSIGN, e.line, e.col) if value
      case target
      when Call
        name_at = {target.name_line, target.name_col}
        recv = setter_receiver(target)
        ordered(recv, [e.value], receiver(recv)) do |lowered|
          setter = @tree.node(Tk::DOT, name_at, [lowered, id("set_#{target.name}", name_at)])
          @tree.node(Tk::CALL, name_at, [setter, @tree.node(Tk::POSITIONALARGS, name_at, [single(e.value)]), none, none])
        end
      when Index
        ordered(target.recv, target.args + [e.value], receiver(target.recv)) do |recv|
          args = target.args.map { |arg| @tree.node(Tk::SEQ, at(arg), [expr(arg)]) }
          partial = @tree.node(target.bang ? Tk::QUESTION : Tk::NONE, at(target))
          read = @tree.node(Tk::CALL, at(target), [recv, args.empty? ? none : @tree.node(Tk::POSITIONALARGS, at(target), args), none, partial])
          @tree.node(Tk::ASSIGN, at(e), [read, expr(e.value)])
        end
      when FieldRead then @tree.node(Tk::ASSIGN, at(e), [expr(target), expr(e.value)])
      else                unsupported(e, "this assignment")
      end
    end

    private def setter_receiver(target : Call) : Expr
      target.recv || unsupported(target, "this assignment")
    end

    private def op_assign(e : OpAssign, value : Bool) : Node
      target = e.target
      kind = BINARY[e.op]? || unsupported(e, "this assignment")
      unless target.is_a?(IVarRef | Ident)
        raise ParseError.new(Rules::NON_VALUE_ASSIGN, e.line, e.col) if value
        return other_op_assign(e, target, kind)
      end
      name = target.is_a?(IVarRef) ? ivar(target.name) : local(target.name)
      sum = arithmetic(e.op, kind, e.checked, reference(name, at(target)), operand(e.value), e)
      result = @tree.node(Tk::ASSIGN, at(e), [reference(name, at(target)), sum])
      value ? with_value(e, result, reference(name, at(target))) : result
    end

    # `target = target op value`, or `recv.set_n(recv.n() op value)` for a
    # setter. What `target` holds that has an effect is computed once, first.
    private def other_op_assign(e : OpAssign, target : Expr, kind : Tk) : Node
      binds = [] of Expr
      target = once(target, effects?(e.value), binds)
      return place_op_assign(e, target, kind) if binds.empty?
      parts = binds.flat_map { |bind| [statement(bind, false), @tree.node(Tk::SEMI, at(e))] }
      @tree.node(Tk::SEQ, at(e), parts << place_op_assign(e, target, kind))
    end

    # The place `target` with each of its parts that has an effect read from
    # a local, which an assignment added to `binds` sets; and, where the
    # value assigned may change fields, each index that reads one.
    private def once(target : Expr, changing : Bool, binds : Array(Expr)) : Expr
      place = target.dup
      case place
      when Call      then place.recv = place.recv.try { |recv| effects?(recv) ? bound(recv, binds) : recv }
      when FieldRead then place.recv = bound(place.recv, binds) if effects?(place.recv)
      when Index
        place.recv = bound(place.recv, binds) if effects?(place.recv)
        place.args = place.args.map do |arg|
          reads = changing && Walk.find(arg) { |e| e.is_a?(IVarRef | FieldRead | Call) }
          reads || effects?(arg) ? bound(arg, binds) : arg
        end
      end
      place
    end

    private def bound(part : Expr, binds : Array(Expr)) : Expr
      @bound += 1
      name = Ident.new(part.line, part.col, "spk_r#{@bound}")
      binds << Assign.new(part.line, part.col, name, part, nil)
      name
    end

    private def place_op_assign(e : OpAssign, target : Expr, kind : Tk) : Node
      case target
      when Call
        name_at = {target.name_line, target.name_col}
        recv = setter_receiver(target)
        current = @tree.node(Tk::CALL, name_at, [@tree.node(Tk::DOT, name_at, [receiver(recv), id(Rules.pony_method_name(target.name, false), name_at)]), none, none, none])
        sum = arithmetic(e.op, kind, e.checked, current, operand(e.value), e)
        setter = @tree.node(Tk::DOT, name_at, [receiver(recv), id("set_#{target.name}", name_at)])
        @tree.node(Tk::CALL, name_at, [setter, @tree.node(Tk::POSITIONALARGS, name_at, [@tree.node(Tk::SEQ, at(e), [sum])]), none, none])
      when Index, FieldRead
        sum = arithmetic(e.op, kind, e.checked, expr(target), operand(e.value), e)
        @tree.node(Tk::ASSIGN, at(e), [expr(target), sum])
      else unsupported(e, "this assignment")
      end
    end

    private def with_value(e : Expr, assignment : Node, read : Node) : Node
      @tree.node(Tk::SEQ, at(e), [assignment, @tree.node(Tk::SEMI, at(e)), read])
    end

    # An operand of an operator, in parentheses unless it stands alone.
    private def operand(e : Expr) : Node
      e.is_a?(Unary | Consume) ? expr(e) : parenthesized(e)
    end

    # The receiver of a call, in parentheses unless it stands alone.
    # Builds a call on `recv`, already lowered as `lowered`, with the block.
    # Pony evaluates a method call's arguments before its receiver, so when
    # `recv` can change and an argument has effects, `recv` is first bound to
    # `let spk_r<n>` and the call reads `consume spk_r<n>`, which keeps its
    # type; the receiver then runs first, as in Crystal.
    # A receiver bound to keep left-to-right order is read back with
    # `consume`, so that an `iso` one moves; in a loop's condition, where
    # Pony forbids `consume`, it is read as it is.
    private def ordered(recv : Expr, args : Array(Expr), lowered : Node, & : Node -> Node) : Node
      return yield lowered if stable?(recv) || args.none? { |arg| effects?(arg) }
      @bound += 1
      name = "spk_r#{@bound}"
      pos = at(recv)
      bind = @tree.node(Tk::ASSIGN, pos, [@tree.node(Tk::LET, pos, [id(name, pos), none]), lowered])
      read = @loop_condition ? reference(name, pos) : @tree.node(Tk::CONSUME, pos, [none, reference(name, pos)])
      @tree.node(Tk::SEQ, pos, [bind, yield @tree.node(Tk::SEQ, pos, [read])])
    end

    # Whether `e` is left unbound: a literal, `self`, a type, an enum member
    # or a local, which the arguments cannot change, or a field, which an
    # `iso` field could not be bound from.
    private def stable?(e : Expr) : Bool
      case e
      when IntLit, FloatLit, CharLit, BoolLit, NilLit, SelfRef, TypeRef, EnumRef, IVarRef, FieldRead then true
      when StrLit                                                                                    then e.parts.all?(String)
      when Ident                                                                                     then @scope.includes?(e.name)
      when Paren                                                                                     then stable?(e.expr)
      when Call                                                                                      then field_read?(e) && stable?(e.recv || e)
      else                                                                                                !literal_kind(e).nil?
      end
    end

    # Whether evaluating `e` may have an effect: it calls, indexes, assigns,
    # yields or raises. A block's body runs later, so a block has none, and
    # neither has a bare `x.name` the type checker found to be a field.
    private def effects?(e : Expr) : Bool
      case e
      when Lambda, AmpMethod                                  then false
      when Call                                               then (recv = e.recv) && field_read?(e) ? effects?(recv) : true
      when Index, Assign, OpAssign, Yield, Raise, Unreachable then true
      when Ident                                              then !@scope.includes?(e.name)
      else
        found = false
        Walk.map_children(e) do |child|
          found ||= effects?(child)
          child
        end
        found
      end
    end

    # Whether `c` is a call to an inline-only or yielding method's name that
    # the inliner has not decided yet: lowered as a call, so that the type
    # checker types its receiver.
    private def undecided?(c : Call) : Bool
      @stub_names.includes?(c.name) && !@plain.includes?({@file, c.name_line, c.name_col})
    end

    # Whether `c` is a bare `x.name` that the type checker found to be a field.
    private def field_read?(c : Call) : Bool
      recv = c.recv
      !recv.nil? && !recv.is_a?(TypeRef) && bare?(c) && !@calls.includes?({c.name_line, c.name_col})
    end

    private def receiver(e : Expr) : Node
      if default = literal_default(e)
        return typed_array(e, default) if e.is_a?(ArrayLit)
        lowered = with_literal_default(default) { expr(e) }
        return e.is_a?(IntLit | FloatLit) ? lowered : @tree.node(Tk::SEQ, at(e), [lowered])
      end
      parenthesized(e)
    end

    # The type a literal expression takes where nothing else gives it one:
    # `F64` if it has a float literal, else `I32`; nil for any other
    # expression. A literal expression is unsuffixed numbers combined by
    # arithmetic, `-`, parentheses and `c ? a : b`, or an array literal of
    # them without `of`.
    private def literal_default(e : Expr) : String?
      case literal_kind(e)
      when :float then "F64"
      when :int   then "I32"
      end
    end

    private def literal_kind(e : Expr) : Symbol?
      case e
      when IntLit   then e.suffix ? nil : :int
      when FloatLit then e.suffix ? nil : :float
      when Paren    then literal_kind(e.expr)
      when Unary    then e.op == "-" ? literal_kind(e.operand) : nil
      when Binary   then LITERAL_ARITHMETIC.includes?(e.op) ? joined_kind(literal_kind(e.left), literal_kind(e.right)) : nil
      when Ternary  then joined_kind(literal_kind(e.then_), literal_kind(e.else_))
      when ArrayLit
        return if e.of_type || e.elems.empty? || e.elems.any?(ArrayLit)
        kind : Symbol? = :int
        e.elems.each { |elem| kind = joined_kind(kind, literal_kind(elem)) }
        kind
      end
    end

    # The default type of the values that an `if`, a `case` or a `begin`
    # gives, when each is a literal expression.
    private def branches_default(e : Expr) : String?
      values = branches(e) || return
      kind : Symbol? = :int
      values.each { |value| kind = joined_kind(kind, value.is_a?(ArrayLit) ? nil : literal_kind(value)) }
      kind.try { |found| found == :float ? "F64" : "I32" }
    end

    # The values an `if`, a `case` or a `begin` may give, leaving out the
    # branches that never get to their end; nil when one gives none.
    private def branches(e : Expr) : Array(Expr)?
      lists = case e
              when If    then [e.then_, e.else_]
              when Case  then e.whens.map(&.body.as(Array(Expr)?)) + (e.exhaustive ? [] of Array(Expr)? : [e.else_])
              when Begin then [e.body, e.rescue_body].reject(Nil).map(&.as(Array(Expr)?))
              else            return
              end
      values = [] of Expr
      lists.each do |list|
        last = list.try(&.last?) || return
        next if last.is_a?(Raise | Return | Break | Next | Unreachable)
        values.concat(branches(last) || [last])
      end
      values unless values.empty?
    end

    # `{1, "a"}` is `(I32, String)`: the type of a tuple literal whose items
    # are literal expressions, strings or booleans; nil for any other.
    private def tuple_default(e : TupleLit) : Node?
      types = e.items.map do |item|
        name = literal_default(item) || (item.is_a?(StrLit) ? "String" : nil) || (item.is_a?(BoolLit) ? "Bool" : nil)
        return if name.nil? || item.is_a?(ArrayLit)
        nominal(name, at(item))
      end
      types.size == 1 ? types[0] : @tree.node(Tk::TUPLETYPE, at(e), types)
    end

    # `{x, 1}` as `(x, I32(1))`: a tuple literal of which some items are
    # literal expressions, each given its type, as nothing else gives it
    # one; nil when none or all of them are.
    private def mixed_tuple(e : Expr) : Node?
      return if !e.is_a?(TupleLit) || e.items.size == 1 || tuple_default(e)
      nested = [] of Node?
      e.items.each { |item| nested << mixed_tuple(item) }
      return if nested.none? && e.items.none? { |item| literal_default(item) }
      items = e.items.map_with_index do |item, i|
        default = item.is_a?(ArrayLit) ? nil : literal_default(item)
        inner = nested[i]
        next @tree.node(Tk::SEQ, at(item), [inner]) if inner
        default ? with_literal_default(default) { single(item) } : single(item)
      end
      @tree.node(Tk::TUPLE, at(e), items)
    end

    # The enum whose member `e` is, or whose members a ternary or an array
    # literal holds; nil for any other expression.
    private def enum_default(e : Expr) : String?
      case e
      when EnumRef then e.enum_name if enum_member?(e)
      when Paren   then enum_default(e.expr)
      when Ternary then same_enum([e.then_, e.else_])
      when ArrayLit
        same_enum(e.elems) unless e.of_type || e.elems.any?(ArrayLit)
      end
    end

    private def same_enum(list : Array(Expr)) : String?
      names = list.map { |e| enum_default(e) }.uniq!
      names[0] if names.size == 1
    end

    private def joined_kind(left : Symbol?, right : Symbol?) : Symbol?
      return unless left && right
      left == :float || right == :float ? :float : :int
    end

    # `[as T: ...]`.
    private def typed_array(e : ArrayLit, type_name : String) : Node
      elems = e.elems.flat_map { |elem| [@tree.node(Tk::SEMI, at(elem)), expr(elem)] }.skip(1)
      @tree.node(Tk::ARRAY, at(e), [nominal(type_name, at(e)), @tree.node(Tk::SEQ, at(e), elems)])
    end

    private def with_literal_default(type_name : String?, &)
      saved = @literal_default
      @literal_default = type_name
      begin
        yield
      ensure
        @literal_default = saved
      end
    end

    private def without_literal_default(&)
      with_literal_default(nil) { yield }
    end

    private def parenthesized(e : Expr) : Node
      Rules.atomic?(e) ? expr(e) : @tree.node(Tk::SEQ, at(e), [expr(e)])
    end

    # A number: a leading `-` is a unary minus, and a suffix a call of the
    # numeric type, as in `U64(1)`. A float literal without a point or an
    # exponent is an integer to Pony.
    private def number(e : IntLit | FloatLit) : Node
      negative = e.text.starts_with?('-')
      digits = (negative ? e.text[1..] : e.text).delete('_')
      literal = digits.starts_with?("0x") || digits.starts_with?("0b") || !digits.matches?(/[.eE]/) ? integer(e, digits) : float(e, digits)
      literal = @tree.node(Tk::UNARY_MINUS, at(e), [literal]) if negative
      suffix = e.suffix || @literal_default
      return literal unless suffix
      @tree.node(Tk::CALL, at(e), [reference(suffix, at(e)), @tree.node(Tk::POSITIONALARGS, at(e), [@tree.node(Tk::SEQ, at(e), [literal])]), none, none])
    end

    private def integer(e : IntLit | FloatLit, digits : String) : Node
      value = case
              when digits.starts_with?("0x") then digits[2..].to_u64?(16)
              when digits.starts_with?("0b") then digits[2..].to_u64?(2)
              else                                digits.to_u64?
              end
      @tree.int(value || unsupported(e, "this integer literal"), at(e))
    end

    private def float(e : IntLit | FloatLit, digits : String) : Node
      @tree.float(digits.to_f64? || unsupported(e, "this float literal"), at(e))
    end

    private def expr(e : Expr) : Node
      if (pos = @narrowing[e.object_id]?) && !e.is_a?(OpAssign)
        return @tree.node(Tk::SEQ, pos, [lower_expr(e)])
      end
      lower_expr(e)
    end

    private def lower_expr(e : Expr) : Node
      case e
      when Ident                                                       then ident(e)
      when IVarRef                                                     then reference(ivar(e.name), at(e))
      when Assign                                                      then assign(e, true)
      when OpAssign                                                    then op_assign(e, true)
      when Call                                                        then call(e)
      when FieldRead                                                   then @tree.node(Tk::DOT, at(e), [receiver(e.recv), id(@ivars.includes?(e.name) ? ivar(e.name) : Rules.pony_ident(e.name), at(e))])
      when Index                                                       then index(e)
      when Paren                                                       then paren(e)
      when Binary, Unary, Consume                                      then operation(e)
      when Recover                                                     then recover(e)
      when Ternary, Begin, If, While, Case, Break, Next, Raise, Return then control(e)
      when Inspect                                                     then inspected(e)
      else                                                                  literal(e)
      end
    end

    # A literal, or an expression that stands for a value of its own.
    private def literal(e : Expr) : Node
      case e
      when IntLit, FloatLit then number(e)
      when CharLit          then char(e)
      when NilLit, BoolLit  then keyword(e)
      when StrLit           then string(e)
      when ArrayLit         then array(e)
      when HashLit          then hash(e)
      when TupleLit         then tuple(e, e.items)
      when RangeLit         then range(e)
      when SelfRef          then @tree.node(Tk::THIS, at(e))
      when TypeRef          then type_ref(e)
      when EnumRef          then enum_member?(e) ? reference("#{e.enum_name}#{e.member}", at(e)) : constant_read(e.enum_name, e.member, at(e))
      when AsCast           then @tree.node(Tk::SEQ, at(e), [@tree.node(Tk::AS, at(e), [receiver(e.expr), type(e.type)])])
      when Lambda           then lambda(e)
      when AmpMethod        then amp_method(e)
      when Yield            then stub_yield(e)
      when Sequence         then seq(e, e.body, true)
      when RunOnce          then run_once(e)
      when Unreachable      then unreachable(e)
      else                       unsupported(e, "this expression")
      end
    end

    # A value whose type is not yet known, read so that a round reports it.
    private def inspected(e : Inspect) : Node
      @tree.node(Tk::SEQ, at(e), [expr(e.expr), @tree.named(Tk::STRING, "", at(e))])
    end

    # An expression that steers the flow of control, in value position.
    private def control(e : Expr) : Node
      case e
      when Ternary then ternary(e)
      when Begin   then begin_(e, true)
      when If      then if_(e, true)
      when While   then while_(e)
      when Case    then case_(e, true)
      when Break   then @tree.node(Tk::BREAK, at(e), [e.value.try { |value| @tree.node(Tk::SEQ, at(value), [expr(value)]) } || none])
      when Next
        raise ParseError.new("`next` takes a value only in a block passed to a yielding method", e.line, e.col) if e.value
        @tree.node(Tk::CONTINUE, at(e), [none])
      when Raise  then @tree.node(Tk::ERROR, at(e), [none])
      when Return then ret(e)
      else             unsupported(e, "this expression")
      end
    end

    private def stub_yield(e : Yield) : Node
      unsupported(e, "`yield` outside a yielding method") if @stub_names.empty?
      first = e.args.first?
      first ? expr(first) : reference("None", at(e))
    end

    private def ret(e : Return) : Node
      value = e.value
      @tree.node(Tk::RETURN, at(e), [value ? single(value) : none])
    end

    private def recover(e : Recover) : Node
      cap = e.cap
      cap_node = cap ? @tree.node(capability(e, cap), at(e)) : none
      @tree.node(Tk::RECOVER, at(e), [cap_node, seq(e, e.body, true)])
    end

    private def ident(e : Ident) : Node
      return reference(local(e.name), at(e)) if @scope.includes?(e.name)
      partial = e.name.ends_with?('!') ? @tree.node(Tk::QUESTION, at(e)) : none
      @tree.node(Tk::CALL, at(e), [reference(Rules.pony_method_name(e.name, false), at(e)), none, none, partial])
    end

    private def paren(e : Paren) : Node
      inner = e.expr
      inner.is_a?(Assign | OpAssign) ? expr(inner) : @tree.node(Tk::SEQ, at(e), [expr(inner)])
    end

    # `recv[args]`, or `recv[args]!` when partial.
    private def index(e : Index) : Node
      args = e.args.map { |arg| @tree.node(Tk::SEQ, at(arg), [expr(arg)]) }
      partial = @tree.node(e.bang || e.nilable ? Tk::QUESTION : Tk::NONE, at(e))
      call = ordered(e.recv, e.args, indexed(e.recv)) do |recv|
        @tree.node(Tk::CALL, at(e), [recv, args.empty? ? none : @tree.node(Tk::POSITIONALARGS, at(e), args), none, partial])
      end
      return call unless e.nilable
      @tree.node(Tk::TRY, at(e), [@tree.node(Tk::SEQ, at(e), [call], scope: true), @tree.node(Tk::SEQ, at(e), [reference("None", at(e))], scope: true), none])
    end

    # `Map[K, V].create()`, then `.>update(k, v)` for each entry. Until its
    # types are known, during a type-check round, the entries alone.
    # The receiver of an index. One that may be a field is a value of its own,
    # as `x.name(i)` would pass `i` to a method `name`.
    private def indexed(e : Expr) : Node
      lowered = receiver(e)
      e.is_a?(Call) && field_read?(e) ? @tree.node(Tk::SEQ, at(e), [lowered]) : lowered
    end

    private def hash(e : HashLit) : Node
      key_type = e.key_type
      value_type = e.value_type
      unless key_type && value_type
        parts = (e.keys + e.values).map { |part| expr(part) }
        return @tree.node(Tk::SEQ, at(e), parts + [reference("None", at(e))])
      end
      @collections = true
      map = @tree.node(Tk::QUALIFY, at(e), [reference("Map", at(e)), @tree.node(Tk::TYPEARGS, at(e), [type(key_type), type(value_type)])])
      built = method_call(e, map, "create")
      e.keys.zip(e.values).reduce(built) do |acc, (key, value)|
        chain = @tree.node(Tk::CHAIN, at(key), [acc, id("update", at(key))])
        args = @tree.node(Tk::POSITIONALARGS, at(key), [@tree.node(Tk::SEQ, at(key), [expr(key)]), @tree.node(Tk::SEQ, at(value), [expr(value)])])
        @tree.node(Tk::CALL, at(key), [chain, args, none, none])
      end
    end

    # Whether `Foo::Name` names a member of an enum `Foo`, and not a
    # constant: a member the enum lists, or any name not in capitals, as a
    # constant's is.
    private def enum_member?(e : EnumRef) : Bool
      shown = "#{e.enum_name}::#{e.member}"
      @predicates.each_value { |list| return true if list.any? { |pair| pair[1] == shown } }
      !Rules.constant_name?(e.member)
    end

    private def type_ref(e : TypeRef) : Node
      type = e.type
      if type.is_a?(NamedType) && type.args.empty? && type.cap.nil? && @own_constants.includes?(type.name)
        return constant_read(@own_type, type.name, at(e))
      end
      unsupported(e, "this type") unless type.is_a?(NamedType) && type.cap.nil? && type.eph.nil?
      pony_name = PonyType::TO_PONY[type.name]? || type.name
      @collections = true if PonyType::COLLECTIONS.includes?(pony_name)
      name = reference(pony_name, at(e))
      return name if type.args.empty?
      args = @tree.node(Tk::TYPEARGS, at(e), type.args.map { |arg| type(arg) })
      @tree.node(Tk::QUALIFY, at(e), [name, args])
    end

    # A call; during a type-check round, a call the inliner is probing is
    # preceded by its probe and keeps its stubbed value.
    private def call(c : Call) : Node
      if (from = c.converts) && (recv = c.recv)
        return conversion(c, recv, from)
      end
      probe = @probes[{@file, c.name_line, c.name_col}]?
      return @tree.node(Tk::SEQ, at(c), [unstubbed { expr(probe) }, unprobed(c)]) if probe
      unprobed(c)
    end

    # The block's result, lowered with no call stubbed: a probe's loop is
    # Pony's own, never a yielding method's `each`.
    private def unstubbed(& : -> Node) : Node
      names = @stub_names
      @stub_names = Set(String).new
      begin
        yield
      ensure
        @stub_names = names
      end
    end

    private def unprobed(c : Call) : Node
      if c.block && @stub_names.includes?(c.name) && !@plain.includes?({@file, c.name_line, c.name_col})
        c = Call.new(c.line, c.col, c.recv, c.name, c.args, c.named, nil, true, c.name_line, c.name_col, c.post)
      end
      recv = c.recv
      block = c.block
      if block && (looped = loop_sugar(c, recv, block))
        return looped
      end
      name_at = {c.name_line, c.name_col}
      return @tree.node(Tk::SEQ, at(c), [@tree.node(Tk::IS, at(c), [receiver(recv), reference("None", at(c))])]) if recv && c.name == "nil?" && c.args.empty?
      method = Rules.pony_method_name(c.name, recv.is_a?(TypeRef) && c.name == "new")
      name = id(method, name_at)
      return @tree.node(Tk::DOT, name_at, [receiver(recv), name]) if recv && !recv.is_a?(TypeRef) && bare?(c) && !@calls.includes?(name_at) && !undecided?(c)
      args = c.args.map { |arg| @tree.node(Tk::SEQ, at(arg), [expr(arg)]) }
      args << @tree.node(Tk::SEQ, at(block), [lambda(block)]) if block
      partial = c.name.ends_with?('!') ? @tree.node(Tk::QUESTION, name_at) : none
      build = ->(callee : Node) { @tree.node(Tk::CALL, name_at, [callee, args.empty? ? none : @tree.node(Tk::POSITIONALARGS, name_at, args), named_args(c, method), partial]) }
      return build.call(@tree.node(Tk::REFERENCE, name_at, [name])) unless recv
      ordered(recv, c.args + c.named.map(&.value), receiver(recv)) { |lowered| build.call(@tree.node(Tk::DOT, name_at, [lowered, name])) }
    end

    # Named arguments, with the names of primed parameters primed.
    private def named_args(c : Call, method : String) : Node
      return none if c.named.empty?
      primed = @primed[method]?
      args = c.named.map do |arg|
        n = Rules.pony_ident(arg.name)
        @tree.node(Tk::NAMEDARG, at(arg), [id(primed && primed.includes?(n) ? "#{n}'" : n, at(arg)), @tree.node(Tk::SEQ, at(arg.value), [expr(arg.value)])])
      end
      @tree.node(Tk::NAMEDARGS, at(c), args)
    end

    private def bare?(c : Call) : Bool
      c.args.empty? && c.named.empty? && c.block.nil? && !c.parens && !c.name.ends_with?('?') && !c.name.ends_with?('!')
    end

    # `{(params) => body}`; the body is statements, since a lambda returns `None`.
    private def lambda(e : Lambda) : Node
      params = e.params.map do |param|
        declared = param.type
        @tree.node(Tk::PARAM, at(param), [id(local(param.name), at(param)), declared ? type(declared) : none, none])
      end
      lambda_node(e, params, in_body(e.body, nil) { seq(e, e.body, false, e.params.map(&.name), scope: false) })
    end

    # `&.name` is `{(x) => x.name()}`, with the first `x`, `x1`, ... not in scope.
    private def amp_method(e : AmpMethod) : Node
      var = "x"
      count = 1
      while @scope.includes?(var)
        var = "x#{count}"
        count += 1
      end
      partial = e.name.ends_with?('!') ? @tree.node(Tk::QUESTION, at(e)) : none
      callee = @tree.node(Tk::DOT, at(e), [reference(var, at(e)), id(Rules.pony_method_name(e.name, false), at(e))])
      call = @tree.node(Tk::CALL, at(e), [callee, none, none, partial])
      lambda_node(e, [@tree.node(Tk::PARAM, at(e), [id(var, at(e)), none, none])], @tree.node(Tk::SEQ, at(e), [call]))
    end

    private def lambda_node(at : ::Sparkle::Node, params : Array(Node), body : Node) : Node
      params_node = params.empty? ? none : @tree.node(Tk::PARAMS, at(at), params)
      @tree.node(Tk::LAMBDA, at(at), [none, none, @tree.preserve(none), @tree.preserve(params_node), none, @tree.preserve(none), none, @tree.preserve(body), none])
    end

    # Parts joined with `+`; an interpolated expression has `string` called on
    # it. Pony evaluates a call's argument before its receiver, so when two
    # or more parts are expressions, each but the last is first bound to a
    # `let spk_s<line>_<col> : String val`, in order, and the join reads them.
    private def string(e : StrLit) : Node
      return @tree.named(Tk::STRING, e.parts.join { |part| unescape(e, part.as(String)) }, at(e)) if e.parts.all?(String)
      computed = e.parts.select { |part| part.is_a?(Expr) && !(part.is_a?(StrLit) && part.parts.all?(String)) }
      bound = computed[0...-1]
      lets = [] of Node
      parts = e.parts.map do |part|
        case part
        in String
          @tree.named(Tk::STRING, unescape(e, part), at(e))
        in Expr
          next expr(part) if part.is_a?(StrLit) && part.parts.all?(String)
          text = @tree.node(Tk::CALL, at(part), [@tree.node(Tk::DOT, at(part), [receiver(part), id("string", at(part))]), none, none, none])
          next text unless bound.includes?(part)
          name = "spk_s#{part.line}_#{part.col}"
          type = @tree.nominal("String", at(part), cap: Tk::VAL)
          lets << @tree.node(Tk::ASSIGN, at(part), [@tree.node(Tk::LET, at(part), [id(name, at(part)), type]), text])
          reference(name, at(part))
        end
      end
      parts.unshift(@tree.named(Tk::STRING, "", at(e))) if parts.size == 1
      joined = parts.reduce { |left, right| @tree.node(Tk::PLUS, at(e), [left, right, none]) }
      lets.empty? ? joined : @tree.node(Tk::SEQ, at(e), lets << joined)
    end

    # The text `source` denotes: a Pony escape becomes the character it stands for.
    private def unescape(at : ::Sparkle::Node, source : String) : String
      return source unless source.includes?('\\')
      bytes = IO::Memory.new
      chars = Deque.new(source.chars)
      until chars.empty?
        char = chars.shift
        char == '\\' ? escape(at, chars, bytes) : bytes << char
      end
      String.new(bytes.to_slice)
    end

    # Reads what follows a backslash from `chars`.
    private def escape(at : ::Sparkle::Node, chars : Deque(Char), bytes : IO::Memory, table : Hash(Char, Char) = ESCAPES, hex_table : Hash(Char, Int32) = HEX_ESCAPES, nul : Bool = false) : Nil
      char = chars.shift? || unsupported(at, "this escape in a string")
      if simple = table[char]?
        bytes << simple
      elsif digits = hex_table[char]?
        hex = Array.new(Math.min(digits, chars.size)) { chars.shift }.join
        code = hex.to_i?(16, prefix: false, underscore: false, whitespace: false)
        valid = code && hex.size == digits && (nul || code > 0) && code <= 0x10FFFF && !(0xD800..0xDFFF).includes?(code)
        code && valid || unsupported(at, "this escape in a string")
        char == 'x' ? bytes.write_byte(code.to_u8) : bytes << code.chr
      else
        unsupported(at, "this escape in a string")
      end
    end

    # A char is an integer: the bytes of its text, big-endian, as ponyc reads it.
    private def char(e : CharLit) : Node
      bytes = IO::Memory.new
      chars = Deque.new(e.text.chars)
      until chars.empty?
        char = chars.shift
        char == '\\' ? escape(e, chars, bytes, CHAR_ESCAPES, CHAR_HEX_ESCAPES, true) : bytes << char
      end
      slice = bytes.to_slice
      unsupported(e, "this character literal") if slice.empty? || slice.size > 8
      @tree.int(slice.reduce(0_u64) { |value, byte| value << 8 | byte }, at(e))
    end

    # `Array[T].create()`.
    private def empty_array(e : ArrayLit, of_type : TypeNode) : Node
      type = @tree.node(Tk::QUALIFY, at(e), [reference("Array", at(e)), @tree.node(Tk::TYPEARGS, at(e), [type(of_type)])])
      method_call(e, type, "create")
    end

    private def array(e : ArrayLit) : Node
      of_type = e.of_type
      return of_type ? empty_array(e, of_type) : reference("None", at(e)) if e.elems.empty?
      # The parser keeps each `;` between elements as a leaf, which the sugar pass removes.
      elems = e.elems.flat_map { |elem| [@tree.node(Tk::SEMI, at(elem)), expr(elem)] }.skip(1)
      @tree.node(Tk::ARRAY, at(e), [of_type ? type(of_type) : none, @tree.node(Tk::SEQ, at(e), elems)])
    end
  end
end
