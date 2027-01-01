require "./pony_type"
require "./inliner"

module Sparkle
  # Rewrites ponyc output in terms of the Sparkle sources.
  module Diagnostics
    PRIMED   = /'([A-Za-z_][A-Za-z0-9_]*)''/
    LOCATION = /\A(\s*)([^:\n]+):(\d+):(\d+): (.*)\z/
    CARET    = /\A\s*\^\s*\z/
    INLINED  = /\b(?:y\d+_|spk_n\d+_)+(?=[a-z_])/
    QUERY    = /\bis_([a-z][a-z0-9_]*)\b/

    # Re-prints each message of ponyc's `output` in Sparkle terms: Pony types
    # in Sparkle syntax, primed names unprimed, the enum `names` mapped back,
    # and the prefixes of inlined and narrowed names (`y1_x`, `spk_n1_x`) dropped. A location in code
    # copied by the `Inliner` is moved to the yielding method's own line, from
    # `origins`, quoting it from `sources`, with a note giving the call. Other
    # locations, excerpts and caret lines pass through untouched. A message
    # at a position in `notes` is followed by its note.
    def self.rewrite(output : String, names : Hash(String, String) = {} of String => String, origins : Hash({String, Int32, Int32}, Inliner::Origin) = {} of {String, Int32, Int32} => Inliner::Origin, sources : Hash(String, String) = {} of String => String, pony_dirs : Array(String) = [] of String, notes : Hash({String, Int32, Int32}, String) = {} of {String, Int32, Int32} => String) : String
      lines = tidy(isolated(output.lines(chomp: true), origins, sources))
      out = [] of String
      i = 0
      while i < lines.size
        m = LOCATION.match(lines[i])
        unless m
          out << (failing_clause(lines, i) || text(lines[i], names))
          i += 1
          next
        end
        excerpt = i + 2 < lines.size && CARET.matches?(lines[i + 2])
        indent = m[1]
        if origin = origin_of(m, origins)
          out << "#{indent}#{origin.file}:#{origin.line}:#{origin.col}: #{text(m[5], names)}"
          if excerpt
            src = sources[origin.file]?.try(&.lines(chomp: true)[origin.line - 1]?) || ""
            out << indent + src << indent + caret_padding(src, origin.col) + "^"
          end
          out << "#{indent}    #{origin.taken ? "in the clause that is taken over by the method at" : "in the copy inlined at"} #{origin.call_file}:#{origin.call_line}:#{origin.call_col}"
        else
          message = excerpt ? quoted(m, lines[i + 1], names) : text(m[5], names)
          out << "#{indent}#{m[2]}:#{m[3]}:#{m[4]}: #{message}"
          out << lines[i + 1] << lines[i + 2] if excerpt
          out.concat(notes(lines, i, m, excerpt, names, pony_dirs))
          unrequired(lines, i, m, sources.keys).try { |note| out << "#{indent}    #{note}" }
          notes[{m[2], m[3].to_i, m[4].to_i}]?.try { |note| out << "#{indent}    #{note}" } if indent.empty?
        end
        i += excerpt ? 3 : 1
      end
      text = out.join('\n')
      output.ends_with?('\n') ? text + "\n" : text
    end

    CAN_FAIL = "function signature is not marked as partial but the function body can raise an error"
    CLAUSE   = /\A\s*(?:expects|guarantees|maintains)\b/

    # For a method that can fail where the call that can is in a clause.
    private def self.failing_clause(lines : Array(String), i : Int32) : String?
      return unless lines[i] == CAN_FAIL && lines[i + 3]?.try { |source| CLAUSE.matches?(source) }
      "a clause cannot use a call that can fail: in place of `xs[i]!` write `xs[i]?`, which is `nil` where there is no such element"
    end

    UNASSIGNABLE = "left side must be something that can be assigned to"

    # The message `m`, whose code is on the line `source`.
    private def self.quoted(m : Regex::MatchData, source : String, names : Hash(String, String)) : String
      return box_change(source) if m[5] == BOX_CHANGE
      name = source.lchop(m[1])[(m[4].to_i - 1)..]?.try { |rest| rest[/\A[a-z_]\w*(?=\s*(?:[-+*\/%&|]*=|,))/]? } if m[5] == UNASSIGNABLE
      return text(m[5], names) unless name
      "`#{name}` is a parameter, which keeps its value: assign a local of another name, as in `next_#{name} = #{name}`"
    end

    # Where the code at the location `m` was written, with the call as the
    # program has it when the copy was made inside another copy.
    private def self.origin_of(m : Regex::MatchData, origins : Hash({String, Int32, Int32}, Inliner::Origin)) : Inliner::Origin?
      origin = outer = origins[{m[2], m[3].to_i, m[4].to_i}]? || return
      while further = origins[{outer.call_file, outer.call_line, outer.call_col}]?
        outer = further
      end
      origin.copy_with(call_file: outer.call_file, call_line: outer.call_line, call_col: outer.call_col)
    end

    # ponyc's lines with one error for each call of an inlined method, such
    # as `sort` or `each`, that reads an `iso` receiver, in place of the
    # errors that it causes.
    private def self.isolated(lines : Array(String), origins : Hash({String, Int32, Int32}, Inliner::Origin), sources : Hash(String, String)) : Array(String)
      told = Set({String, Int32, Int32}).new
      untyped = Set(String).new
      errors = lines.slice_before(&.starts_with?("Error:")).map do |error|
        m = error[1]?.try { |line| LOCATION.match(line) } || next error
        next [] of String if UNTYPED.match(m[0]).try { |local| untyped.includes?(local[1]) }
        origin = origin_of(m, origins)
        call = origin ? {origin.call_file, origin.call_line, origin.call_col} : {m[2], m[3].to_i, m[4].to_i}
        next [] of String if told.includes?(call)
        held = error.compact_map { |line| FRESH.match(line) }.first?
        source = sources[call[0]]?.try(&.lines(chomp: true)[call[1] - 1]?) || ""
        each = origin ? nil : EACH.match(source)
        next error unless held && m[5] == RECEIVER && (origin || each)
        told << call
        BLOCK_NAMES.match(source).try { |names| untyped.concat(names[1].split(',').map(&.strip)) }
        col = each ? each.begin(2) + 1 : call[2]
        ["Error:", "#{call[0]}:#{call[1]}:#{col}: #{frozen_first(source, col, held[1])}", source, caret_padding(source, col) + "^"]
      end
      errors.to_a.flatten
    end

    EACH        = /([a-z_]\w*)\.(each(?:_with_index)?)\b/
    BLOCK_NAMES = /(?:\bdo|\{)\s*\|([^|]*)\|/

    # How to call a method that reads an `iso` or `trn` value, of the Pony
    # type `held`, from the call's `source` line and the column of its name.
    private def self.frozen_first(source : String, col : Int32, held : String) : String
      name = source[(col - 1)..]?.try { |rest| rest[/\A\w+[?!]?/]? } || "this method"
      recv = source[0, col - 1]?.try { |before| before[/([a-z_]\w*)\.\z/, 1]? }
      cap = held[/\w+\z/]
      type = sparkle_type(held).lchop("#{cap} ").gsub(/\bval (?=U?Int|Float|Bool|String)/, "")
      here = ", or sort it where it is: `#{recv || "x"}.#{name}_in_place`" if name.in?("sort", "sort_by")
      "`#{name}` reads #{recv ? "`#{recv}`" : "its receiver"} through a second reference, and `#{cap}` allows only one: freeze it first, as in `sealed : val #{type} = consume #{recv || "x"}`, then call `sealed.#{name}`#{here}"
    end

    UNTYPED = /: cannot infer type of (\w+)\z/

    # ponyc's lines without the blank one it puts between some messages and
    # the line they quote, and without the errors that only follow from
    # another: a local of unknown type whose assignment has an error itself,
    # and a missing method said a second time.
    private def self.tidy(lines : Array(String)) : Array(String)
      lines = lines.each_with_index.reject { |line, i| line.empty? && i > 0 && UNTYPED.matches?(lines[i - 1]) }.map(&.[0]).to_a
      errors = lines.slice_before(&.starts_with?("Error:")).to_a
      quoted = errors.compact_map { |error| error[2]? unless error[1]?.try { |line| UNTYPED.matches?(line) } }
      missing = errors.compact_map { |error| error[1]?.try { |line| line if MISSING.matches?(line) } }.to_set
      errors.reject! do |error|
        next true if error[1]?.try { |line| MISSING_AGAIN.match(line) }.try { |again| missing.includes?("#{again[1]}'#{again[2]}' in '#{again[3]}'") }
        name = error[1]?.try { |line| UNTYPED.match(line) }.try(&.[1])
        name && quoted.any?(/\A\s*#{name}\s*(?::[^=]*)?=(?!=)/)
      end
      errors.flatten
    end

    MISSING       = /: couldn't find '\w+' in '\w+'\z/
    MISSING_AGAIN = /\A(.*: couldn't find )(\w+) in (\w+) \w+\z/

    NO_MEMBER = /\Acouldn't find '(\w+)' in 'None'\z/
    OPERATORS = {
      "add" => "+", "sub" => "-", "mul" => "*", "div" => "/", "rem" => "%", "neg" => "-",
      "gt" => ">", "ge" => ">=", "lt" => "<", "le" => "<=",
      "op_and" => "&&", "op_or" => "||", "op_not" => "!", "op_xor" => "^",
    }

    # For a method or an operator used on an optional: what to do about nil.
    private def self.optional_note(message : String, source : String, col : Int32) : String?
      name = NO_MEMBER.match(message).try(&.[1]) || return
      operator = OPERATORS[name]? unless source[(col - 1)..]?.try(&.starts_with?(name))
      "this may be `nil`, which has no `#{operator || name}`: check it first, as in `if v = xs[0]?`, or give a default, as in `(xs[0]? || 0)`"
    end

    MISMATCH = /: (\w+) val\^? is not a subtype of (\w+) val\^?\z/

    # For a number given where another number type is wanted: how to convert
    # it. Said once for each pair of types.
    private def self.number_note(lines : Array(String), i : Int32) : String?
      from, to = mismatch(lines, i) || return
      return if (0...i).any? { |k| LOCATION.matches?(lines[k]) && mismatch(lines, k) == {from, to} }
      target = PonyType::TO_SPARKLE[to]? || to
      method = Rules::CONVERSIONS.key_for?(to) || return
      "`#{PonyType::TO_SPARKLE[from]? || from}` and `#{target}` do not mix: convert the value, as in `n.#{method}`, which checks that it fits, or give both the same type"
    end

    # The number types that the error at `lines[i]` says do not match.
    private def self.mismatch(lines : Array(String), i : Int32) : {String, String}?
      return unless i > 0 && lines[i - 1].starts_with?("Error:")
      rest = lines[(i + 1)..].take_while { |line| !line.starts_with?("Error:") }
      found = rest.compact_map { |line| MISMATCH.match(line) }.first? || return
      {found[1], found[2]} if [found[1], found[2]].all? { |name| Smt::RANGES.has_key?(name) }
    end

    # The notes that follow a message at `lines[i]`, matched as `m`, each
    # saying how to fix what it reports.
    private def self.notes(lines : Array(String), i : Int32, m : Regex::MatchData, excerpt : Bool, names : Hash(String, String), pony_dirs : Array(String)) : Array(String)
      out = [] of String
      indent = m[1]
      if m[5] == "can't recover to this capability" && ahead?(lines, i + 1, ISO_VALUE)
        out << "#{indent}    the block's value is a local holding an `iso` value: end the block with `consume` and its name, as in `consume copy`"
      end
      if excerpt && m[5].starts_with?("function return type: ") && box_field?(lines, i + 3)
        viewpoint_hint(lines[i + 1], ahead?(lines, i + 3, COPIED)).try { |hint| out << "#{indent}    #{hint}" }
      end
      if excerpt && (missing = NO_BODY.match(m[5]))
        signature(lines[i + 1], missing[1], pony_dirs).try { |sig| out << "#{indent}    the type it includes requires it: write `#{sig}`" }
      end
      if excerpt && (called = NO_METHOD.match(m[5])) && lines[i + 1].byte_slice(0, m[4].to_i - 1).ends_with?("self.")
        out << "#{indent}    this object has no method `#{called[1]}`. One declared `def self.#{called[1]}` is called on its type, as in `App.#{called[1]}(…)`"
      end
      parts_note(m[5], lines[i + 1], names).try { |note| out << "#{indent}    #{note}" } if excerpt
      out << "#{indent}    `times` and ranges count in `USize`: convert first, as in `n.to_usize.times`" if m[2].ends_with?("collections/range.pony")
      optional_note(m[5], lines[i + 1], m[4].to_i).try { |note| out << "#{indent}    #{note}" } if excerpt
      filled_note(m[5], lines[i + 1]).try { |note| out << "#{indent}    #{note}" } if excerpt
      number_note(lines, i).try { |note| out << "#{indent}    #{note}" }
      receiver_note(lines, i, m[5]).try { |note| out << "#{indent}    #{note}" }
      if (bare = UNCONSTRAINED.match(m[5])) && lines.first(i).none? { |line| UNCONSTRAINED.matches?(line) }
        out << "#{indent}    `#{bare[1]}` can be any type with any capability, so its values cannot be stored or returned: constrain it where the type declares it, as in `class Stack(#{bare[1]} : val)`"
      end
      if query = NO_QUERY.match(m[5])
        out << "#{indent}    `#{query[1]}?` calls Pony's `is_#{query[1]}`; if the method is Pony's `#{query[1]}`, call it without `?`, as in `s.#{query[1]}(…)`"
      end
      out
    end

    UNDECLARED = /\Acan't find (?:declaration|definition) of '([A-Z][A-Za-z0-9_]*)'\z/

    # For the first mention of a type that is not found: the `require` of the
    # file that declares it, if one of the program's directories, or a
    # directory in one, has such a file and `files` lacks it.
    private def self.unrequired(lines : Array(String), i : Int32, m : Regex::MatchData, files : Array(String)) : String?
      name = UNDECLARED.match(m[5]).try(&.[1]) || return
      return if lines.first(i).any?(&.ends_with?(m[5]))
      loaded = files.map { |file| File.expand_path(file) }.to_set
      declares = /^(?:class|actor|module|primitive|struct|interface|trait|enum|alias)(?: (?:val|ref|iso|box|tag|trn))? #{name}\b/m
      near = loaded.map { |file| File.dirname(file) }.uniq!.flat_map { |dir| Dir.glob(File.join(dir, "*.spk"), File.join(dir, "*", "*.spk")) }.uniq!.sort!
      found = near.find { |file| !loaded.includes?(file) && declares.matches?(File.read(file)) } || return
      path = Path[found].relative_to(File.dirname(File.expand_path(m[2]))).to_s.rchop(".spk")
      path = "./#{path}" unless path.starts_with?("../")
      "`#{name}` is in a file this program does not require: add `require \"#{path}\"`"
    end

    # For a block with several parameters given one value that is no tuple.
    private def self.parts_note(message : String, source : String, names : Hash(String, String)) : String?
      part = NO_PART.match(message) || return
      params = BLOCK_PARAMS.match(source) || return
      given = text(part[1], names)
      article = given.starts_with?(/[AEIOU]/) ? "an" : "a"
      "the block names #{params[1].split(',').size} parameters, which take a tuple apart, and is given #{article} `#{given}`: name one parameter, or yield a tuple"
    end

    # For Crystal's `Array(T).new(n, x)`.
    private def self.filled_note(message : String, source : String) : String?
      return unless message == "too many arguments"
      filled = FILLED.match(source) || return
      args = split_params(filled[2])
      return unless args.size == 2
      "`new` makes an empty array. For `#{args[0]}` elements that are each `#{args[1]}`, write `Array(#{filled[1]}).init(#{args[1]}, #{args[0]})`"
    end

    FILLED = /\bArray\((.+?)\)\.new\((.+)\)/

    RECEIVER   = "receiver type is not a subtype of target type"
    FRESH      = /receiver type: (.* (?:iso|trn))\z/
    FRESH_NOTE = "an `iso` value can be called only with arguments that can be sent (`val`, `iso` or `tag`), and read only through calls that give back such a value: build it from sendable values, or hold it as `ref` by giving the local a type, as in `xs : Array(Int64) = …`"
    READ_ONLY  = /: (box|val)\^? is not a subcap of ref\^?\z/

    # For a call that changes a `box` or `val` receiver, other than one in a
    # method that must be `def ref`: why it cannot, and what to do instead.
    private def self.receiver_note(lines : Array(String), i : Int32, message : String) : String?
      return if message != RECEIVER || ahead?(lines, i + 1, BOX_CHANGE)
      return FRESH_NOTE if ahead?(lines, i + 1, FRESH)
      cap = lines[(i + 1)..].take_while { |line| !line.starts_with?("Error:") }.compact_map { |line| READ_ONLY.match(line).try(&.[1]) }.first? || return
      if cap == "box"
        "this call changes its receiver, which is `box` here: read-only, as is anything read through a `box`, such as a getter's result. To change it, hold the object as `ref`"
      else
        "this call changes its receiver, which is `val` here, and a `val` never changes: change a copy, as in `copy = xs.clone`"
      end
    end

    UNCONSTRAINED = /([A-Z]\w*) #any is not a subtype of .*: the subtype has no constraint\z/
    NO_METHOD     = /\Acan't find declaration of '([a-z_]\w*)'\z/
    NO_QUERY      = /\Acouldn't find 'is_([a-z_][a-z0-9_]*)' in '[^']+'\z/
    NO_PART       = /\Acouldn't find '_1' in '([^']+)'\z/
    BLOCK_PARAMS  = /(?:\bdo|\{)\s*\|([^|]*,[^|]*)\|/
    NO_BODY       = /\Ano body found for method '([A-Za-z_][A-Za-z0-9_']*)'\z/
    INCLUDED      = /\binclude\s+([A-Z][A-Za-z0-9_]*)/
    PONY_SIG      = /\A(fun|be)\s+(?:(ref|box|val|iso|trn|tag)\s+)?([A-Za-z_][A-Za-z0-9_']*)(?:\[[^\]]*\])?\s*\((.*)\)\s*(?::\s*(.+?))?\s*(\?)?\s*\z/

    # The Sparkle form of method `name`, as the Pony trait or interface that
    # the quoted `include` line names declares it in a package under
    # `pony_dirs`; nil if it is not found.
    private def self.signature(source : String, name : String, pony_dirs : Array(String)) : String?
      type = INCLUDED.match(source).try(&.[1]) || return
      decl = /\A(?:trait|interface)(?:\s+(?:ref|box|val|iso|trn|tag))?\s+#{type}\b/
      method = /\A\s+(?:fun|be)\s+(?:(?:ref|box|val|iso|trn|tag)\s+)?#{Regex.escape(name)}\b/
      pony_dirs.each do |dir|
        Dir.glob(File.join(dir, "**", "*.pony")).sort.each do |file|
          lines = File.read_lines(file)
          start = lines.index { |line| decl.matches?(line) } || next
          lines[(start + 1)..].each_with_index do |line, k|
            break if !line.empty? && !line[0].whitespace?
            next unless method.matches?(line)
            own = lines[start, 6].join(" ").split(%(""")).first.scan(/[\[,]\s*([A-Z][A-Za-z0-9_]*)\s*:/).map(&.[1])
            return sparkle_signature(header(lines, start + 1 + k)).try { |sig| without_own(sig, own) }
          end
        end
      end
    end

    # `sig` without type arguments that are only the declaring type's own
    # parameters, which have defaults: `TCPConnectionActor(TCP, Asio)` is
    # written `TCPConnectionActor`.
    private def self.without_own(sig : String, own : Array(String)) : String
      return sig if own.empty?
      sig.gsub(/\(([A-Z][A-Za-z0-9_]*(?:,\s*[A-Z][A-Za-z0-9_]*)*)\)/) do |args, match|
        match[1].split(/,\s*/).all? { |arg| own.includes?(arg) } ? "" : args
      end
    end

    # A Pony method's header, from `lines[at]` up to its `=>`, docstring or end.
    private def self.header(lines : Array(String), at : Int32) : String
      text = [] of String
      lines[at..].each_with_index do |line, k|
        break if k > 0 && /\A\s*(?:fun|be|new)\b/.matches?(line)
        stop = line.includes?("=>") || line.includes?(%(""")) || line.strip.empty?
        text << line.split("=>").first if !line.includes?(%(""")) && !line.strip.empty?
        break if stop
      end
      text.join(" ").gsub(/\s+/, " ").strip
    end

    # `fun ref name(a: U32): R ?` as `def ref name!(a : UInt32) : R`.
    private def self.sparkle_signature(pony : String) : String?
      m = PONY_SIG.match(pony) || return
      params = split_params(m[4]).map do |param|
        pname, _, ptype = param.partition(':')
        ptype = ptype.split('=').first.strip
        "#{pname.strip} : #{sparkle_type(ptype)}"
      end
      head = m[1] == "be" ? "on" : (m[2]? && m[2] != "box" ? "def #{m[2]}" : "def")
      ret = m[5]?.try { |result| " : #{sparkle_type(result)}" } || ""
      "#{head} #{m[3]}#{m[6]? ? "!" : ""}#{params.empty? ? "" : "(#{params.join(", ")})"}#{ret}"
    end

    private def self.sparkle_type(pony : String) : String
      PonyType.parse(pony).try { |parsed| PonyType.to_sparkle(parsed) } || pony
    end

    # Splits Pony parameters at the commas outside brackets and parentheses.
    private def self.split_params(text : String) : Array(String)
      parts = [] of String
      depth = 0
      current = String::Builder.new
      text.each_char do |char|
        depth += 1 if char.in?('[', '(')
        depth -= 1 if char.in?(']', ')')
        if char == ',' && depth == 0
          parts << current.to_s
          current = String::Builder.new
        else
          current << char
        end
      end
      parts << current.to_s
      parts.map(&.strip).reject(&.empty?)
    end

    BOX_CHANGE = "you are trying to change state in a box function; this would be possible in a ref function"
    DEF_NAME   = /\bdef\s+(?:self\.)?([A-Za-z_][A-Za-z0-9_]*[?!=]?)/

    # The note on a method that changes its object, naming the method from
    # the quoted `source` line.
    private def self.box_change(source : String) : String
      name = DEF_NAME.match(source).try(&.[1])
      fix = name ? "`def ref #{name}`" : "`def ref`"
      "this method changes the object, so it must be declared #{fix}"
    end

    ACCESSOR = /\bdef\s+([A-Za-z_][A-Za-z0-9_]*[?!]?)\s*:\s*(.+?)\s*(?:=\s.*)?\z/

    # Whether the rest of this error, from line `from`, says a `box` was
    # given where a `ref` was wanted.
    private def self.box_field?(lines : Array(String), from : Int32) : Bool
      ahead?(lines, from, "box is not a subcap of ref")
    end

    ISO_VALUE = /expression type is .* iso!?\z/

    # Whether the rest of this error, from line `from`, includes `text`.
    private def self.ahead?(lines : Array(String), from : Int32, text : String | Regex) : Bool
      lines[from..].each do |line|
        break if line.starts_with?("Error:")
        return true if text.is_a?(Regex) ? text.matches?(line) : line.includes?(text)
      end
      false
    end

    COPIED = /function body type: Array\[this->.*\^/

    # For an accessor whose result is a field seen as `box`, or a copy of
    # an array field, `copied`: how to write its result type, from the
    # quoted `source` line of the method.
    private def self.viewpoint_hint(source : String, copied : Bool) : String?
      m = ACCESSOR.match(source.strip) || return
      type = m[2].lchop("this->")
      if copied && (element = type.match(/\AArray\((.+)\)\z/))
        return "a `def` without `ref` sees its fields as `box`, and the elements of a copy as it sees those of the field: `def #{m[1]} : Array(this->#{element[1].lchop("this->")})`"
      end
      return if m[2] != type
      "a `def` without `ref` sees its fields as `box`, read-only: to return one, give the caller the same access as it has to the object, `def #{m[1]} : this->#{type}`"
    end

    # Messages ponyc gives in Pony's terms, as Sparkle says them.
    MESSAGES = {
      "can't find declaration of 'this''"                                                                      => "this object is `self`, as in Crystal, not `this`: `other <~ hello(self)` passes it",
      CAN_FAIL                                                                                                 => "this method can fail, so its name must end in `!`; or handle the failure with `rescue`, or, where a contract rules it out, with `rescue unreachable`",
      "try expression never results in an error"                                                               => "nothing before this `rescue` can fail: only a call or index marked `!`, or `raise`, can",
      "call is not partial but the method is - a question mark is required after this call"                    => "this call can fail: mark it with `!` to handle the failure, as in `h[k]!`, `a[i]! = v` or `x.first!`; for a lookup, `h[k]?` gives nil instead",
      "cannot write to a field in a box function. If you are trying to change state in a function use fun ref" => "this writes a field, so the method must be declared `def ref`",
      "an actor constructor must handle any potential error"                                                   => "an actor's constructor must handle any possible error: wrap the call in `begin … rescue`, or use a form that gives nil, such as `x[i]?`",
      "a behaviour must handle any potential error"                                                            => "a message handler must handle any possible error: wrap the call in `begin … rescue`, or use a form that gives nil, such as `x[i]?`",
      "can't access non-sendable field of non-sendable object inside of a recover expression"                  => "inside `recover`, this object's `ref` field cannot be read. To build a value to send from it, start with an empty `iso` value outside the block, as in `list = recover iso do [] of Int64 end`, fill it, then send `consume list`",
      "can't lookup by name on a tuple"                                                                        => "a tuple has only its parts, `t[0]`, `t[1]` and so on; if it may also be `nil`, check it first, as in `if t`",
      "match marked \\exhaustive\\ is not exhaustive"                                                          => "this `case` has `in` branches, so they must cover every case, and they do not",
    }

    NO_STRING      = /\Acouldn't find 'string' in '(\w+)'\z/
    NO_EQUALITY    = /\Acouldn't find '(?:eq|ne)' in '(\w+)'\z/
    LITERAL_MEMBER = /\ACannot look up member (\w+) on a literal\z/

    private def self.text(s : String, names : Hash(String, String)) : String
      s = Rules.without_holders(MESSAGES[s]? || s)
      s = s.sub(LITERAL_MEMBER) do
        name = $~[1] == "values" ? "each" : $~[1]
        "this literal's type is not known when `#{name}` is looked up: give it a type first, as in `xs = [1, 2] of Int64` or `n : Int64 = 1`, then call `xs.#{name}`"
      end
      s = s.sub(NO_STRING) { "a `#{PonyType::TO_SPARKLE[$~[1]]? || $~[1]}` has no `string`, which prints it: give the type `def string : String`, as `def to_s` in Crystal" }
      s = s.sub(NO_EQUALITY) do
        type = PonyType::TO_SPARKLE[$~[1]]? || $~[1]
        if {"Array", "Hash", "HashMap"}.includes?(type)
          "`when` cannot compare an `Array` or a `Hash`: write `if xs == [1, 2]`"
        else
          "`#{type}` has no `==`: define `def ==(other : box #{type}) : Bool` in it, or test for the same object with `is`"
        end
      end
      PonyType.rewrite(s).gsub(PRIMED, "'\\1'").gsub(INLINED, "").gsub(QUERY, "\\1?").gsub(/\b[A-Z][A-Za-z0-9_]*\b/) { |word| names[word]? || word }
    end

    # Whitespace that places a caret under column `col` of `src`.
    def self.caret_padding(src : String, col : Int32) : String
      String.build do |buffer|
        src.each_char.first(col - 1).each { |char| buffer << (char == '\t' ? '\t' : ' ') }
        buffer << " " * (col - 1 - src.size) if col - 1 > src.size
      end
    end
  end
end
