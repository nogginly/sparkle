require "./spec_helper"

include Sparkle

private def expr(src : String) : Expr
  p = Parser.parse("actor A\n  def f\n    #{src}\n  end\nend\n")
  body = p.items[0].as(TypeDecl).methods[0].body || raise "method has no body"
  body[0]
end

describe Parser do
  it "parses a class with fields, includes and methods" do
    prog = Parser.parse("class Foo(A : val)\n  include Bar\n  @n : UInt64 = 0\n  def ref incr\n    @n += 1\n  end\nend\n")
    d = prog.items[0].as(TypeDecl)
    d.name.should eq "Foo"
    d.tparams.map(&.name).should eq ["A"]
    d.includes.size.should eq 1
    d.fields[0].name.should eq "n"
    d.methods[0].cap.should eq "ref"
    d.methods[0].body.try(&.size).should eq 1
  end

  it "rejects a one-line def, quoting its header" do
    {
      "class A\n  def area : Float64 = 1.0\nend\n"                => "`def area : Float64`",
      "class A\n  def ref incr(by : Int32 = 1) = @n += by\nend\n" => "`def ref incr(by : Int32 = 1)`",
    }.each do |src, header|
      ex = expect_raises(ParseError, /body goes on its own lines/) { Parser.parse(src) }
      (ex.message || "").should contain header
    end
  end

  it "parses yield with and without parentheses" do
    expr("yield").as(Yield).args.should be_empty
    expr("yield x, 2").as(Yield).args.size.should eq 2
    expr("yield(x)").as(Yield).args[0].as(Ident).name.should eq "x"
  end

  it "parses Crystal's exhaustive case, with in on every branch" do
    body = Parser.parse("actor A\n  def f\n    case x\n    in 1, 2 then a\n    in .red?\n      b\n    end\n  end\nend\n").items[0].as(TypeDecl).methods[0].body || raise "no body"
    c = body[0].as(Case)
    c.exhaustive.should be_true
    c.whens.size.should eq 2
    c.whens[0].patterns.size.should eq 2
    c.whens[1].patterns[0].should be_a(PredicatePattern)
  end

  it "refuses case x in with when branches, a mix of in and when, and else after in" do
    wrap = ->(src : String) { "actor A\n  def f\n    #{src}\n  end\nend\n" }
    expect_raises(ParseError, /write `in` on each branch/) { Parser.parse(wrap.call("case x in\n    when 1 then a\n    end")) }
    expect_raises(ParseError, /not both/) { Parser.parse(wrap.call("case x\n    in 1 then a\n    when 2 then b\n    end")) }
    expect_raises(ParseError, /no `else`/) { Parser.parse(wrap.call("case x\n    in 1 then a\n    else b\n    end")) }
  end

  it "says to write the capability first after a type" do
    expect_raises(ParseError, /write the capability first: `val Array\(Int32\)`/) { Parser.parse("class A\n  @x : Array(Int32) val = [1]\nend\n") }
  end

  it "parses next and break with and without a value" do
    expr("next").as(Next).value.should be_nil
    expr("next 1").as(Next).value.should be_a(IntLit)
    expr("break").as(Break).value.should be_nil
    expr("break x * 2").as(Break).value.should be_a(Binary)
    body = Parser.parse("actor A\n  def f\n    next if x\n    break unless y\n  end\nend\n").items[0].as(TypeDecl).methods[0].body || raise "no body"
    body[0].as(If).then_[0].as(Next).value.should be_nil
    body[1].as(If).then_[0].as(Break).value.should be_nil
  end

  it "gives << and >> more precedence than &, & more than | and ^, and all of them more than a comparison" do
    shape = ->(src : String) do
      b = expr(src).as(Binary)
      {b.op, b.left.as?(Binary).try(&.op), b.right.as?(Binary).try(&.op)}
    end
    shape.call("a & b == 8").should eq({"==", "&", nil})
    shape.call("8 == a & b").should eq({"==", nil, "&"})
    shape.call("a | b & c").should eq({"|", nil, "&"})
    shape.call("a ^ b | c").should eq({"|", "^", nil})
    shape.call("a | b ^ c").should eq({"^", "|", nil})
    shape.call("a << 1 & b").should eq({"&", "<<", nil})
    shape.call("a >> 1 + 2").should eq({">>", nil, "+"})
    shape.call("a | b < c").should eq({"<", "|", nil})
    shape.call("a && b | c").should eq({"&&", nil, "|"})
  end

  it "parses is and isnt as comparisons" do
    expr("a is b").as(Binary).op.should eq "is"
    expr("a isnt b").as(Binary).op.should eq "isnt"
    b = expr("a is b | c").as(Binary)
    b.op.should eq "is"
    b.right.as(Binary).op.should eq "|"
  end

  it "ends a jump with no value at a closing bracket or a comma" do
    expr("(h[k]? || return)").as(Paren).expr.as(Binary).right.as(Return).value.should be_nil
    expr("[x || next, 1]").as(ArrayLit).elems[0].as(Binary).right.as(Next).value.should be_nil
    expr("f(x || break, 1)").as(Call).args[0].as(Binary).right.as(Break).value.should be_nil
    expr("(x || return 1 + 2)").as(Paren).expr.as(Binary).right.as(Return).value.should be_a(Binary)
  end

  it "parses abstract on as a bodiless message handler" do
    m = Parser.parse("interface tag Parent\n  abstract on sorted(n : USize)\n  abstract def size : USize\nend\n").items[0].as(TypeDecl).methods
    m.map(&.kind).should eq ["be", "abstract"]
    m[0].name.should eq "sorted"
    m[0].body.should be_nil
    m[0].params.map(&.name).should eq ["n"]
  end

  it "parses a hash literal" do
    h = expr("{\"a\" => 1, \"b\" => 2}").as(HashLit)
    h.keys.size.should eq 2
    h.values[1].as(IntLit)
    h.key_type.should be_nil
  end

  it "parses an empty hash literal with its types" do
    h = expr("{} of String => Int32").as(HashLit)
    h.keys.should be_empty
    h.key_type.should_not be_nil
    h.value_type.should_not be_nil
  end

  it "allows a trailing comma in a hash literal" do
    expr("{\"a\" => 1,}").as(HashLit).keys.size.should eq 1
  end

  it "still parses {a, b} as a tuple" do
    expr("{a, b}").as(TupleLit).items.size.should eq 2
  end

  it "attaches line and column to nodes" do
    e = expr("foo(1)")
    {e.line, e.col}.should eq({3, 5})
  end

  it "applies Crystal precedence" do
    b = expr("1 + 2 * 3").as(Binary)
    b.op.should eq "+"
    b.right.as(Binary).op.should eq "*"
  end

  it "gives &+ and &- the precedence of + and -, and &* that of *" do
    b = expr("a &+ b * c").as(Binary)
    b.op.should eq "&+"
    b.right.as(Binary).op.should eq "*"
    b = expr("a &* b + c").as(Binary)
    b.op.should eq "+"
    b.left.as(Binary).op.should eq "&*"
  end

  it "parses &+= as an OpAssign with op &+" do
    e = expr("x &+= 1").as(OpAssign)
    e.op.should eq "&+"
    e.checked.should be_nil
  end

  it "leaves checked unset after parsing" do
    expr("a + b").as(Binary).checked.should be_nil
    expr("-a").as(Unary).checked.should be_nil
    expr("a += 1").as(OpAssign).checked.should be_nil
  end

  it "parses ternary, postfix if and unless" do
    expr("a ? b : c").should be_a(Ternary)
    i = expr("x = 1 if c").as(If)
    i.negate.should be_false
    i.modifier.should be_true
    expr("x unless c").as(If).negate.should be_true
  end

  it "parses calls with named arguments and blocks" do
    c = expr("a.b(1, x: 2) do |i|\n i\n end").as(Call)
    c.args.size.should eq 1
    c.named[0].name.should eq "x"
    c.block.try(&.params.map(&.name)).should eq ["i"]
  end

  it "parses a brace block with no parameters, after a call or a bare name" do
    {"n.times { work }", "Hold.job() { go }", "run { go }"}.each do |src|
      block = expr(src).as(Call).block || raise "no block in #{src}"
      block.params.should be_empty
      block.body.size.should eq 1
    end
  end

  it "parses brace blocks and &.name" do
    expr("a.map { |x| x }").as(Call).block.should_not be_nil
    expr("a.map(&.size)").as(Call).args[0].should be_a(AmpMethod)
  end

  it "parses generic constants as type references" do
    c = expr("Array(String).new").as(Call)
    c.recv.as(TypeRef).type.as(NamedType).args.size.should eq 1
  end

  it "parses types with capabilities, unions and nullables" do
    prog = Parser.parse("class A\n  def f(a : iso Array(String), b : String?, c : Proc(Int8, Nil)) : A | B\n  end\nend\n")
    m = prog.items[0].as(TypeDecl).methods[0]
    m.params[0].type.as(NamedType).cap.should eq "iso"
    m.params[1].type.should be_a(UnionType)
    m.params[2].type.should be_a(ProcType)
    m.ret.should be_a(UnionType)
  end

  it "records capability uses by position" do
    prog = Parser.parse("class val A\n  def ref f(a : iso B)\n    recover iso do 1 end\n  end\nend\n")
    prog.cap_uses.map(&.position).should eq ["type declaration", "def", "type", "recover"]
  end

  it "treats capability words as ordinary names in expressions" do
    expr("iso = 1").should be_a(Assign)
  end

  it "says a keyword cannot be a name, and keeps capabilities as names" do
    wrap = ->(body : String) { "class A\n  def f\n    #{body}\n  end\nend\n" }
    expect_raises(ParseError, /`on` is a keyword and cannot be a name/) { Parser.parse(wrap.call("on = 1")) }
    expect_raises(ParseError, /`consume` is a keyword and cannot be a name/) { Parser.parse(wrap.call("consume += 1")) }
    expect_raises(ParseError, /`actor` is a keyword and cannot be a name/) { Parser.parse("class A\n  def f(actor : Int32)\n  end\nend\n") }
    Parser.parse(wrap.call("tag = 1\n    val = tag"))
  end

  it "reports errors with line and column" do
    err = expect_raises(ParseError) { Parser.parse("class A\n  def f\n    1 +\n  end\nend\n") }
    err.line.should eq 4
  end

  it "rejects fields without a type" do
    expect_raises(ParseError, /needs a type/) { Parser.parse("class A\n  @x = 1\nend\n") }
  end

  it "rejects Pony's brackets around type arguments, in a type and in code" do
    message = "type arguments go in parentheses, as in Crystal: `Array(…)`, not `Array[…]`"
    expect_raises(ParseError, message) { Parser.parse("class A\n  @x : Array[Int32]\nend\n") }
    expect_raises(ParseError, message) { expr("Array[Int32].new") }
  end

  it "rejects Crystal's def initialize, naming def self.new" do
    expect_raises(ParseError, "a constructor is written `def self.new(…)`, not Crystal's `def initialize(…)`; call it as `Type.new(…)`") do
      Parser.parse("class A\n  def initialize(x : Int32)\n  end\nend\n")
    end
  end

  it "names Sparkle's form for declarations from other languages" do
    {
      "var x = 1"             => "a local needs no `var`: its first assignment declares it, as in `x = …`",
      "let x : Int32 = 1"     => "a local needs no `let`: its first assignment declares it, as in `x = …`",
      "x = State.Idle"        => "a type's member or constant is read with `::`: `State::Idle`, not `State.Idle`",
      "for e in xs"           => "Sparkle has no `for`: write `xs.each do |e| … end`",
      "(1, 2)"                => "a tuple is written with braces: `{a, b}`, not `(a, b)`",
      "f(xs[0]! rescue 0, 1)" => "inside a call or a literal, a `rescue` needs its own parentheses, as in `f((xs[0]! rescue 0), 1)`",
      "x : (A, B) = y"        => "a tuple type is written with braces: `{A, B}`, not `(A, B)`",
      "x : Tuple(A, B) = y"   => "a tuple type is written with braces: `{A, B}`, not `Tuple(A, B)`",
    }.each do |source, message|
      expect_raises(ParseError, message) { Parser.parse("class A\n  def f\n    #{source}\n  end\nend\n") }
    end
    constant = "a constant belongs to a type: write `PRICE = …` inside one, as in `primitive Config`, and read it as `Config::PRICE`"
    ["const PRICE = 3\n", "PRICE = 3\n", "PRICE : Int32 = 3\n"].each do |source|
      expect_raises(ParseError, constant) { Parser.parse(source) }
    end
    expect_raises(ParseError, "a constant needs a value: `LIMIT : T = value`") { Parser.parse("class A\n  LIMIT : USize\nend\n") }
    expect_raises(ParseError, "Sparkle has no `private`: a name that starts with `_`, as in `def _name`, is private to its package") do
      Parser.parse("class A\n  private def f\n  end\nend\n")
    end
  end

  it "keeps `var` as an ordinary name" do
    Parser.parse("class A\n  def f\n    var = 1\n    var += 1\n  end\nend\n")
  end

  it "reads `rescue` and `ensure` in a method as covering its body" do
    method = Parser.parse("class A\n  def f\n    1\n  rescue\n    2\n  ensure\n    3\n  end\nend\n").items.first.as(TypeDecl).methods.first
    body = method.body.as(Array(Expr))
    body.size.should eq 1
    whole = body[0].as(Begin)
    {whole.body.size, whole.rescue_body.try(&.size), whole.ensure_body.try(&.size)}.should eq({1, 1, 1})
  end

  it "rejects consume of a call" do
    expect_raises(ParseError, /`consume` takes a local's name or a field/) { expr("consume s.lower") }
  end

  it "rejects raise with an argument" do
    expect_raises(ParseError, /takes no argument/) { expr(%(raise "x")) }
  end

  describe "enums" do
    it "resolves member values" do
      enum_decl = Parser.parse("enum Colour\n  Red\n  Green = 5\n  Blue\nend\n").items.first.as(EnumDecl)
      enum_decl.members.map(&.value).should eq [0_i64, 5_i64, 6_i64]
    end

    it "accepts negative values" do
      enum_decl = Parser.parse("enum E\n  A = -2\n  B\nend\n").items.first.as(EnumDecl)
      enum_decl.members.map(&.value).should eq [-2_i64, -1_i64]
    end

    it "rejects bad enums" do
      expect_raises(ParseError, "an enum needs at least one member") { Parser.parse("enum E\nend\n") }
      expect_raises(ParseError, "duplicate enum member A") { Parser.parse("enum E\n  A\n  A\nend\n") }
      expect_raises(ParseError, "only members are allowed in an enum body") { Parser.parse("enum E\n  A\n  def f\n  end\nend\n") }
    end

    it "parses when .red? as a PredicatePattern" do
      program = Parser.parse("actor Main\n  def self.new(env : Env)\n    case 1\n    when .red? then 1\n    end\n  end\nend\n")
      pattern = program.items[0].as(TypeDecl).methods[0].body.as(Array(Expr))[0].as(Case).whens[0].patterns[0]
      pattern.as(PredicatePattern).name.should eq "red?"
    end

    it "parses Colour::Red as an EnumRef" do
      ref = expr("Colour::Red").as(EnumRef)
      {ref.enum_name, ref.member}.should eq({"Colour", "Red"})
    end
  end

  describe "messages" do
    it "parses on as a message handler and <~ as a post" do
      program = Parser.parse("actor A\n  on go(n : U8)\n    self <~ go(n)\n    @out <~ print(\"x\")\n  end\nend\n")
      m = program.items[0].as(TypeDecl).methods[0]
      m.kind.should eq "be"
      body = m.body || raise "no body"
      first = body[0].as(Call)
      {first.name, first.post, first.parens, first.recv.class}.should eq({"go", true, true, SelfRef})
      body[1].as(Call).recv.should be_a IVarRef
    end

    it "rejects be, a post without a name, and a post with a block" do
      bad = {
        "use \"collections\"\n"                                               => "1:1: `use` is written `require` in Sparkle",
        "actor A\n  be go\n  end\nend\n"                                      => "2:3: `be` is written `on` in Sparkle",
        "class C\n  def f\n    x <~ 1\n  end\nend\n"                          => "3:10: expected a message name after `<~` but found '1'",
        "class C\n  def f\n    x <~ go do |y|\n    end\n  end\nend\n"         => "3:10: a posted message takes no block",
        "class C\n  def f(a : A)\n    expects (a <~ go) == nil\n  end\nend\n" => "3:16: a contract cannot post a message",
      }
      bad.each do |source, message|
        expect_raises(ParseError) { Parser.parse(source) }.try { |e| "#{e.line}:#{e.col}: #{e.message}" }.should eq message
      end
    end
  end

  describe "inline-only declarations" do
    it "parses a module, a block's types and forall" do
      program = Parser.parse("module Enumerable(A)\n  def map(&block : A -> B) : Array(B) forall B\n  end\n\n  def each_pair(&block : A, USize -> Nil)\n  end\nend\n")
      decl = program.items[0].as(TypeDecl)
      decl.kind.should eq "module"
      map, pair = decl.methods
      map.forall.should eq ["B"]
      map.block.try { |block| {block.name, block.inputs.map { |type| PonyType.to_sparkle(type) }, block.output.try { |type| PonyType.to_sparkle(type) }} }.should eq({"block", ["A"], "B"})
      pair.block.try(&.inputs.size).should eq 2
      pair.forall.should be_empty
    end
  end

  describe "accessors" do
    body = ->(lines : String) { Parser.parse("class A\n#{lines}\nend\n").items[0].as(TypeDecl) }

    it "gives a getter a field and a method returning this->T" do
      decl = body.call("  getter name : String")
      decl.fields.map(&.name).should eq ["name"]
      decl.methods.map(&.name).should eq ["name"]
      ret = decl.methods[0].ret.as(ArrowType)
      ret.left.as(NamedType).name.should eq "this"
      ret.right.as(NamedType).name.should eq "String"
      decl.methods[0].body.should_not be_nil
    end

    it "names a getter? method with a question mark" do
      decl = body.call("  getter? done : Bool")
      decl.fields.map(&.name).should eq ["done"]
      decl.methods.map(&.name).should eq ["done?"]
    end

    it "gives a setter a method taking value" do
      decl = body.call("  setter name : String")
      decl.methods.map(&.name).should eq ["name="]
      decl.methods[0].params.map(&.name).should eq ["value"]
      decl.methods[0].params[0].type.as(NamedType).name.should eq "String"
    end

    it "gives property a getter and a setter" do
      body.call("  property name : String").methods.map(&.name).should eq ["name", "name="]
      body.call("  property? done : Bool").methods.map(&.name).should eq ["done?", "done="]
    end

    it "declares several names, each with its own init" do
      decl = body.call("  getter x : Int32, y : Int32 = 1")
      decl.fields.map(&.name).should eq ["x", "y"]
      decl.fields[0].init.should be_nil
      decl.fields[1].init.should_not be_nil
      decl.methods.map(&.name).should eq ["x", "y"]
    end

    it "takes the type from a field declared above" do
      decl = body.call("  @w : Float64\n  getter w\n  setter w")
      decl.fields.size.should eq 1
      decl.methods.map(&.name).should eq ["w", "w="]
      decl.methods[1].params[0].type.as(NamedType).name.should eq "Float64"
    end

    it "rejects an untyped accessor with no field" do
      expect_raises(ParseError, "`getter w` needs a type, `getter w : Type`, or a field @w declared above it") { body.call("  getter w") }
    end

    it "takes a field declared twice with one type as one field" do
      ["  @w : Float64 = 1.5\n  getter w : Float64", "  getter w : Float64\n  @w : Float64 = 1.5"].each do |text|
        fields = body.call(text).fields.select { |field| field.name == "w" }
        fields.size.should eq 1
        fields[0].init.should be_a FloatLit
      end
    end

    it "rejects a field declared twice with two types or two values" do
      expect_raises(ParseError, "@w is already declared, as `Float64`") { body.call("  @w : Float64\n  getter w : Float32") }
      expect_raises(ParseError, "@w is given a value twice") { body.call("  @w : Float64 = 1.0\n  getter w : Float64 = 2.0") }
    end

    it "names as! for as" do
      expect_raises(ParseError, "`x.as(T)` can fail, so write `x.as!(T)`") { body.call("  def f(x : Int32?)\n    x.as(Int32)\n  end") }
    end

    it "rejects a name ending in ? or !" do
      expect_raises(ParseError, "an accessor's name cannot end in `?` or `!`; write `getter? done`") { body.call("  getter done? : Bool") }
    end

    it "rejects a setter in a class val" do
      expect_raises(ParseError, "a class val cannot change its fields, so it has no setters; write `getter`") { Parser.parse("class val A\n  property n : Int32\nend\n") }
      Parser.parse("class val A\n  getter n : Int32\nend\n")
    end

    it "keeps getter an ordinary name outside a type body" do
      Parser.parse("class A\n  def getter\n    1\n  end\n  def f\n    getter = 1\n    getter + 2\n  end\nend\n")
      Parser.parse("class A\n  def f(getter : Int32)\n    getter\n  end\nend\n")
    end
  end

  it "says a keyword cannot name a method" do
    expect_raises(ParseError, "`next` is a keyword, so it cannot name a method: choose another name") { Parser.parse("class A\n  def next\n    1\n  end\nend\n") }
    expect_raises(ParseError, "`next` is a keyword, so it cannot name a method: choose another name") { Parser.parse("actor A\n  on next\n  end\nend\n") }
    expect_raises(ParseError, "`end` is a keyword") { Parser.parse("class A\n  def end\n  end\nend\n") }
  end

  it "takes an empty literal's type from a comparison, and asks for it elsewhere" do
    Parser.parse("class A\n  def f(xs : Array(Int32)) : Bool\n    xs == [] || [] != xs || xs == {}\n  end\nend\n")
    expect_raises(ParseError, "an empty array literal needs 'of Type'") { Parser.parse("class A\n  def f\n    xs = []\n  end\nend\n") }
    expect_raises(ParseError, "an empty array literal needs 'of Type'") { Parser.parse("class A\n  def f\n    g([])\n  end\nend\n") }
  end
end
