require "./token"
require "./lexer"
require "./ast"

module Sparkle
  # Recursive-descent parser producing a `Program`. Raises `ParseError`.
  class Parser
    TYPE_KINDS  = %w[class actor struct primitive trait interface module]
    TERMINATORS = %w[end else elsif when in rescue ensure]
    BINARY_PREC = {
      "||" => 1, "&&" => 2,
      "==" => 3, "!=" => 3, "<" => 3, "<=" => 3, ">" => 3, ">=" => 3, "is" => 3, "isnt" => 3,
      "|" => 4, "^" => 4, "&" => 5,
      "<<" => 6, ">>" => 6,
      "+" => 7, "-" => 7, "&+" => 7, "&-" => 7,
      "*" => 8, "/" => 8, "%" => 8, "&*" => 8,
    }
    OP_ASSIGN       = {"+=" => "+", "-=" => "-", "*=" => "*", "/=" => "/", "%=" => "%", "&+=" => "&+", "&-=" => "&-", "&*=" => "&*"}
    OPERATOR_METHOD = %w[+ - * / % == != < <= > >= << >> & | ^]

    @i = 0
    @destructured = 0
    @caps = [] of CapUse

    def self.parse(source : String) : Program
      new(Lexer.new(source).tokenize, source.lines).parse_program
    end

    @clause : String? = nil
    @spec : Node? = nil
    @untyped = [] of {Expr, String}
    @depth = 0
    @checkpoint_depth = -1

    # `lines` is the source, for the text of contract clauses.
    def initialize(@tokens : Array(Token), @lines : Array(String) = [] of String)
    end

    def parse_program : Program
      items = [] of Node
      loop do
        skip_separators
        break if tok.kind.eof?
        items << parse_toplevel
      end
      no_untyped
      Program.new(items, @caps).tap(&.spec = @spec)
    end

    # Parses a token stream that holds exactly one expression (string
    # interpolation).
    # The statements in `source`, which Sparkle wrote.
    def self.statements(source : String) : Array(Expr)
      new(Lexer.new(source, internal: true).tokenize).statements
    end

    def parse_standalone : Expr
      skip_separators
      e = parse_expr
      skip_separators
      error("unexpected #{tok} in interpolation") unless tok.kind.eof?
      no_untyped
      e
    end

    private def tok : Token
      @tokens[@i]
    end

    private def peek(n = 1) : Token
      @tokens[Math.min(@i + n, @tokens.size - 1)]
    end

    private def advance : Token
      t = @tokens[@i]
      @i += 1 if @i < @tokens.size - 1
      t
    end

    private def error(msg : String, t : Token = tok) : NoReturn
      raise ParseError.new(msg, t.line, t.col)
    end

    # Notes what `t` is, for the formatter.
    private def note(t : Token, role : Role) : Token
      t.role = role
      t
    end

    private def accept_op(s : String) : Bool
      return false unless tok.op?(s)
      advance
      true
    end

    private def accept_kw(s : String) : Bool
      return false unless tok.kw?(s)
      advance
      true
    end

    private def expect_op(s : String) : Token
      error("inside a call or a literal, a `rescue` needs its own parentheses, as in `f((xs[0]! rescue 0), 1)`") if tok.kw?("rescue") && s.in?(")", "]", "}")
      error("expected '#{s}' but found #{tok}") unless tok.op?(s)
      advance
    end

    private def expect_kw(s : String) : Token
      error("expected '#{s}' but found #{tok}") unless tok.kw?(s)
      note(tok, :close) if s == "end"
      advance
    end

    private def expect_kind(kind : Kind, what : String) : Token
      error("`#{tok.text}` is a keyword and cannot be a name") if kind.ident? && tok.kind.kw? && what.ends_with?("name")
      error("expected #{what} but found #{tok}") unless tok.kind == kind
      advance
    end

    private def skip_nl : Nil
      while tok.kind.newline?
        advance
      end
    end

    private def skip_separators : Nil
      while tok.kind.newline? || tok.op?(";")
        advance
      end
    end

    private def cap_use(position : String, cap : String, t : Token) : Nil
      @caps << CapUse.new(position, cap, t.line, t.col)
    end

    DECLARATORS = {"var", "let", "const"}

    # Says where a constant goes, for a value declared outside every type.
    private def no_toplevel_value(t : Token) : Nil
      name = DECLARATORS.includes?(t.text) ? peek : t
      after = DECLARATORS.includes?(t.text) ? peek(2) : peek
      return unless (name.kind.const? || name.kind.ident?) && (after.op?("=") || after.op?(":"))
      error("a constant belongs to a type: write `#{name.text.upcase} = …` inside one, as in `primitive Config`, and read it as `Config::#{name.text.upcase}`", t)
    end

    # Says that a first assignment declares a local, for `var x = 1`.
    private def no_declarator(t : Token) : Nil
      return unless DECLARATORS.includes?(t.text) && peek.kind.ident? && (peek(2).op?("=") || peek(2).op?(":"))
      error("a local needs no `#{t.text}`: its first assignment declares it, as in `#{peek.text} = …`", t)
    end

    # Says how to loop, for `for x in xs`.
    private def no_for(t : Token) : Nil
      return unless t.text == "for" && t.kind.ident? && peek.kind.ident? && (peek(2).kw?("in") || peek(2).op?(","))
      error("Sparkle has no `for`: write `xs.each do |#{peek.text}| … end`, where `xs` is the collection or range, as in `(0...n).each`", t)
    end

    private def parse_toplevel : Node
      t = tok
      error("`use` is written `require` in Sparkle", t) if t.kw?("use")
      if t.kw?("require")
        advance
        s = expect_kind(Kind::Str, "a string")
        RequireDecl.new(t.line, t.col, plain_string(s))
      elsif t.kw?("alias")
        advance
        name = expect_kind(Kind::Const, "a type name").text
        expect_op("=")
        AliasDecl.new(t.line, t.col, name, parse_type)
      elsif t.kw?("enum") && peek.kind.const?
        parse_enum
      elsif t.kind.kw? && TYPE_KINDS.includes?(t.text)
        parse_type_decl
      elsif SPEC_WORDS.includes?(t.text) && t.kind.ident?
        parse_spec
      else
        no_toplevel_value(t)
        error("expected a type declaration (class, actor, ...) but found #{t}")
      end
    end

    SPEC_WORDS = {"describe", "context", "it", "pending"}

    # `describe` with what it holds, or `it` or `pending` with its body.
    private def parse_spec : Node
      word = advance
      parens = accept_op("(")
      name = if word.text.in?("describe", "context") && tok.kind.const?
               start = tok
               parse_type
               clause_text(start).rchop(')')
             else
               plain_string(expect_kind(Kind::Str, "a name in quotes, as in `#{word.text} \"adds two numbers\" do`"))
             end
      expect_op(")") if parens
      return spec_case(word, name) if word.text.in?("it", "pending")
      note(expect_kw("do"), :open)
      items = [] of Node
      loop do
        skip_separators
        if tok.kw?("end")
          expect_kw("end")
          break
        end
        unless SPEC_WORDS.includes?(tok.text) && tok.kind.ident?
          error("a `describe` holds only `it` and `describe`: write what an example needs inside its `it`, and a class or a `require` outside the `describe`")
        end
        items << parse_spec
      end
      SpecGroup.new(word.line, word.col, name, items).tap { |group| @spec ||= group }
    end

    private def spec_case(word : Token, name : String) : SpecCase
      pending = word.text == "pending"
      if pending && !tok.kw?("do") && !tok.op?("{")
        return SpecCase.new(word.line, word.col, name, [] of Expr, nil, true, word.line).tap { |item| @spec ||= item }
      end
      error("expected `do` but found #{tok}") unless tok.kw?("do") || tok.op?("{")
      block = parse_block
      error("an `it` takes one parameter at most, the actor to tell when it is done: `do |done|`", word) if block.params.size > 1
      item = SpecCase.new(word.line, word.col, name, block.body, block.params.first?.try(&.name), pending, @tokens[@i - 1].line)
      @spec ||= item
      item
    end

    # `should matcher(args)` after the subject `e`.
    private def parse_expectation(e : Expr, word : Token) : Expr
      matcher = expect_kind(Kind::Ident, "a matcher, as in `x.should eq(3)`,")
      args = [] of Expr
      texts = [] of String
      if tok.op?("(") && !tok.space_before?
        advance
        skip_nl
        until tok.op?(")")
          start = tok
          args << parse_expr
          texts << clause_text(start)
          skip_nl
          break unless accept_op(",")
          skip_nl
        end
        expect_op(")")
      elsif value_follows?
        error("a matcher's argument goes in parentheses: `#{matcher.text}(…)`")
      end
      args.each { |arg| typed_by_comparison(arg) } if matcher.text == "eq"
      Expectation.new(e.line, e.col, e, word.text == "should_not", matcher.text, args, texts).tap { |found| @spec ||= found }
    end

    private def parse_enum : EnumDecl
      kw = note(advance, :open)
      name = expect_kind(Kind::Const, "an enum name").text
      members = [] of EnumMember
      next_value = 0_i64
      loop do
        skip_separators
        t = tok
        if t.kw?("end")
          error("an enum needs at least one member") if members.empty?
          expect_kw("end")
          break
        end
        error("only members are allowed in an enum body") unless t.kind.const?
        error("duplicate enum member #{t.text}") if members.any? { |member| member.name == t.text }
        advance
        value = next_value
        if accept_op("=")
          value = parse_enum_value
        end
        members << EnumMember.new(t.line, t.col, t.text, value)
        next_value = value + 1
        error("only members are allowed in an enum body") unless tok.kind.newline? || tok.op?(";")
      end
      EnumDecl.new(kw.line, kw.col, name, members)
    end

    private def parse_enum_value : Int64
      note(tok, :prefix) if negative = tok.op?("-")
      accept_op("-")
      t = tok
      error("expected an integer literal but found #{t}") unless t.kind.int?
      advance
      value = t.text.delete('_').to_i64?(prefix: true) || error("expected an integer literal but found #{t}", t)
      negative ? -value : value
    end

    private def string_parts(t : Token) : Array(StrPart)
      t.parts || error("string token has no parts", t)
    end

    private def plain_string(t : Token) : String
      parts = string_parts(t)
      error("interpolation is not allowed here", t) unless parts.all?(String)
      parts.join
    end

    private def parse_type_decl : TypeDecl
      kw = note(advance, :open)
      cap = nil
      if tok.kind.ident? && CAPABILITIES.includes?(tok.text) && peek.kind.const?
        cap = tok.text
        cap_use("type declaration", cap, tok)
        advance
      end
      name = expect_kind(Kind::Const, "a type name").text
      tparams = [] of TypeParam
      tparams = parse_type_params if tok.op?("(") && !tok.space_before?
      decl = TypeDecl.new(kw.line, kw.col, kw.text, cap, name, tparams, [] of TypeNode, [] of Field, [] of Method)
      loop do
        skip_separators
        t = tok
        if t.kw?("end")
          expect_kw("end")
          break
        elsif t.kw?("include")
          advance
          decl.includes << parse_type
        elsif t.kw?("maintains")
          error("`maintains` must come before the fields and methods of #{kw.text} #{name}", t) unless decl.fields.empty? && decl.methods.empty?
          decl.maintains.concat(parse_clause)
        elsif parse_data_member(decl)
        elsif t.kw?("be")
          error("`be` is written `on` in Sparkle", t)
        elsif t.kw?("def") || t.kw?("on") || t.kw?("abstract")
          decl.methods << parse_method
        elsif t.text == "trusted" && t.kind.ident? && peek.kind.kw?
          decl.methods << parse_trusted
        else
          error("Sparkle has no `#{t.text}`: a name that starts with `_`, as in `def _name`, is private to its package", t) if {"private", "protected"}.includes?(t.text)
          error("unexpected #{t} in #{kw.text} body")
        end
      end
      add_maintained_constructor(decl)
      decl
    end

    # A type with `maintains` and no constructor gets an empty `def self.new`,
    # so its rule is checked, and proved, after the default constructor too.
    private def add_maintained_constructor(decl : TypeDecl) : Nil
      first = decl.maintains.first? || return
      return unless Contracts::WITH_STATE.includes?(decl.kind) && decl.methods.none? { |method| method.self_recv && method.name == "new" } && decl.fields.all?(&.init)
      decl.methods.unshift(Method.new(first.line, first.col, "def", nil, true, "new", [] of Param, nil, [] of Expr, first.line, first.col))
    end

    private def parse_type_params : Array(TypeParam)
      expect_op("(")
      list = [] of TypeParam
      loop do
        skip_nl
        n = expect_kind(Kind::Const, "a type parameter name")
        constraint = nil
        if accept_op(":")
          constraint = tok.kw?("alias") ? parse_cap_type : parse_type
        end
        list << TypeParam.new(n.line, n.col, n.text, constraint)
        skip_nl
        break unless accept_op(",")
      end
      expect_op(")")
      list
    end

    private def parse_field : Field
      t = advance
      error("an instance variable needs a type: '@#{t.text} : Type'", t) unless tok.op?(":")
      advance
      type = parse_type
      init = accept_op("=") ? parse_expr : nil
      Field.new(t.line, t.col, t.text, type, init)
    end

    # Adds `field` to `decl`. A field may be declared again with the same
    # type, as `@a : T` and `getter a : T`, and is one field, which starts
    # as the declaration that has a value says.
    private def add_field(decl : TypeDecl, field : Field) : Nil
      i = decl.fields.index { |each| each.name == field.name } || return decl.fields << field
      first = decl.fields[i]
      type, again = {first, field}.map { |each| each.type.try { |declared| PonyType.to_sparkle(declared) } }
      raise ParseError.new("@#{field.name} is already declared, as `#{type}`", field.line, field.col) if type != again
      raise ParseError.new("@#{field.name} is given a value twice", field.line, field.col) if first.init && field.init
      decl.fields[i] = Field.new(first.line, first.col, first.name, first.type, first.init || field.init)
    end

    # A field, accessor or constant at the current token, added to `decl`;
    # false when the token starts none of them.
    private def parse_data_member(decl : TypeDecl) : Bool
      t = tok
      if t.kind.inst_var?
        add_field(decl, parse_field)
      elsif t.kind.ident? && ACCESSORS.includes?(t.text) && peek.kind.ident?
        parse_accessors(decl)
      elsif t.kind.const? && (peek.op?("=") || peek.op?(":"))
        error("write a constant's name in capitals, as Crystal does: `#{t.text.upcase}`", t) unless Rules.constant_name?(t.text)
        decl.constants << parse_constant
      else
        return false
      end
      true
    end

    # `NAME = value` or `NAME : T = value`.
    private def parse_constant : Constant
      t = advance
      type = accept_op(":") ? parse_type : nil
      error("a constant needs a value: `#{t.text} : T = value`", t) unless accept_op("=")
      Constant.new(t.line, t.col, t.text, parse_expr, type)
    end

    ACCESSORS = {"getter", "getter?", "setter", "property", "property?"}

    # `getter a : T, b : U = v` and the like: a field for each typed name and
    # the methods the word asks for, added to `decl`.
    private def parse_accessors(decl : TypeDecl) : Nil
      t = advance
      word = t.text
      error("a #{decl.kind} val cannot change its fields, so it has no setters; write `getter`", t) if decl.cap == "val" && !word.starts_with?("getter")
      loop do
        n = expect_kind(Kind::Ident, "a field name")
        error("an accessor's name cannot end in `?` or `!`; write `getter? #{n.text.rchop}`", n) if n.text.ends_with?('?') || n.text.ends_with?('!')
        type = if accept_op(":")
                 declared = parse_type
                 init = accept_op("=") ? parse_expr : nil
                 add_field(decl, Field.new(n.line, n.col, n.text, declared, init))
                 declared
               else
                 decl.fields.find { |field| field.name == n.text }.try(&.type) ||
                   error("`#{word} #{n.text}` needs a type, `#{word} #{n.text} : Type`, or a field @#{n.text} declared above it", n)
               end
        decl.methods.concat(accessor_methods(word, n, type))
        break unless accept_op(",")
        skip_nl
      end
    end

    private def accessor_methods(word : String, n : Token, type : TypeNode) : Array(Method)
      methods = [] of Method
      unless word == "setter"
        name = word.ends_with?('?') ? "#{n.text}?" : n.text
        ret = ArrowType.new(n.line, n.col, NamedType.new(n.line, n.col, "this"), type)
        body = [IVarRef.new(n.line, n.col, n.text)] of Expr
        methods << Method.new(n.line, n.col, "def", nil, false, name, [] of Param, ret, body, n.line, n.col)
      end
      unless word.starts_with?("getter")
        param = Param.new(n.line, n.col, "value", type, nil)
        body = [Assign.new(n.line, n.col, IVarRef.new(n.line, n.col, n.text), Ident.new(n.line, n.col, "value"), nil)] of Expr
        methods << Method.new(n.line, n.col, "def", nil, false, "#{n.text}=", [param], nil, body, n.line, n.col)
      end
      methods
    end

    private def cap_follows? : Bool
      return false unless tok.kind.ident? && CAPABILITIES.includes?(tok.text)
      n = peek
      return true if n.kind.ident? || n.kw?("self")
      n.kind.op? && !["=", "(", ":", ".", ","].includes?(n.text)
    end

    private def no_initialize(name : String, at : Token, kind : String, self_recv : Bool) : Nil
      return if name != "initialize" || kind != "def" || self_recv
      raise ParseError.new("a constructor is written `def self.new(…)`, not Crystal's `def initialize(…)`; call it as `Type.new(…)`", at.line, at.col)
    end

    # `trusted def …`, which must state a clause.
    private def parse_trusted : Method
      word = note(advance, :lead)
      error("a message handler cannot be `trusted`, as it has no `guarantees`: let it call a `trusted def`", word) if tok.kw?("on")
      error("an abstract method cannot be `trusted`: it has no body to trust. Mark the `def` that has one", word) if tok.kw?("abstract")
      error("`trusted` must come before `def`", word) unless tok.kw?("def")
      m = parse_method
      m.trusted = true
      error("a `trusted` method needs a contract: say what it leaves true, as in `guarantees result <= 6`", word) if m.expects.empty? && m.guarantees.empty?
      m
    end

    private def parse_method : Method
      start = advance
      kind = start.text == "on" ? "be" : start.text
      bodiless = kind == "abstract"
      if bodiless
        kind = tok.kw?("on") ? "be" : "abstract"
        error("expected 'def' or 'on' but found #{tok}") unless tok.kw?("def") || tok.kw?("on")
        advance
      else
        note(start, :open)
      end
      cap = nil
      if kind != "be" && cap_follows?
        cap = tok.text
        cap_use("def", cap, tok)
        advance
      end
      self_recv = false
      if tok.kw?("self") && peek.op?(".")
        self_recv = true
        advance
        advance
      end
      nt = tok
      name = parse_method_name
      no_initialize(name, nt, kind, self_recv)
      params, block = tok.op?("(") ? parse_params : {[] of Param, nil}
      ret = nil
      if accept_op(":")
        ret = parse_type
      end
      forall = [] of String
      if tok.kind.ident? && tok.text == "forall"
        advance
        loop do
          forall << expect_kind(Kind::Const, "a type name after `forall`").text
          break unless accept_op(",")
        end
      end
      body, expects, guarantees = bodiless ? {nil, *parse_abstract_clauses} : parse_method_body
      Method.new(start.line, start.col, kind, cap, self_recv, name, params, ret, body, nt.line, nt.col, expects, guarantees, block, forall)
    end

    # The clauses on the lines after an abstract method, which has no `end`.
    private def parse_abstract_clauses : {Array(Clause), Array(Clause)}
      start = @i
      skip_separators
      return parse_method_clauses(abstract_method: true) if method_clause?(tok)
      @i = start
      {[] of Clause, [] of Clause}
    end

    private def parse_method_clauses(abstract_method : Bool = false) : {Array(Clause), Array(Clause)}
      expects = [] of Clause
      guarantees = [] of Clause
      places = [] of Clause
      while tok.kw?("expects")
        note(tok, :under) if abstract_method
        expects.concat(parse_clause)
      end
      while tok.kw?("guarantees")
        note(tok, :under) if abstract_method
        guarantees.concat(parse_clause)
      end
      error("`expects` must come before `guarantees`") if tok.kw?("expects")
      while tok.kw?("modifies")
        note(tok, :under) if abstract_method
        places.concat(parse_clause)
      end
      error("`#{tok.text}` must come before `modifies`") if method_clause?(tok)
      guarantees << listed(places) unless places.empty?
      {expects, guarantees}
    end

    private def method_clause?(t : Token) : Bool
      t.kw?("expects") || t.kw?("guarantees") || t.kw?("modifies")
    end

    # The places that a method's `modifies` lines list, as one clause.
    private def listed(places : Array(Clause)) : Clause
      first = places.first
      places.each { |clause| place(clause) }
      Clause.new(first.line, first.col, first.kind, Places.new(first.line, first.col, places.map(&.cond)), places.join(", ", &.text))
    end

    # `clause` must name a field, a parameter, or a slot of one.
    private def place(clause : Clause) : Nil
      e = clause.cond
      return if Places.name(e)
      return if e.is_a?(Index) && Places.name(e.recv) && e.args.size == 1 && !e.bang && !e.nilable
      message = "`modifies` lists fields, as `@count`, arrays, as `@slots` or the parameter `xs`, and slots, as `@slots[i]`, not `#{clause.text}`"
      message += "; write the slot without `#{e.bang ? "!" : "?"}`" if e.is_a?(Index) && (e.bang || e.nilable)
      raise ParseError.new(message, clause.line, clause.col)
    end

    # A method's statements, `expects` and `guarantees`, up to its `end`.
    private def parse_method_body : {Array(Expr), Array(Clause), Array(Clause)}
      error(Rules.one_line_def(@lines[tok.line - 1]?.try(&.[0, tok.col - 1].strip))) if tok.op?("=")
      skip_separators
      expects, guarantees = parse_method_clauses
      at = tok
      body = parse_stmts
      body = [parse_handlers(at, body)] of Expr if tok.kw?("rescue") || tok.kw?("ensure")
      expect_kw("end")
      {body, expects, guarantees}
    end

    # One clause line: its word, then conditions separated by commas.
    private def parse_clause : Array(Clause)
      kw = advance
      if tok.op?("(") && !tok.space_before?
        error("a clause is not a call: write `#{kw.text} cond, cond`, without parentheses or a message; each condition is reported with its own text")
      end
      clauses = [] of Clause
      loop do
        skip_nl
        start = tok
        @clause = kw.text
        cond = begin
          parse_expr
        ensure
          @clause = nil
        end
        clauses << Clause.new(start.line, start.col, kw.text, cond, clause_text(start))
        break unless accept_op(",")
      end
      error("unexpected #{tok}") unless tok.kind.newline? || tok.op?(";") || at_terminator?
      skip_separators
      clauses
    end

    # The source of the condition from `start` to the current token, on one
    # line and without comments.
    private def clause_text(start : Token) : String
      return "" if @lines.empty?
      first = @tokens.rindex!(@i - 1, &.same?(start))
      words = @tokens[first...@i].reject(&.kind.newline?)
      words.chunk_while { |a, b| a.line == b.line }.join(' ') do |line|
        @lines[line.first.line - 1][(line.first.col - 1)...(line.last.col - 1 + line.last.stop - line.last.start)]
      end
    end

    private def parse_method_name : String
      t = tok
      case t.kind
      when Kind::Ident
        advance
        if tok.op?("=") && !tok.space_before? && peek.op?("(")
          note(advance, :suffix)
          return t.text + "="
        end
        t.text
      when Kind::Op
        if t.text == "["
          advance
          expect_op("]")
          if (tok.op?("!") || tok.op?("=")) && !tok.space_before?
            return "[]" + note(advance, :suffix).text
          end
          "[]"
        elsif OPERATOR_METHOD.includes?(t.text)
          advance
          t.text
        else
          error("expected a method name but found #{t}")
        end
      when Kind::Kw
        error("`#{t.text}` is a keyword, so it cannot name a method: choose another name")
      else
        error("expected a method name but found #{t}")
      end
    end

    # The parameters, and a last `&name : A, B -> C`, the block's.
    private def parse_params : {Array(Param), BlockParam?}
      note(expect_op("("), :params)
      list = [] of Param
      block = nil
      skip_nl
      until tok.op?(")")
        if tok.op?("&")
          block = parse_block_param
          skip_nl
          break
        end
        n = expect_kind(Kind::Ident, "a parameter name")
        type = nil
        if accept_op(":")
          type = parse_type
        end
        default = accept_op("=") ? parse_expr : nil
        list << Param.new(n.line, n.col, n.text, type, default)
        skip_nl
        break unless accept_op(",")
        skip_nl
      end
      expect_op(")")
      {list, block}
    end

    # `&block : A, USize -> B`; the types are optional, as `&block` alone.
    private def parse_block_param : BlockParam
      amp = note(advance, :prefix)
      n = expect_kind(Kind::Ident, "a block name after `&`")
      inputs = [] of TypeNode
      output = nil
      if accept_op(":")
        until tok.op?("->")
          inputs << parse_type_atom
          break unless accept_op(",")
        end
        expect_op("->")
        output = parse_type unless tok.op?(")")
      end
      BlockParam.new(amp.line, amp.col, n.text, inputs, output)
    end

    # --- types -----------------------------------------------------------

    def parse_type : TypeNode
      type = parse_type_union
      if tok.kind.ident? && ALL_CAPS.includes?(tok.text)
        error("write the capability first: `#{tok.text} #{PonyType.to_sparkle(type)}`", tok)
      end
      type
    end

    private def parse_type_union : TypeNode
      first = parse_type_isect
      return first unless tok.op?("|")
      types = [first]
      while accept_op("|")
        types << parse_type_isect
      end
      UnionType.new(first.line, first.col, types)
    end

    private def parse_type_isect : TypeNode
      first = parse_type_arrow
      return first unless tok.op?("&")
      types = [first]
      while accept_op("&")
        types << parse_type_arrow
      end
      IsectType.new(first.line, first.col, types)
    end

    private def parse_type_arrow : TypeNode
      left = parse_type_atom
      if tok.op?("->")
        note(advance, :viewpoint)
        return ArrowType.new(left.line, left.col, left, parse_type_arrow)
      end
      left
    end

    private def parse_type_atom : TypeNode
      t = tok
      node = if t.op?("(")
               advance
               inner = parse_type
               error("a tuple type is written with braces: `{A, B}`, not `(A, B)`") if tok.op?(",")
               expect_op(")")
               inner
             elsif t.op?("{")
               advance
               types = [parse_type]
               while accept_op(",")
                 types << parse_type
               end
               expect_op("}")
               TupleType.new(t.line, t.col, types)
             elsif t.kind.ident? && t.text == "this"
               advance
               NamedType.new(t.line, t.col, "this")
             elsif t.kind.ident? && ALL_CAPS.includes?(t.text)
               parse_cap_type
             elsif t.kind.const?
               error("a tuple type is written with braces: `{A, B}`, not `Tuple(A, B)`") if t.text == "Tuple" && peek.op?("(")
               parse_named_type(nil)
             else
               error("expected a type but found #{t}")
             end
      if tok.op?("?") && !tok.space_before?
        q = note(advance, :suffix)
        node = UnionType.new(node.line, node.col, [node, NamedType.new(q.line, q.col, "Nil")] of TypeNode)
      end
      node
    end

    private def parse_cap_type : TypeNode
      t = advance
      cap_use("type", t.text, t)
      return CapType.new(t.line, t.col, t.text) if tok.op?("->")
      eph = nil
      if (tok.op?("^") || tok.op?("!")) && !tok.space_before?
        eph = note(advance, :suffix).text
      end
      if tok.kind.const?
        n = parse_named_type(t.text)
        case n
        when NamedType then n.eph = eph || n.eph
        when ProcType  then n.eph = eph || n.eph
        end
        n
      else
        CapType.new(t.line, t.col, t.text)
      end
    end

    private def parse_named_type(cap : String?) : TypeNode
      t = expect_kind(Kind::Const, "a type name")
      args = [] of TypeNode
      error("type arguments go in parentheses, as in Crystal: `#{t.text}(…)`, not `#{t.text}[…]`") if tok.op?("[") && !tok.space_before?
      if tok.op?("(") && !tok.space_before?
        advance
        skip_nl
        until tok.op?(")")
          args << parse_type
          skip_nl
          break unless accept_op(",")
          skip_nl
        end
        expect_op(")")
      end
      eph = nil
      if (tok.op?("^") || tok.op?("!")) && !tok.space_before?
        eph = note(advance, :suffix).text
      end
      if t.text == "Proc" && !args.empty?
        return ProcType.new(t.line, t.col, args[0...-1], args.last, cap, eph)
      end
      NamedType.new(t.line, t.col, t.text, args, cap, eph)
    end

    # --- statements ------------------------------------------------------

    private def at_terminator? : Bool
      tok.kind.eof? || (tok.kind.kw? && TERMINATORS.includes?(tok.text)) || tok.op?("}")
    end

    protected def statements : Array(Expr)
      parse_stmts
    end

    private def parse_stmts : Array(Expr)
      stmts = [] of Expr
      @depth += 1
      loop do
        skip_separators
        break if at_terminator?
        parsed = parse_stmt
        stmts.concat(parsed)
        unless tok.kind.newline? || tok.op?(";") || at_terminator? || parsed.last?.is_a?(Checkpoint)
          error("unexpected #{tok}")
        end
        no_dead_code(parsed.last?)
      end
      stmts
    ensure
      @depth -= 1
    end

    # Rejects a statement after `last`, when that leaves for good.
    private def no_dead_code(last : Expr?) : Nil
      word = case last
             when Return      then "return"
             when Break       then "break"
             when Next        then "next"
             when Raise       then "raise"
             when Unreachable then "unreachable"
             else                  return
             end
      skip_separators
      error("this can never run: `#{word}` on line #{last.line} always leaves first") unless at_terminator? || tok.kw?("maintains")
    end

    # A statement; a multiple assignment gives several.
    private def parse_stmt : Array(Expr)
      t = tok
      no_declarator(t)
      no_for(t)
      error("`#{t.text}` must open a `def` or an `on`, before its body") if method_clause?(t)
      return [checkpoint] of Expr if t.kw?("maintains") && @depth == @checkpoint_depth
      error("`maintains` must open a type, before its fields and methods, or stand at the top level of a loop's or block's body") if t.kw?("maintains")
      error("`#{t.text}` is a keyword and cannot be a name") if t.kind.kw? && (peek.op?("=") || peek.op?(":") || peek.op?(",") || (OP_ASSIGN.has_key?(peek.text) && peek.kind.op?))
      e = if t.kind.ident? && peek.op?(":")
            advance
            advance
            type = parse_type
            expect_op("=")
            Assign.new(t.line, t.col, Ident.new(t.line, t.col, t.text), parse_expr, type)
          else
            parse_expr
          end
      stmts = tok.op?(",") ? multiple_assign(e) : [e] of Expr
      while tok.kw?("rescue") || tok.kw?("if") || tok.kw?("unless")
        m = advance
        if m.kw?("rescue")
          error("`rescue` cannot follow a multiple assignment: rescue each value first, or use `begin … rescue … end`", m) if stmts.size > 1
          stmts = [rescued(stmts[0], parse_ternary)] of Expr
          next
        end
        cond = parse_expr
        stmts = [If.new(stmts[0].line, stmts[0].col, cond, stmts, nil, m.text == "unless", false, true)] of Expr
      end
      stmts
    end

    # `e rescue other`. In an assignment to a variable or a `return` it is
    # the value that is rescued: `x = v rescue other` is
    # `x = (v rescue other)`. `a[i]! = v` and `a.x = v` are calls, rescued
    # whole.
    private def rescued(e : Expr, other : Expr) : Expr
      case e
      when Assign, OpAssign
        unless e.target.is_a?(Ident | IVarRef)
          raise ParseError.new("this `rescue` covers the whole assignment, so its value would be dropped: put the value in parentheses, as in `a[i] = (v rescue 0)`", other.line, other.col) if other.is_a?(IntLit | FloatLit | StrLit | CharLit | BoolLit)
          return Begin.new(e.line, e.col, [e] of Expr, [other] of Expr, nil)
        end
        e.value = rescued(e.value, other)
      when Return, Break, Next
        value = e.value || return Begin.new(e.line, e.col, [e] of Expr, [other] of Expr, nil)
        e.value = rescued(value, other)
      else return Begin.new(e.line, e.col, [e] of Expr, [other] of Expr, nil)
      end
      e
    end

    # `a, b = x, y` evaluates every value into a temporary, then assigns;
    # `a, b = v` assigns `v[0]`, `v[1]` from one temporary.
    private def multiple_assign(first : Expr) : Array(Expr)
      targets = [first] of Expr
      while tok.op?(",")
        advance
        skip_nl
        targets << parse_ternary
      end
      targets.each { |target| check_target(target) }
      expect_op("=")
      skip_nl
      values = [parse_ternary]
      while tok.op?(",")
        advance
        skip_nl
        values << parse_ternary
      end
      @destructured += 1
      tag = "spk_d#{@destructured}"
      if values.size == 1
        at = {values[0].line, values[0].col}
        holder = Ident.new(*at, tag)
        reads = targets.map_with_index do |target, k|
          Assign.new(target.line, target.col, target, Index.new(target.line, target.col, Ident.new(*at, tag), [IntLit.new(*at, k.to_s, nil)] of Expr, true), nil).as(Expr)
        end
        reads.last.as(Assign).multiple = true
        return [Assign.new(*at, holder, values[0], nil).as(Expr)].concat(reads)
      end
      raise ParseError.new("#{targets.size} targets but #{values.size} values", first.line, first.col) unless values.size == targets.size
      temps = values.map_with_index { |value, k| Assign.new(value.line, value.col, Ident.new(value.line, value.col, "#{tag}_#{k + 1}"), value, nil).as(Expr) }
      assigns = targets.map_with_index do |target, k|
        read = Consume.new(values[k].line, values[k].col, Ident.new(values[k].line, values[k].col, "#{tag}_#{k + 1}"))
        Assign.new(target.line, target.col, target, Paren.new(read.line, read.col, read), nil).as(Expr)
      end
      assigns.last.as(Assign).multiple = true
      temps.concat(assigns)
    end

    def parse_expr : Expr
      left = parse_ternary
      t = tok
      error("a contract cannot assign", t) if @clause && (t.op?("=") || (t.kind.op? && OP_ASSIGN.has_key?(t.text)))
      if t.op?("=")
        check_target(left)
        advance
        skip_nl
        return Assign.new(left.line, left.col, left, parse_expr, nil)
      elsif t.kind.op? && (op = OP_ASSIGN[t.text]?)
        check_target(left)
        advance
        skip_nl
        return OpAssign.new(left.line, left.col, left, op, parse_expr)
      end
      left
    end

    private def check_target(e : Expr) : Nil
      ok = case e
           when Ident, IVarRef, Index, FieldRead then true
           when Call                             then !e.recv.nil? && e.args.empty? && !e.parens && e.block.nil?
           else                                       false
           end
      raise ParseError.new("invalid assignment target", e.line, e.col) unless ok
    end

    private def parse_ternary : Expr
      cond = parse_range
      if tok.op?("?")
        advance
        skip_nl
        a = parse_ternary
        skip_nl
        expect_op(":")
        skip_nl
        b = parse_ternary
        return Ternary.new(cond.line, cond.col, cond, a, b)
      end
      cond
    end

    private def parse_range : Expr
      left = parse_binary(1)
      if tok.op?("..") || tok.op?("...")
        op = advance
        right = parse_binary(1)
        return RangeLit.new(left.line, left.col, left, right, op.text == "...")
      end
      left
    end

    private def binary_op : {String, Int32}?
      t = tok
      return unless t.kind.op? || t.kw?("is") || t.kw?("isnt")
      prec = BINARY_PREC[t.text]?
      prec ? {t.text, prec} : nil
    end

    private def parse_binary(min : Int32) : Expr
      left = parse_unary
      while (info = binary_op) && info[1] >= min
        advance
        skip_nl
        right = parse_binary(info[1] + 1)
        typed_by_comparison(left, right) if info[0].in?("==", "!=")
        left = nil_test(info[0], left, right) || Binary.new(left.line, left.col, info[0], left, right)
      end
      left
    end

    # `x == nil` as `x.nil?` and `x != nil` as `!x.nil?`, which narrow `x`;
    # nil for any other comparison.
    private def nil_test(op : String, left : Expr, right : Expr) : Expr?
      return unless op.in?("==", "!=") && left.is_a?(NilLit) != right.is_a?(NilLit)
      subject = left.is_a?(NilLit) ? right : left
      test = Call.new(left.line, left.col, subject, "nil?", [] of Expr, [] of NamedArg, nil, false, left.line, left.col)
      op == "==" ? test : Unary.new(left.line, left.col, "!", test)
    end

    private def parse_unary : Expr
      t = tok
      if t.op?("!")
        note(advance, :prefix)
        Unary.new(t.line, t.col, "!", parse_unary)
      elsif t.op?("-")
        note(advance, :prefix)
        n = tok
        if (n.kind.int? || n.kind.float?) && !n.space_before?
          advance
          text = "-" + n.text
          lit = n.kind.int? ? IntLit.new(t.line, t.col, text, n.suffix) : FloatLit.new(t.line, t.col, text, n.suffix)
          parse_postfix(lit)
        else
          Unary.new(t.line, t.col, "-", parse_unary)
        end
      elsif t.kw?("consume")
        advance
        target = parse_unary
        unless target.is_a?(Ident) || target.is_a?(IVarRef) || target.is_a?(FieldRead)
          raise ParseError.new("`consume` takes a local's name or a field: a call's result is already fresh, so assign it directly, as in `key : val String = s.lower`", t.line, t.col)
        end
        Consume.new(t.line, t.col, target)
      elsif t.op?("&.")
        advance
        n = advance
        error("expected a method name after '&.'", n) unless n.kind.ident? || n.kind.kw?
        AmpMethod.new(t.line, t.col, n.text)
      else
        parse_postfix(parse_primary)
      end
    end

    private def number(t : Token) : Expr
      if t.kind.int?
        IntLit.new(t.line, t.col, t.text, t.suffix)
      else
        FloatLit.new(t.line, t.col, t.text, t.suffix)
      end
    end

    private def parse_postfix(e : Expr) : Expr
      loop do
        t = tok
        if t.op?(".")
          e = parse_member(e)
        elsif t.op?("<~")
          e = parse_post(e)
        elsif t.op?("[") && !t.space_before?
          e = parse_index(e)
        elsif t.op?("(") && !t.space_before? && e.is_a?(Ident)
          call = parse_call_rest(nil, Token.new(Kind::Ident, e.name, e.line, e.col))
          e = call
        elsif (t.kw?("do") || t.op?("{")) && callish?(e)
          blk = parse_block
          c = e.is_a?(Ident) ? Call.new(e.line, e.col, nil, e.name, [] of Expr, [] of NamedArg, nil, false, e.line, e.col) : e.as(Call)
          c.block = blk
          e = check_block(c)
        else
          break
        end
      end
      e
    end

    private def parse_member(e : Expr) : Expr
      advance
      n = advance
      return FieldRead.new(e.line, e.col, e, n.text) if n.kind.inst_var?
      error("expected a method name after '.' but found #{n}", n) unless n.kind.ident? || n.kind.const? || n.kind.kw?
      if n.kind.const? && e.is_a?(TypeRef) && (type = e.type).is_a?(NamedType)
        error("a type's member or constant is read with `::`: `#{type.name}::#{n.text}`, not `#{type.name}.#{n.text}`", n)
      end
      error("`x.as(T)` can fail, so write `x.as!(T)`; to test the type first, use `case x`, then `when y : T`", n) if n.text == "as" && tok.op?("(") && !tok.space_before?
      return parse_expectation(e, n) if n.text.in?("should", "should_not") && tok.kind.ident?
      parse_call_rest(e, n)
    end

    private def parse_index(e : Expr) : Expr
      advance
      skip_nl
      args = [] of Expr
      until tok.op?("]")
        args << parse_expr
        skip_nl
        break unless accept_op(",")
        skip_nl
      end
      expect_op("]")
      if e.is_a?(TypeRef) && !args.empty? && args.all?(TypeRef)
        name = e.type.as?(NamedType).try(&.name) || "Type"
        raise ParseError.new("type arguments go in parentheses, as in Crystal: `#{name}(…)`, not `#{name}[…]`", e.line, e.col)
      end
      bang = false
      nilable = false
      if tok.op?("!") && !tok.space_before?
        note(advance, :suffix)
        bang = true
      elsif tok.op?("?") && !tok.space_before?
        note(advance, :suffix)
        nilable = true
      end
      Index.new(e.line, e.col, e, args, bang, nilable)
    end

    private def callish?(e : Expr) : Bool
      case e
      when Ident then true
      when Call  then e.block.nil?
      else            false
      end
    end

    # Parses arguments and an optional block after a method name token `n`.
    # `recv <~ name(args)`: a message posted to `recv`.
    private def parse_post(recv : Expr) : Expr
      arrow = advance
      error("a contract cannot post a message", arrow) if @clause
      skip_nl
      n = expect_kind(Kind::Ident, "a message name after `<~`")
      call = parse_call_rest(recv, n)
      error("`<~` takes a message name and its arguments", arrow) unless call.is_a?(Call)
      error("a posted message takes no block", n) if call.block
      call.parens = true
      call.post = true
      call
    end

    private def parse_call_rest(recv : Expr?, n : Token) : Expr
      args = [] of Expr
      named = [] of NamedArg
      parens = false
      if tok.op?("(") && !tok.space_before?
        parens = true
        advance
        if n.text == "as!"
          error("'as!' needs a receiver", n) unless recv
          type = parse_type
          expect_op(")")
          return AsCast.new(recv.line, recv.col, recv, type)
        end
        skip_nl
        parse_call_args(args, named)
        expect_op(")")
      end
      block = nil
      if tok.kw?("do") || tok.op?("{")
        block = parse_block
      end
      line = recv ? recv.line : n.line
      col = recv ? recv.col : n.col
      check_block(Call.new(line, col, recv, n.text, args, named, block, parens, n.line, n.col))
    end

    private def parse_call_args(args : Array(Expr), named : Array(NamedArg)) : Nil
      until tok.op?(")")
        if tok.kind.ident? && peek.op?(":") && !peek.space_before?
          nt = advance
          note(advance, :named)
          skip_nl
          named << NamedArg.new(nt.line, nt.col, nt.text, parse_expr)
        else
          args << parse_expr
        end
        skip_nl
        break unless accept_op(",")
        skip_nl
      end
    end

    private def parse_block : Lambda
      t = advance
      brace = t.op?("{")
      note(t, brace ? Role::Brace : Role::Open)
      params = [] of Param
      if tok.op?("|")
        note(advance, :bar_open)
        until tok.op?("|")
          n = expect_kind(Kind::Ident, "a block parameter name")
          params << Param.new(n.line, n.col, n.text, nil, nil)
          raise ParseError.new("a block's parameter takes its type from the method it is given to: write `|#{n.text}|`", tok.line, tok.col) if tok.op?(":")
          break unless accept_op(",")
        end
        note(expect_op("|"), :bar_close)
      end
      clauses, body = loop_body
      if brace
        expect_op("}")
      else
        expect_kw("end")
      end
      Lambda.new(t.line, t.col, params, body, brace, clauses)
    end

    # A loop's or block's body: the `maintains` lines that open it, and its
    # statements, among which one checkpoint may stand at the top level.
    private def loop_body : {Array(Clause), Array(Expr)}
      clauses = loop_clauses
      outer = @checkpoint_depth
      @checkpoint_depth = @depth + 1
      body = begin
        parse_stmts
      ensure
        @checkpoint_depth = outer
      end
      check_checkpoint(clauses, body)
      {clauses, body}
    end

    # Consecutive `maintains` lines after statements, as one checkpoint.
    private def checkpoint : Checkpoint
      t = tok
      clauses = [] of Clause
      while tok.kw?("maintains")
        clauses.concat(parse_clause)
      end
      Checkpoint.new(t.line, t.col, clauses)
    end

    # A body has one group of clauses, and no `next` before a checkpoint.
    private def check_checkpoint(clauses : Array(Clause), body : Array(Expr)) : Nil
      points = body.select(Checkpoint)
      first = points.first? || return
      if !clauses.empty? || points.size > 1
        at = points.size > 1 ? points[1] : first
        raise ParseError.new("a body has one group of `maintains` lines: at its top, or after statements, not both", at.line, at.col)
      end
      body[0...body.index!(first)].each do |stmt|
        if jump = own_next(stmt)
          raise ParseError.new("`next` before a `maintains` skips its check: move the `maintains` above the `next`, or test the condition in an `if`", jump.line, jump.col)
        end
      end
    end

    # A `next` in `e` that ends the body `e` stands in, not a nested loop's
    # or block's.
    private def own_next(e : Expr) : Next?
      return e if e.is_a?(Next)
      return if e.is_a?(While) || e.is_a?(Lambda)
      found = nil
      if e.is_a?(Call)
        ([e.recv].compact + e.args + e.named.map(&.value)).each { |child| found ||= own_next(child) }
        return found
      end
      Walk.map_children(e) do |child|
        found ||= own_next(child)
        child
      end
      found
    end

    # The `maintains` lines that open a loop's body.
    private def loop_clauses : Array(Clause)
      skip_separators
      clauses = [] of Clause
      while tok.kw?("maintains")
        clauses.concat(parse_clause)
      end
      clauses
    end

    # A block's `maintains` cannot name the block's parameters, which are
    # the same at both checks of a run.
    private def check_block(call : Call) : Call
      block = call.block || return call
      names = block.params.map(&.name).to_set
      block.maintains.each do |clause|
        Walk.find(clause.cond) do |e|
          if e.is_a?(Ident) && names.includes?(e.name)
            raise ParseError.new("a block's `maintains` cannot name its parameter `#{e.name}`: it is checked before and after each run; to name it, write the `maintains` after the run's statements", e.line, e.col)
          end
          false
        end
      end
      call
    end

    # --- primaries -------------------------------------------------------

    private def parse_primary : Expr
      t = tok
      case t.kind
      when Kind::Int, Kind::Float
        advance
        number(t)
      when Kind::Str
        advance
        parse_string(t)
      when Kind::Char
        advance
        CharLit.new(t.line, t.col, t.text)
      when Kind::Ident
        return parse_contract_word(t) if @clause && (t.text == "result" || (t.text == "old" && peek.op?("(") && !peek.space_before?))
        advance
        Ident.new(t.line, t.col, t.text)
      when Kind::InstVar
        advance
        IVarRef.new(t.line, t.col, t.text)
      when Kind::Const
        parse_const_ref
      when Kind::Kw
        parse_keyword
      when Kind::Op
        parse_op_primary
      else
        error("unexpected #{t}")
      end
    end

    # `old(expr)` or `result`, which only `guarantees` may use.
    private def parse_contract_word(t : Token) : Expr
      error("`#{t.text}` is only allowed in `guarantees` and `modifies`", t) unless @clause.in?("guarantees", "modifies")
      advance
      return ResultRef.new(t.line, t.col) if t.text == "result"
      expect_op("(")
      skip_nl
      inner = parse_expr
      skip_nl
      expect_op(")")
      Old.new(t.line, t.col, inner)
    end

    private def parse_string(t : Token) : Expr
      parts = [] of String | Expr
      string_parts(t).each do |part|
        case part
        in String
          parts << part
        in Array(Token)
          parts << Parser.new(part).parse_standalone
        end
      end
      StrLit.new(t.line, t.col, parts)
    end

    private def parse_const_ref : Expr
      return parse_enum_ref if tok.kind.const? && peek.op?("::") && peek(2).kind.const?
      t = advance
      args = [] of TypeNode
      if tok.op?("(") && !tok.space_before?
        advance
        skip_nl
        until tok.op?(")")
          args << parse_type
          skip_nl
          break unless accept_op(",")
          skip_nl
        end
        expect_op(")")
      end
      TypeRef.new(t.line, t.col, NamedType.new(t.line, t.col, t.text, args))
    end

    private def parse_enum_ref : Expr
      t = advance
      advance
      member = advance
      EnumRef.new(t.line, t.col, t.text, member.text)
    end

    private def parse_op_primary : Expr
      t = tok
      case t.text
      when "("
        advance
        skip_nl
        e = parse_expr
        while !@clause && accept_kw("rescue")
          e = rescued(e, parse_ternary)
        end
        skip_nl
        error("a tuple is written with braces: `{a, b}`, not `(a, b)`") if tok.op?(",")
        expect_op(")")
        Paren.new(t.line, t.col, e)
      when "["
        advance
        skip_nl
        elems = [] of Expr
        until tok.op?("]")
          elems << parse_expr
          skip_nl
          break unless accept_op(",")
          skip_nl
        end
        expect_op("]")
        of_type = nil
        if accept_kw("of")
          of_type = parse_type
        end
        array = ArrayLit.new(t.line, t.col, elems, of_type)
        @untyped << {array.as(Expr), "an empty array literal needs 'of Type'"} if elems.empty? && of_type.nil?
        array
      when "{"
        parse_brace(t)
      else
        error("unexpected #{t}")
      end
    end

    # Lets a side of `==` be, or hold, an empty literal without its type,
    # which it takes from the other side.
    private def typed_by_comparison(*sides : Expr) : Nil
      sides.each do |e|
        @untyped.reject! { |(literal, _)| literal.same?(e) }
        case e
        when ArrayLit then e.elems.each { |each| typed_by_comparison(each) }
        when TupleLit then e.items.each { |each| typed_by_comparison(each) }
        when HashLit  then e.values.each { |each| typed_by_comparison(each) }
        end
      end
    end

    # Raises at the first empty literal whose type nothing gives.
    private def no_untyped : Nil
      @untyped.first?.try { |(literal, message)| raise ParseError.new(message, literal.line, literal.col) }
    end

    # A tuple, `{a, b}`, or a hash, `{k => v, …}` or `{} of K => V`.
    private def parse_brace(t : Token) : Expr
      advance
      skip_nl
      if accept_op("}")
        key_type, value_type = parse_hash_types || {nil, nil}
        hash = HashLit.new(t.line, t.col, [] of Expr, [] of Expr, key_type, value_type)
        @untyped << {hash.as(Expr), "an empty hash literal needs 'of K => V'"} unless key_type
        return hash
      end
      first = parse_expr
      skip_nl
      return parse_hash(t, first) if accept_op("=>")
      items = [first] of Expr
      while accept_op(",")
        skip_nl
        items << parse_expr
        skip_nl
      end
      expect_op("}")
      TupleLit.new(t.line, t.col, items)
    end

    private def parse_hash(t : Token, first : Expr) : HashLit
      skip_nl
      keys = [first] of Expr
      values = [parse_expr] of Expr
      skip_nl
      while accept_op(",")
        skip_nl
        break if tok.op?("}")
        keys << parse_expr
        skip_nl
        expect_op("=>")
        skip_nl
        values << parse_expr
        skip_nl
      end
      expect_op("}")
      key_type, value_type = parse_hash_types || {nil, nil}
      HashLit.new(t.line, t.col, keys, values, key_type, value_type)
    end

    private def parse_hash_types : {TypeNode, TypeNode}?
      return unless accept_kw("of")
      key_type = parse_type
      expect_op("=>")
      {key_type, parse_type}
    end

    private def parse_keyword : Expr
      t = tok
      case t.text
      when "self"
        advance
        SelfRef.new(t.line, t.col)
      when "nil"
        advance
        NilLit.new(t.line, t.col)
      when "true", "false"
        advance
        BoolLit.new(t.line, t.col, t.text == "true")
      when "if", "unless"
        note(advance, :open)
        parse_if(t, t.text == "unless")
      when "while", "until"
        note(advance, :open)
        cond = parse_expr
        clauses, body = loop_body
        expect_kw("end")
        While.new(t.line, t.col, cond, body, t.text == "until", clauses)
      when "case"
        parse_case
      when "begin"
        parse_begin
      when "raise"
        advance
        error("'raise' takes no argument", tok) unless tok.kind.newline? || tok.kw?("if") || tok.kw?("unless") || at_terminator? || tok.op?(";")
        Raise.new(t.line, t.col)
      when "unreachable"
        advance
        error("a contract states what holds; `unreachable` belongs in a method's body", t) if @clause
        Unreachable.new(t.line, t.col)
      when "return", "break", "next"
        parse_jump(t)
      when "yield"
        advance
        Yield.new(t.line, t.col, parse_yield_args)
      when "recover"
        parse_recover
      else
        error("unexpected #{t}")
      end
    end

    private def parse_recover : Expr
      t = advance
      cap = nil
      if tok.kind.ident? && CAPABILITIES.includes?(tok.text)
        cap = tok.text
        cap_use("recover", cap, tok)
        advance
      end
      note(expect_kw("do"), :open)
      body = parse_stmts
      expect_kw("end")
      Recover.new(t.line, t.col, cap, body)
    end

    # `yield(a, b)`, `yield a, b` or a bare `yield`.
    private def parse_yield_args : Array(Expr)
      args = [] of Expr
      if tok.op?("(") && !tok.space_before?
        advance
        skip_nl
        named = [] of NamedArg
        parse_call_args(args, named)
        expect_op(")")
        error("`yield` takes no named arguments", tok) unless named.empty?
      elsif value_follows?
        args << parse_expr
        while accept_op(",")
          args << parse_expr
        end
      end
      args
    end

    # `return`, `break` or `next`, with its value if one follows.
    private def parse_jump(t : Token) : Expr
      advance
      value = value_follows? ? parse_expr : nil
      case t.text
      when "return" then Return.new(t.line, t.col, value)
      when "break"  then Break.new(t.line, t.col, value)
      else               Next.new(t.line, t.col, value)
      end
    end

    private def value_follows? : Bool
      !(tok.kind.newline? || tok.kind.eof? || tok.kw?("if") || tok.kw?("unless") || at_terminator? || tok.op?(";") || tok.op?(")") || tok.op?("]") || tok.op?("}") || tok.op?(","))
    end

    private def accept_else : Bool
      accept_middle("else")
    end

    # Takes the word `s`, which divides a block.
    private def accept_middle(s : String) : Bool
      note(tok, :middle) if tok.kw?(s)
      accept_kw(s)
    end

    private def parse_if(start : Token, negate : Bool, is_elsif : Bool = false) : If
      cond = parse_expr
      accept_kw("then")
      body = parse_stmts
      else_body = nil
      if tok.kw?("elsif")
        e = note(advance, :middle)
        else_body = [parse_if(e, false, true).as(Expr)]
        return If.new(start.line, start.col, cond, body, else_body, negate, is_elsif)
      elsif accept_else
        else_body = parse_stmts
      end
      expect_kw("end")
      If.new(start.line, start.col, cond, body, else_body, negate, is_elsif)
    end

    # `case x` with `when` branches, or Crystal's exhaustive form with `in`
    # on every branch.
    private def parse_case : Expr
      t = note(advance, :open)
      skip_separators
      return parse_conditions(t) if tok.kw?("when")
      subject = parse_expr
      error("write `in` on each branch, as Crystal does: `case x`, then `in Red`") if tok.kw?("in")
      skip_separators
      word = tok.kw?("in") ? "in" : "when"
      other = word == "in" ? "when" : "in"
      whens = [] of When
      while tok.kw?(word)
        w = note(advance, :middle)
        pats = [parse_pattern]
        while accept_op(",")
          skip_nl
          pats << parse_pattern
        end
        accept_kw("then")
        whens << When.new(w.line, w.col, pats, parse_stmts)
        error("a `case` uses `when` on every branch, or `in` on every branch, not both") if tok.kw?(other)
      end
      error("expected 'when' or 'in' but found #{tok}") if whens.empty?
      exhaustive = word == "in"
      else_body = nil
      if tok.kw?("else")
        error("a `case` with `in` branches covers every case, so it has no `else`") if exhaustive
        accept_else
        else_body = parse_stmts
      end
      expect_kw("end")
      Case.new(t.line, t.col, subject, whens, else_body, exhaustive)
    end

    # `case` with no subject, whose `when`s hold conditions: the first that
    # is true runs, as in an `if` with `elsif`s.
    private def parse_conditions(start : Token) : If
      note(advance, :middle)
      cond = parse_expr
      while accept_op(",")
        skip_nl
        cond = Binary.new(cond.line, cond.col, "||", cond, parse_expr)
      end
      accept_kw("then")
      body = parse_stmts
      else_body = nil
      if tok.kw?("when")
        else_body = [parse_conditions(tok).as(Expr)]
        return If.new(start.line, start.col, cond, body, else_body, false, true)
      end
      else_body = parse_stmts if accept_else
      expect_kw("end")
      If.new(start.line, start.col, cond, body, else_body, false, true)
    end

    private def parse_pattern : Expr
      t = tok
      if t.op?("{")
        advance
        items = [parse_pattern]
        while accept_op(",")
          items << parse_pattern
        end
        expect_op("}")
        TuplePattern.new(t.line, t.col, items)
      elsif t.op?(".") && peek.kind.ident?
        advance
        PredicatePattern.new(t.line, t.col, advance.text)
      elsif t.kind.ident? && peek.op?(":")
        advance
        advance
        TypePattern.new(t.line, t.col, t.text, parse_type)
      else
        parse_ternary
      end
    end

    private def parse_begin : Expr
      t = note(advance, :open)
      handled = parse_handlers(t, parse_stmts)
      expect_kw("end")
      only = handled.body[0] if handled.rescue_body.nil? && handled.ensure_body.nil? && handled.body.size == 1
      only.is_a?(Begin) ? only : handled
    end

    # `body` with the `rescue` and `ensure` that follow it, if any.
    private def parse_handlers(at : Token, body : Array(Expr)) : Begin
      rescue_body = parse_stmts if accept_middle("rescue")
      ensure_body = parse_stmts if accept_middle("ensure")
      Begin.new(at.line, at.col, body, rescue_body, ensure_body)
    end
  end
end
