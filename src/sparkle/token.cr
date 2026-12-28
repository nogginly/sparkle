module Sparkle
  enum Kind
    Ident
    Const
    InstVar
    Int
    Float
    Str
    Char
    Kw
    Op
    Newline
    EOF
  end

  alias StrPart = String | Array(Token)

  # What a token is, where its text alone does not say. The parser notes it
  # for the formatter.
  enum Role
    # The word that starts a block, up to its `Close`, an `end`.
    Open
    Close
    # `else`, `when`, `rescue` and others that divide a block.
    Middle
    # A sign, `!` or `&` before what it applies to.
    Prefix
    # `?`, `!`, `^` or `=` right after what it belongs to.
    Suffix
    # The colon of a named argument.
    Named
    # The bars around a block's parameters.
    BarOpen
    BarClose
    # The brace of a block, not of a tuple or a hash.
    Brace
    # The arrow of a viewpoint, `this->A`.
    Viewpoint
    # The parenthesis of a method's parameters.
    Params
    # The word of a clause on an abstract method.
    Under
    # A word before a method's `def`, on its line.
    Lead
  end

  # A comment, from its `#` to the end of its line; `start` is its index in
  # the source.
  record Comment, text : String, line : Int32, start : Int32

  # A lexical token. `parts` is set for strings (literal text and interpolated
  # token streams); `suffix` is set for numbers with a Crystal type suffix.
  class Token
    getter kind : Kind
    getter text : String
    getter line : Int32
    getter col : Int32
    getter? space_before : Bool
    property parts : Array(StrPart)?
    property suffix : String?
    property role : Role?
    # The token's place in the source: its first character, and the one after
    # its last.
    property start = 0
    property stop = 0

    def initialize(@kind, @text, @line, @col, @space_before = false)
    end

    def op?(s : String) : Bool
      @kind.op? && @text == s
    end

    def kw?(s : String) : Bool
      @kind.kw? && @text == s
    end

    def to_s(io : IO) : Nil
      io << (@kind.newline? ? "end of line" : @kind.eof? ? "end of file" : "'#{@text}'")
    end
  end

  class ParseError < Exception
    getter line : Int32
    getter col : Int32

    def initialize(message : String, @line : Int32, @col : Int32)
      super(message)
    end
  end
end
