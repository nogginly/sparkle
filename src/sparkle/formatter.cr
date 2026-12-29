require "./parser"

module Sparkle
  # Lays out Sparkle source in one way, by moving its own tokens: no word is
  # written afresh, and the author's line breaks stay.
  class Formatter
    # The formatted source is not the same program, which is a fault in the
    # formatter.
    class Fault < Exception
    end

    INDENT = 2

    # Blocks whose lines stand under their first word after `x = `.
    ALIGNED = %w[if unless case begin while until]
    ASSIGN  = ["="] + Parser::OP_ASSIGN.keys
    TYPES   = %w[class actor struct primitive trait interface module enum]
    HEADERS = %w[if unless while until elsif when in case]

    # Words that are always apart from a bracket after them.
    APART = HEADERS + %w[then else is isnt rescue expects guarantees maintains modifies do begin of]
    GLUE  = %w[. :: .. ...]

    # Something open: a block, up to its `end` or `}`, or a bracket.
    private class Frame
      # The indentation of the line that closes it, of what it holds, and of
      # the element or statement being laid out.
      getter base : Int32
      getter inner : Int32
      property element : Int32
      # The column that a condition's next lines start at.
      property header : Int32? = nil
      getter token : Token?
      getter line : Int32
      getter? bracket : Bool
      # Whether nothing stands in it yet, or since its last `else` or `when`.
      property? empty = true
      # Whether a `case` has no branch yet.
      property? waiting = false
      # Whether the last item of a type or file is a definition; nil before
      # the first.
      property defined : Bool? = nil

      def initialize(@base, @inner, @element, @token = nil, @line = 0, @bracket = false)
      end

      def items? : Bool
        opener = @token || return true
        opener.kind.kw? && TYPES.includes?(opener.text)
      end
    end

    # A line of output; `text` has no indentation.
    private class Line
      property indent : Int32
      property text = ""
      property comment : String? = nil
      property? blank : Bool
      # The first token's line-up partner in `text`: the index of the `=` of
      # a constant, of the `then` of a `when`, or of the `=>` of a pair.
      property mark : {Symbol, Int32}? = nil
      getter first : Token?
      getter frame : Frame
      property pairs = 0

      def initialize(@indent, @blank, @first, @frame)
      end

      def column : Int32
        last = text.rindex('\n')
        last ? text.size - last - 1 : indent + text.size
      end

      def note? : Bool
        @first.nil?
      end
    end

    @tokens : Array(Token)
    @comments : Array(Comment)
    @chars : Array(Char)
    @program : Program
    @lines = [] of Line
    @frames = [] of Frame
    @prev : Token? = nil
    @prev_line = 0
    @line_base = 0

    # The formatted `source`. Raises `ParseError` if it does not parse, and
    # `Fault` if the result would not be the same program.
    def self.format(source : String) : String
      new(source).format
    end

    def initialize(@source : String)
      lexer = Lexer.new(@source)
      @tokens = lexer.tokenize
      @comments = lexer.comments
      @chars = @source.chars
      @program = Parser.new(@tokens, @source.lines).parse_program
      @frames << Frame.new(0, 0, 0)
    end

    def format : String
      fresh = true
      waiting = @comments.dup
      @tokens.each do |token|
        while (comment = waiting.first?) && comment.start < token.start
          note(waiting.shift, token, fresh)
        end
        if token.kind.newline?
          fresh = true
        elsif !token.kind.eof?
          put(token, fresh)
          fresh = false
        end
      end
      waiting.each { |comment| note(comment, @tokens.last, true) }
      line_up
      check(@lines.join { |line| written(line) })
    end

    # --- the tokens ------------------------------------------------------

    private def put(token : Token, fresh : Bool) : Nil
      text = @chars[token.start...token.stop].join
      if @lines.empty? || token.line > @prev_line
        start_line(token, fresh)
      elsif space?(@prev, token)
        @lines.last.text += " "
      end
      mark(token)
      close(token) if closes?(token)
      divide if token.role.try(&.middle?)
      open(token) if opens?(token)
      @lines.last.text += text
      after(token)
      @prev = token
      @prev_line = token.line + text.count('\n')
    end

    private def start_line(token : Token, fresh : Bool) : Nil
      top = @frames.last
      blank = token.line > last_line + 1 && !@lines.empty?
      indent = indentation(token, fresh, top)
      if closes?(token) || token.role.try(&.middle?)
        blank = false
      elsif fresh || first_in?(top)
        blank = false if top.empty? && !after_note?
        blank = apart?(token, top) || blank
        top.empty = false
      end
      @line_base = indent
      @lines << Line.new(indent, blank, token, top)
    end

    private def indentation(token : Token, fresh : Bool, top : Frame) : Int32
      return top.base if closes?(token)
      if token.role.try(&.middle?)
        top.element = top.base
      elsif token.role.try(&.under?)
        top.element = top.inner + INDENT
      elsif fresh || first_in?(top)
        top.header = nil
        top.element = top.inner
      elsif operand?(token, top)
        top.element
      else
        top.header || top.element + INDENT
      end
    end

    # Whether `token` goes on with a sum, or the like, that has its own lines
    # in the bracket `top`: its operands stand in one column.
    private def operand?(token : Token, top : Frame) : Bool
      last = @prev || return false
      return false if !top.bracket? || top.element != top.inner || token.op?(".")
      last.kind.op? && !last.text.in?(".", ")", "]", "}")
    end

    # Whether the next token starts an element of the bracket `top`, or
    # comes right after its first word.
    private def first_in?(top : Frame) : Bool
      last = @prev || return true
      top.token.same?(last) || (top.bracket? && last.op?(","))
    end

    # Whether a blank line goes above the item that `token` starts: a method
    # with a body and a type stand apart from their neighbours. A comment
    # right above the item goes with it.
    private def apart?(token : Token, top : Frame) : Bool
      return false if !top.items? || token.role.try(&.under?)
      defined = token.role.try { |role| role.open? || role.lead? } || false
      before = top.defined
      top.defined = defined
      return false if before.nil? || !(defined || before)
      first = @lines.size
      while first > 0 && @lines[first - 1].note? && @lines[first - 1].frame.same?(top)
        first -= 1
        return false if @lines[first].blank?
      end
      return true if first == @lines.size
      @lines[first].blank = true
      false
    end

    private def after_note? : Bool
      @lines.last?.try(&.note?) || false
    end

    private def opens?(token : Token) : Bool
      role = token.role
      role.try(&.open?) || role.try(&.brace?) || bracket?(token)
    end

    private def bracket?(token : Token) : Bool
      token.op?("(") || token.op?("[") || token.op?("{")
    end

    private def closes?(token : Token) : Bool
      token.role.try(&.close?) || token.op?(")") || token.op?("]") || token.op?("}")
    end

    private def open(token : Token) : Nil
      base = @line_base
      base = @lines.last.column if aligned?(token)
      bracket = bracket?(token) && !token.role.try(&.brace?)
      frame = Frame.new(base, base + INDENT, base, token, token.line, bracket)
      frame.waiting = token.kw?("case")
      @frames << frame
    end

    private def aligned?(token : Token) : Bool
      last = @prev || return false
      token.kind.kw? && ALIGNED.includes?(token.text) && last.line == token.line && last.kind.op? && ASSIGN.includes?(last.text)
    end

    private def close(token : Token) : Nil
      frame = @frames.pop
      @line_base = frame.base if frame.line != token.line
    end

    private def divide : Nil
      @frames.last.waiting = false
      @frames.last.empty = true
    end

    # A condition's next lines stand under its first word.
    private def after(token : Token) : Nil
      role = token.role || return
      return unless (role.open? || role.middle?) && token.kind.kw? && HEADERS.includes?(token.text)
      @frames.last.header = @lines.last.column + 1
    end

    # Notes a place in the line that lines up with the lines around it.
    private def mark(token : Token) : Nil
      line = @lines.last
      first = line.first || return
      top = @frames.last
      if token.op?("=") && first.same?(@prev) && first.kind.const? && top.items?
        line.mark = {:constant, line.text.size}
      elsif token.kw?("then") && first.role.try(&.middle?) && !first.kw?("elsif") && line.frame.same?(top)
        line.mark = {:branch, line.text.size}
      elsif token.op?("=>") && top.bracket? && line.frame.same?(top)
        line.pairs += 1
        line.mark = {:pair, line.text.size}
      elsif first.kw?("else") && first.same?(@prev)
        line.mark = {:branch, line.text.size}
      end
    end

    # --- comments --------------------------------------------------------

    # A comment after code stays on its line. One on a line of its own is
    # indented as the line below it, or as the body above it when that line
    # ends or divides a block.
    private def note(comment : Comment, following : Token, fresh : Bool) : Nil
      if comment.line == @prev_line && !@lines.empty?
        @lines.last.comment = comment.text
        return
      end
      top = @frames.last
      above = @lines.last?
      blank = comment.line > last_line + 1 && !@lines.empty? && !(top.empty? && !above.try(&.note?))
      line = Line.new(comment_indentation(following, fresh, top), blank, nil, top)
      line.text = comment.text
      @lines << line
      @note_line = comment.line
      top.empty = false unless top.items? && top.defined.nil?
    end

    @note_line = 0

    private def last_line : Int32
      Math.max(@prev_line, @note_line)
    end

    private def comment_indentation(following : Token, fresh : Bool, top : Frame) : Int32
      return top.base if top.waiting?
      return top.inner if following.kind.eof? || closes?(following) || following.role.try(&.middle?)
      return top.inner + INDENT if following.role.try(&.under?)
      return top.inner if fresh || top.bracket?
      top.header || top.element + INDENT
    end

    # --- space -----------------------------------------------------------

    # Whether a space goes between two tokens of a line.
    private def space?(before : Token?, token : Token) : Bool
      return false unless before
      around_role(before, token).try { |space| return space }
      return true if before.kind.op? && before.text.in?(",", ";")
      return false if token.kind.op? && token.text.in?(",", ";", ")", "]")
      return false if before.kind.op? && before.text.in?("(", "[", "&.")
      return before.role.try(&.brace?) && !token.op?("}") || false if before.op?("{")
      return in_block?(token) if token.op?("}")
      return before.kind.kw? && APART.includes?(before.text) if token.op?(".")
      return false if glue?(before) || glue?(token)
      return bracket_apart?(before, token) if token.op?("(") || token.op?("[")
      true
    end

    # The space that a token's role asks for, if it does.
    private def around_role(before : Token, token : Token) : Bool?
      return before.op?("-") && (token.kind.int? || token.kind.float?) && token.space_before? if before.role.try(&.prefix?)
      return false if before.role.try(&.bar_open?) || before.role.try(&.viewpoint?)
      case token.role
      when Role::Suffix, Role::Named, Role::BarClose, Role::Viewpoint, Role::Params then false
      end
    end

    private def in_block?(token : Token) : Bool
      @frames.last.token.try(&.role).try(&.brace?) || false
    end

    private def glue?(token : Token) : Bool
      token.kind.op? && GLUE.includes?(token.text)
    end

    # `f (x)` is not `f(x)`, so what the author wrote stays, except after a
    # word that takes no argument list and after an operator.
    private def bracket_apart?(before : Token, token : Token) : Bool
      return true if before.kind.kw? && APART.includes?(before.text)
      return true if before.kind.op? && before.role.nil? && !")]}".includes?(before.text)
      token.space_before?
    end

    # --- columns ---------------------------------------------------------

    private def line_up : Nil
      runs(:constant) do |run|
        pad(run)
        pad_numbers(run)
      end
      runs(:pair) { |run| pad(run) if run.all?(&.pairs.== 1) }
      runs(:branch) { |run| pad_branches(run) }
      comments = [] of Line
      @lines.each_with_index do |line, i|
        next comments << line if line.comment && !line.text.includes?('\n') && !(line.blank? && i > 0 && !comments.empty?)
        pad_comments(comments)
        comments = line.comment ? [line] : [] of Line
      end
      pad_comments(comments)
    end

    # Yields each run of neighbouring lines with a mark of this `kind`.
    private def runs(kind : Symbol, & : Array(Line) -> Nil) : Nil
      run = [] of Line
      @lines.each_with_index do |line, i|
        fits = line.mark.try(&.[0]) == kind && !line.text.includes?('\n') && (kind != :branch || one_line?(i))
        if !fits || (!run.empty? && (line.blank? || !run.last.frame.same?(line.frame)))
          yield run if run.size > 1
          run = [] of Line
        end
        run << line if fits
      end
      yield run if run.size > 1
    end

    # Whether the branch on line `i` ends on it, comments apart.
    private def one_line?(i : Int32) : Bool
      following = @lines.index(i + 1) { |line| !line.note? }.try { |k| @lines[k] } || return false
      following.frame.same?(@lines[i].frame) && (following.first.try { |token| closes?(token) || token.role.try(&.middle?) } || false)
    end

    private def pad(run : Array(Line)) : Nil
      width = run.max_of { |line| line.mark.try(&.[1]) || 0 }
      run.each { |line| insert(line, line.mark.try(&.[1]) || 0, width) }
    end

    # Lines up the values of constants on the right, if all are numbers.
    private def pad_numbers(run : Array(Line)) : Nil
      return unless run.all?(&.text.matches?(/= -?[\d_.]+\z/))
      width = run.max_of(&.text.size)
      run.each { |line| insert(line, line.text.index!("= ") + 2, line.text.index!("= ") + 2 + width - line.text.size) }
    end

    # Lines up the `then`s, and what follows an `else` with what follows
    # them. If every branch is a number, they stand to the right.
    private def pad_branches(run : Array(Line)) : Nil
      whens = run.reject(&.first.try(&.kw?("else")))
      return if whens.empty?
      width = whens.max_of { |line| line.mark.try(&.[1]) || 0 }
      numbers = whens.all?(&.text.matches?(/\A\w+ -?[\d_.]+ then /))
      run.each do |line|
        at = line.mark.try(&.[1]) || 0
        if line.first.try(&.kw?("else"))
          insert(line, at, width + "then ".size)
        elsif numbers
          insert(line, line.text.index!(' '), line.text.index!(' ') + width - at)
        else
          insert(line, at, width)
        end
      end
    end

    # Puts space at the index `at` of the line, up to the index `to`.
    private def insert(line : Line, at : Int32, to : Int32) : Nil
      line.text = line.text.insert(at, " " * (to - at)) if to > at
    end

    private def pad_comments(run : Array(Line)) : Nil
      return if run.empty?
      width = run.max_of(&.column)
      run.each { |line| line.text += " " * (width - line.column) }
    end

    private def written(line : Line) : String
      String.build do |io|
        io << '\n' if line.blank?
        io << " " * line.indent << line.text
        line.comment.try { |comment| io << ' ' << comment }
        io << '\n'
      end
    end

    # --- the check -------------------------------------------------------

    # Returns `text` if it is the same program as the source: the same
    # words, comments and syntax tree.
    private def check(text : String) : String
      lexer = Lexer.new(text)
      tokens = lexer.tokenize
      same = words(tokens, text.chars) == words(@tokens, @chars) && lexer.comments.map(&.text) == @comments.map(&.text)
      program = Parser.new(tokens, text.lines).parse_program if same
      return text if program && Node.alike?(@program.items, program.items)
      raise Fault.new("the formatted source is not the same program")
    rescue e : ParseError
      raise Fault.new("the formatted source does not parse: #{e.line}:#{e.col}: #{e.message}")
    end

    private def words(tokens : Array(Token), chars : Array(Char)) : Array(String)
      tokens.reject(&.kind.newline?).map { |token| chars[token.start...token.stop].join }
    end
  end
end
