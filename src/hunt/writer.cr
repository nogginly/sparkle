module Sparkle::Hunt
  # A random program that compiles, with many clauses that may be false. Its
  # `Main` runs the calls that its arguments name, three to a call: a
  # method's number, an `Int32` and a `USize`.
  class Writer
    INTS  = %w[0 1 2 3 5 -1 -2 2147483647 -2147483648]
    SIZES = %w[0 1 2 3 4]
    TYPES = {"int" => "Int32", "size" => "USize", "bool" => "Bool", "opt" => "Int32?", "colour" => "Colour", "text" => "String", "answer" => "Answer"}

    FIELDS = {"@n" => "int", "@k" => "size", "@flag" => "bool", "@o" => "opt", "@c" => "colour", "@s" => "text"}

    # A method that is written: its name, the type it returns or nil, whether
    # it may change its object, whether it takes an array, its `expects`, and what it may
    # change, as a caller reads it.
    record Shape, name : String, ret : String?, mutates : Bool, array : Bool, expects : String?, writes : Array(String)

    PRELUDE = <<-SPK
      enum Colour
        Red
        Green
        Blue
      end

      class Answer
        getter value : Int32
        getter error : String?

        def self.new(value : Int32, error : String?)
          @value = value
          @error = error
        end
      end

      class Pile
        @items : Array(Int32) = [] of Int32
        getter pushed : USize = 0

        def ref push(x : Int32)
          @items.push(x)
          @pushed = @pushed &+ 1
        end

        def ref pop : Int32
          expects @items.size > 0
          @items.pop! rescue unreachable
        end

        def ref wipe(really : Bool)
          @items.clear if really
        end

        def size : USize
          @items.size
        end
      end

      primitive Aid
        def same(pile : ref Pile) : ref Pile
          pile
        end

        def grow(xs : ref Array(Int32), x : Int32)
          xs.push(x)
        end
      end


      SPK

    @lines = [] of String
    @methods = [] of Shape
    @names = 0
    @reads_only = false
    @in_each = false
    @loops = 0
    @assigned = [] of {String, String}
    @scope = {} of String => String
    @sources = {} of String => String

    # What the method written so far may have changed, by what reads it.
    @touched = [] of String

    def initialize(seed : Int32)
      @random = Random.new(seed)
    end

    # The program's source.
    def write : String
      @lines.concat(PRELUDE.lines)
      @lines << "class T"
      type_clauses
      @lines << "  @n : Int32 = 0" << "  @k : USize = 0" << "  @flag : Bool = false" << "  @o : Int32? = nil"
      @lines << "  @c : Colour = Colour::Red" << "  @s : String = \"ab\"" << "  @xs : Array(Int32) = [] of Int32" << ""
      (3 + @random.rand(2)).times { |i| method(i) }
      @lines << "end" << ""
      main
      @lines.join('\n') + "\n"
    end

    private def main : Nil
      @lines << "actor Main" << "  def self.new(env : Env)" << "    t = T.new" << "    at : USize = 1"
      @lines << "    while at + 2 < env.args.size"
      @lines << "      m = (env.args[at]? || \"\").i32! rescue 0"
      @lines << "      a = (env.args[at + 1]? || \"\").i32! rescue 0"
      @lines << "      n = (env.args[at + 2]? || \"\").usize! rescue 0"
      @methods.each_with_index do |shape, i|
        allowed = shape.expects.try { |cond| " && #{cond}" }
        @lines << "      t.#{shape.name}(a, n#{", [a, 4]" if shape.array}) if m == #{i}#{allowed}"
      end
      @lines << "      at += 3" << "    end" << "  end" << "end"
    end

    private def type_clauses : Nil
      @scope = FIELDS.dup
      @random.rand(4).times { @lines << "  maintains #{claim(nil, false)}" }
    end

    private def method(i : Int32) : Nil
      ret = @random.rand < 0.75 ? TYPES.keys.sample(@random) : nil
      mutates = @random.rand < 0.8
      cond = {"a >= 0", "n < 9", "a < 100", "n > 0", "a != 0"}.sample(@random) if @random.rand < 0.4
      shape = Shape.new("m#{i}", ret, mutates, @random.rand < 0.25, cond, [] of String)
      @reads_only, @loops, @assigned, @touched = !mutates, 0, [] of {String, String}, [] of String
      @scope = FIELDS.merge({"a" => "int", "n" => "size"})
      @lines << "  def #{"ref " if mutates}#{shape.name}(a : Int32, n : USize#{", xs : ref Array(Int32)" if shape.array})#{" : #{TYPES[ret]}" if ret}"
      @scope["xs"] = "array" if shape.array
      @lines << "    expects #{cond}" if cond
      at = @lines.size
      start = @scope.dup
      pile = mutates && @random.rand < 0.35
      if pile
        @lines << "    p = Pile.new" << "    q = Pile.new"
        @scope["p"] = @scope["q"] = "pile"
      end
      block(2 + @random.rand(4), 4, 0)
      last = nil
      if ret
        last = expr(ret, 2)
        @lines << "    #{last}"
      elsif !mutates
        @lines << "    nil"
      end
      @scope = start
      clauses = Array.new(4 + @random.rand(5)) { "    guarantees #{claim(ret, mutates, last)}" }
      clauses << "    modifies #{(FIELDS.keys + ["@xs"]).sample(1 + @random.rand(4), @random).join(", ")}" if mutates && @random.rand < 0.5
      @lines.insert_all(at, clauses)
      @lines << "  end" << ""
      shape.writes.concat(@touched.select(&.starts_with?('@')).uniq!)
      @methods << shape
    end

    # A clause over what is in scope; `after` when it follows a body, so that
    # it may read `old`, and `ret` the type of the `result`.
    private def claim(ret : String?, after : Bool, last : String? = nil) : String
      simple = -> { atom_claim(ret, after, last) }
      case @random.rand(10)
      when 0 then "(#{simple.call}) || (#{simple.call})"
      when 1 then "!(#{simple.call}) || (#{simple.call})"
      when 2 then "(#{simple.call}) && (#{simple.call})"
      else        simple.call
      end
    end

    private def atom_claim(ret : String?, after : Bool, last : String?) : String
      if ret && @random.rand < 0.5
        return result_claim(ret, after, last)
      end
      if after && !@assigned.empty? && @random.rand < 0.35
        name, text = @assigned.sample(@random)
        return "#{name} == #{aged(text)}" if known?(text)
      end
      if after && @random.rand < 0.4
        name = (FIELDS.keys + ["@xs.size"]).sample(@random)
        return "#{name} == old(#{name})"
      end
      case @random.rand(9)
      when 0 then "@xs.size #{order} #{seen("size", after)}"
      when 1 then "@xs.all? { |x| x #{order} #{seen("int", after)} }"
      when 2 then "@xs[#{seen("size", after)}]? == #{after ? "old(@xs[#{simple("size")}]?)" : "nil"}"
      when 3 then "@xs.sorted? { |x, y| x <= y }"
      when 4 then "@c.#{%w[red? green? blue?].sample(@random)}"
      when 5 then "(@o || #{INTS.sample(@random)}_i32) #{order} #{seen("int", after)}"
      when 6 then "@flag == #{seen("bool", after)}"
      when 7 then "@k #{order} #{seen("size", after)}"
      else        "@n #{order} #{seen("int", after)}"
      end
    end

    private def result_claim(ret : String, after : Bool, last : String?) : String
      return "result == #{aged(last)}" if last && known?(last) && ret.in?("int", "size", "bool", "opt", "colour") && @random.rand < 0.4
      case ret
      when "int", "size" then "result #{order} #{seen(ret, after)}"
      when "bool"        then "result == #{seen("bool", after)}"
      when "opt"         then ["result.nil?", "result == #{seen("opt", after)}", "result.nil? || result #{order} #{seen("int", after)}"].sample(@random)
      when "colour"      then ["result == #{seen("colour", after)}", "result.red?", "!result.blue?"].sample(@random)
      when "text"        then ["result == #{seen("text", after)}", "result.size #{order} #{seen("size", after)}"].sample(@random)
      else                    ["result.error.nil?", "result.value #{order} #{seen("int", after)}", "result.error.nil? || result.value == 0"].sample(@random)
      end
    end

    private def order : String
      %w[== != < <= > >=].sample(@random)
    end

    # A plain value of `type`, of before the call as often as not.
    private def seen(type : String, after : Bool) : String
      text = simple(type)
      after && @random.rand < 0.5 ? aged(text) : text
    end

    private def aged(text : String) : String
      text.gsub(/@xs\.size|@s\.size|@[a-z]\w*/) { |name| name == "@xs" ? name : "old(#{name})" }
    end

    # Whether a clause may use `text`: it names no local and calls nothing.
    private def known?(text : String) : Bool
      !text.matches?(/"x#|\b[a-z]\d+\b|\bm\d\(|\bp\b|\bq\b|\bxs\b|@xs\[|Answer/)
    end

    private def simple(type : String) : String
      names = @scope.select { |name, each| each == type && name.matches?(/\A(?:@.*|a|n|[vuie]\d+)\z/) }.keys
      return names.sample(@random) if !names.empty? && @random.rand < 0.6
      case type
      when "int"  then @random.rand < 0.2 ? "(#{simple("int")} + 1)" : "#{INTS.sample(@random)}_i32".sub("-", "-")
      when "size" then [@scope.has_key?("@k") ? "@xs.size" : "1_usize", "#{SIZES.sample(@random)}_usize"].sample(@random)
      else             expr(type, 0)
      end
    end

    private def name(letter : String) : String
      @names += 1
      "#{letter}#{@names}"
    end

    private def condition : String
      expr("bool", 1)
    end

    # An expression of `type`, nested at most `depth` deep.
    private def expr(type : String, depth : Int32) : String
      names = @scope.select { |_, each| each == type }.keys
      return names.sample(@random) if !names.empty? && @random.rand < (depth == 0 ? 0.7 : 0.3)
      if depth > 0 && @random.rand < 0.15
        return "(#{condition_at(depth - 1)} ? #{expr(type, depth - 1)} : #{expr(type, depth - 1)})" unless type.in?("opt", "answer")
      end
      if depth > 0 && !@in_each && @random.rand < 0.12 && (called = call(type))
        return called
      end
      case type
      when "int"    then int(depth)
      when "size"   then size(depth)
      when "bool"   then bool(depth)
      when "opt"    then opt(depth)
      when "colour" then "Colour::#{%w[Red Green Blue].sample(@random)}"
      when "text"   then text(depth)
      else               "Answer.new(#{expr("int", depth.clamp(0, 1))}, #{["nil", "\"bad\"", "(#{condition_at(0)} ? \"x\" : nil)"].sample(@random)})"
      end
    end

    private def condition_at(depth : Int32) : String
      expr("bool", depth)
    end

    private def int(depth : Int32) : String
      return "#{INTS.sample(@random)}_i32" if depth == 0
      a, b = expr("int", depth - 1), expr("int", depth - 1)
      case @random.rand(14)
      when 0, 1 then "(#{a} + #{b})"
      when 2    then "(#{a} - #{b})"
      when 3    then "(#{a} * #{factor})"
      when 4    then "(#{a} / #{factor})"
      when 5, 6 then "(#{a} % #{{2, 3, 7}.sample(@random)}_i32)"
      when 7    then "(#{a} &+ #{b})"
      when 8    then "(#{a} &* #{factor})"
      when 9    then "#{a}.#{%w[min max].sample(@random)}(#{b})"
      when 10   then "(#{array}[#{expr("size", depth - 1)}]? || #{b})"
      when 11   then "(@o || #{b})"
      when 12   then "(#{expr("size", depth - 1)} % 9_usize).to_i32"
      else           "(-#{a})"
      end
    end

    # What a product multiplies by: a constant, as z3 seldom settles the
    # product of two unknowns.
    private def factor : String
      @random.rand < 0.05 ? expr("int", 0) : "#{{2, 3, -1, 10}.sample(@random)}_i32"
    end

    private def size(depth : Int32) : String
      return "#{SIZES.sample(@random)}_usize" if depth == 0
      a, b = expr("size", depth - 1), expr("size", depth - 1)
      case @random.rand(8)
      when 0, 1 then "#{array}.size"
      when 2    then "(#{a} + #{b})"
      when 3    then "(#{a} - #{b})"
      when 4    then "(#{a} % #{{2, 3, 5}.sample(@random)}_usize)"
      when 5    then "#{expr("text", 0)}.size"
      when 6    then "#{a}.#{%w[min max].sample(@random)}(#{b})"
      else           @scope.has_key?("p") ? "#{%w[p q].sample(@random)}.size" : "(#{a} / 2_usize)"
      end
    end

    private def bool(depth : Int32) : String
      return %w[true false].sample(@random) if depth == 0 && @random.rand < 0.2
      type = {"int", "size"}.sample(@random)
      low = (depth - 1).clamp(0, 9)
      case @random.rand(11)
      when 0 then depth > 0 ? "(#{bool(low)} && #{bool(low)})" : "@flag"
      when 1 then depth > 0 ? "(#{bool(low)} || #{bool(low)})" : "@flag"
      when 2 then "!(#{bool(low)})"
      when 3 then "#{@scope.keys.select { |name| @scope[name] == "opt" }.sample(@random)}.nil?"
      when 4 then "@c.#{%w[red? green? blue?].sample(@random)}"
      when 5 then "#{array}.empty?"
      else        "(#{expr(type, low)} #{order} #{expr(type, low)})"
      end
    end

    private def opt(depth : Int32) : String
      case @random.rand(depth == 0 ? 2 : 4)
      when 0 then "nil"
      when 1 then "@o"
      when 2 then "#{array}[#{expr("size", depth - 1)}]?"
      else        expr("int", depth - 1)
      end
    end

    private def text(depth : Int32) : String
      case @random.rand(depth == 0 ? 2 : 4)
      when 0 then "\"\""
      when 1 then "\"ab\""
      when 2 then "\"x\#{#{expr("int", 0)}}\""
      else        "(@s + #{["\"\"", "\"x\"", "\"ab\""].sample(@random)})"
      end
    end

    private def array : String
      @scope.select { |_, type| type == "array" }.keys.push("@xs").sample(@random)
    end

    # A call of a method already written that gives a `type`, or any when nil.
    private def call(type : String?) : String?
      found = @methods.select { |each| (type.nil? || each.ret == type) && !(each.mutates && @reads_only) }
      shape = found.sample(@random) if !found.empty?
      return unless shape
      @touched.concat(shape.writes)
      "#{shape.name}(#{expr("int", 0)}, #{expr("size", 0)}#{", #{array}" if shape.array})" unless shape.array && @reads_only
    end

    private def block(count : Int32, indent : Int32, depth : Int32) : Nil
      outer = @scope.dup
      count.times { statement(indent, depth) }
      @scope = outer if depth > 0
    end

    private def put(indent : Int32, text : String) : Nil
      @lines << "#{" " * indent}#{text}"
    end

    private def statement(indent : Int32, depth : Int32) : Nil
      return piles(indent) if @scope.has_key?("p") && !@in_each && @random.rand < 0.25
      case @random.rand(26)
      when 0, 1, 2    then declare(indent)
      when 3, 4, 5, 6 then assign(indent)
      when 7, 8       then change_array(indent)
      when 9, 10      then branch(indent, depth)
      when 11, 12     then loop_(indent, depth)
      when 13         then put(indent, "unreachable if #{condition}")
      when 14         then each(indent, depth)
      when 15         then case_(indent, depth)
      when 16         then give_back(indent)
      when 17         then piles(indent)
      when 18         then narrow(indent, depth)
      when 19, 20     then snapshot(indent)
      when 21, 22     then unchanged(indent)
      when 23, 24, 25 then watch(indent, depth)
      else
        called = call(nil) unless @in_each
        called ? put(indent, called) : assign(indent)
      end
    end

    private def declare(indent : Int32) : Nil
      type = %w[int int size size bool opt text array].sample(@random)
      return declare_array(indent) if type == "array"
      value = expr(type, 2)
      made = name("v")
      put(indent, "#{made} : #{TYPES[type]} = #{value}")
      @scope[made] = type
    end

    # A local that keeps what something holds now.
    private def snapshot(indent : Int32) : Nil
      sources = @scope.select { |name, type| type.in?("int", "size", "bool") && name.matches?(/\A(?:@|v)/) }.keys
      sources.concat(%w[p.size q.size p.pushed q.pushed]) if @scope.has_key?("p")
      source = sources.push("@xs.size").sample(@random)
      made = name("z")
      put(indent, "#{made} = #{source}")
      @scope[made] = @scope[source]? || "size"
      @sources[made] = source
    end

    # Does something that may change values, and claims that up to three that
    # it is known to touch are as they were.
    private def watch(indent : Int32, depth : Int32) : Nil
      at, from, outer = @lines.size, @touched.size, @scope.dup
      case @random.rand(6)
      when 0, 1, 2
        called = @in_each ? nil : call(nil)
        called ? put(indent, called) : loop_(indent, depth)
      when 3 then change_array(indent)
      when 4 then piles(indent)
      else        loop_(indent, depth)
      end
      sources = @touched[from..].select { |each| (type = outer[each.split('.')[0]]? || (each == "@xs.size" ? "array" : nil)) && type != "text" && type != "opt" }
      sources.uniq.sample(3, @random).each do |source|
        made = name("z")
        @lines.insert(at, "#{" " * indent}#{made} = #{source}")
        put(indent, "unreachable if #{made} != #{source}")
      end
    end

    # Claims that what a snapshot was taken of has not changed since.
    private def unchanged(indent : Int32) : Nil
      made = @sources.keys.select { |name| @scope.has_key?(name) }.sample(@random) if @sources.any? { |name, _| @scope.has_key?(name) }
      return snapshot(indent) unless made
      put(indent, "unreachable if #{made} != #{@sources[made]}")
    end

    private def declare_array(indent : Int32) : Nil
      made = name("w")
      put(indent, "#{made} = #{["[#{expr("int", 1)}, 2_i32]", @reads_only ? "[1_i32]" : array].sample(@random)}")
      @scope[made] = "array"
    end

    private def assign(indent : Int32) : Nil
      names = @scope.select { |name, type| name.matches?(@reads_only ? /\Av\d/ : /\A(?:@|v\d)/) && type != "array" }
      return declare(indent) if names.empty?
      target = names.keys.sample(@random)
      type = names[target]
      value = expr(type, 2)
      @assigned << {target, value} if target.starts_with?('@')
      @touched << target
      return put(indent, "#{target} #{%w[+= -=].sample(@random)} #{expr(type, 0)}") if type.in?("int", "size") && @random.rand < 0.3
      put(indent, "#{target} = #{value}")
    end

    private def change_array(indent : Int32) : Nil
      own = @scope.select { |_, type| type == "array" }.keys
      own << "@xs" << "@xs" unless @reads_only
      return declare(indent) if own.empty? || (@reads_only && own.none?(&.starts_with?('w')))
      xs = own.sample(@random)
      value = expr("int", 1)
      @touched << "#{xs}.size"
      case @random.rand(@in_each ? 1 : 8)
      when 0    then put(indent, "#{xs}[#{expr("size", 1)}]! = #{value} rescue nil")
      when 1, 2 then put(indent, "#{xs}.push(#{value})")
      when 3    then put(indent, "#{xs}.pop?")
      when 4    then put(indent, "#{xs}.shift?")
      when 5    then put(indent, "#{xs}.clear")
      when 6    then put(indent, "#{xs}.#{%w[sort_in_place reverse_in_place].sample(@random)}")
      else           put(indent, @reads_only ? "#{xs}.push(1)" : "Aid.grow(#{xs}, #{value})")
      end
    end

    private def branch(indent : Int32, depth : Int32) : Nil
      return assign(indent) if depth > 2
      put(indent, "if #{condition}")
      block(1 + @random.rand(2), indent + 2, depth + 1)
      if @random.rand < 0.6
        put(indent, "else")
        block(1 + @random.rand(2), indent + 2, depth + 1)
      end
      put(indent, "end")
    end

    private def narrow(indent : Int32, depth : Int32) : Nil
      return assign(indent) if depth > 2
      made = name("u")
      put(indent, "if #{made} = #{["@o", "#{array}[#{expr("size", 0)}]?"].sample(@random)}")
      outer = @scope.dup
      @scope[made] = "int"
      block(1 + @random.rand(2), indent + 2, depth + 1)
      @scope = outer
      put(indent, "end")
    end

    private def case_(indent : Int32, depth : Int32) : Nil
      return assign(indent) if depth > 2
      put(indent, "case #{expr("colour", 0).sub(/\AColour.*/, "@c")}")
      word = {"in", "when"}.sample(@random)
      %w[red? green? blue?].first(word == "in" ? 3 : 1 + @random.rand(2)).each do |test|
        put(indent, "#{word} .#{test}")
        block(1, indent + 2, depth + 1)
      end
      put(indent, "end")
    end

    private def loop_(indent : Int32, depth : Int32) : Nil
      return assign(indent) if depth > 1 || @loops > 2
      @loops += 1
      i = name("i")
      put(indent, "#{i} : USize = 0")
      put(indent, "while #{i} < #{@random.rand < 0.6 ? "#{1 + @random.rand(4)}_usize" : [expr("size", 0), "#{array}.size"].sample(@random)}")
      outer = @scope.dup
      @scope[i] = "size"
      claims = -> { (1 + @random.rand(3)).times { put(indent + 2, "maintains #{claim(nil, false)}") } }
      claims.call if top = @random.rand < 0.7
      put(indent + 2, "break if #{i} >= 6")
      first = @random.rand < 0.3
      put(indent + 2, "#{i} += 1") if first
      inner = @lines.size
      block(1 + @random.rand(3), indent + 2, depth + 1)
      claims.call if !top && @lines.size > inner
      put(indent + 2, "next if #{condition}") if first && @random.rand < 0.5
      put(indent + 2, "#{i} += 1") unless first
      put(indent, "end")
      @scope = outer
      @scope[i] = "size"
    end

    private def each(indent : Int32, depth : Int32) : Nil
      return assign(indent) if depth > 1 || @in_each
      e, i = name("e"), name("i")
      xs = array
      indexed = @random.rand < 0.5
      put(indent, indexed ? "#{xs}.each_with_index do |#{e}, #{i}|" : "#{xs}.each do |#{e}|")
      outer = @scope.dup
      @random.rand(3).times { put(indent + 2, "maintains #{claim(nil, false)}") }
      @scope[e] = "int"
      @scope[i] = "size" if indexed
      @in_each = true
      block(1 + @random.rand(2), indent + 2, depth + 1)
      @in_each = false
      @scope = outer
      put(indent, "end")
    end

    private def give_back(indent : Int32) : Nil
      # `method` knows the return type only through its signature line.
      header = @lines.reverse_each.find(&.starts_with?("  def ")) || return
      type = TYPES.find { |_, shown| header.ends_with?(") : #{shown}") }.try(&.[0]) || return assign(indent)
      return assign(indent) if @in_each
      put(indent, "return #{expr(type, 1)} if #{condition}")
    end

    private def piles(indent : Int32) : Nil
      return assign(indent) if @in_each || !@scope.has_key?("p")
      a, b = %w[p q].sample(@random), %w[p q].sample(@random)
      @touched << "p.size" << "q.size" << "p.pushed" << "q.pushed"
      case @random.rand(8)
      when 0, 1, 2 then put(indent, "#{a}.push(#{expr("int", 0)})")
      when 3       then put(indent, "#{a}.pop if #{b}.size > 0")
      when 4       then put(indent, "#{a}.pop if #{a}.size > 0")
      when 5       then put(indent, "#{a} = #{b}")
      when 6       then put(indent, "#{a} = Aid.same(#{b})")
      else              put(indent, "#{a}.wipe(#{condition})")
      end
    end
  end
end
