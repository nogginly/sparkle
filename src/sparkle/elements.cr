require "./prover"

module Sparkle
  # What an array's elements hold. The element at an index is read from the
  # changes that made the contents: the value written there, or that of the
  # contents before. In contents of which nothing is known it is a function
  # of the index, so that one index gives one value (spec, *CLI*).
  class Prover
    OWN_EQUALITY = "`==` runs the type's own code: ask with `is` whether the two are one"
    NOT_ITSELF   = "`is` needs two values whose types the prover knows, and not floats: a NaN is not itself"

    # The longest text of a term that is written out where it is used.
    SHORT = 40

    # The definition of an alias.
    ALIAS = /\A\(= (u_element_\w+) (.*)\)\z/m

    # The name of the type of `type`'s values, when each of them `is` itself
    # and is not nil; nil for a float, or a type that may hold one. "String"
    # is one that cannot change.
    private def kind(type : TypeNode?) : String?
      return unless type.is_a?(NamedType)
      return "Bool" if type.name == "Bool"
      return unless @instances.settled?(type, @decl)
      return type.cap.in?(nil, "val") ? "String" : "#{type.cap} String" if type.name == "String"
      Smt.integer(type) || members(type) || PonyType.to_sparkle(NamedType.new(0, 0, type.name, type.args))
    end

    # `a[i]`, `a[i]!` and `a[i]?`: the second raises when `i` is out of
    # range. In a clause that is a duty of the clause.
    private def index(e : Index) : Term
      byte(e).try { |found| return found }
      arr = array_value(e.recv)
      if (place = ClauseTypes.part(e)) && arr.nil?
        found = value(e.recv).parts.try(&.[place]?)
        raise Untranslatable.new if @clause && found.nil?
        @stirred ||= found.nil?
        operated(e, e.recv) unless found
        return found || fresh("value")
      end
      raise Untranslatable.new if @clause && (arr.nil? || e.args.size != 1 || !(e.nilable || e.bang))
      @stirred ||= arr.nil?
      value(e.recv) unless arr
      args = e.args.map { |arg| value(arg) }
      operated(e, e.recv, args) unless arr
      return possible_index(e, arr.try(&.array), args) if e.nilable
      return fresh("value") unless e.bang
      read(arr.try(&.array), args)
    end

    private def possible_index(e : Index, id : String?, args : Array(Term)) : Term
      return fresh("value") unless args.size == 1
      return possible(id, int(args[0])) if id
      fresh("value")
    end

    # `a[i]!`, where `a` is the array `id`, if known.
    private def read(id : String?, args : Array(Term)) : Term
      if @clause && id
        inside = "(< #{int(args[0])} #{@vars[id].text})"
        @sides.try(&.<<(inside))
        return element(id, args[0].text, inside)
      end
      out_of_range(id, args)
      id && args.size == 1 && args[0].int ? element(id, args[0].text, "true") : fresh("value")
    end

    # The element of array `id` at `index`, which lies in the array where
    # `inside` holds. One of an array that another reference may change is
    # listed with the sizes of such arrays.
    private def element(id : String, index : String, inside : String) : Term
      raise Untranslatable.new if @clause && index.includes?(ELEMENT)
      type = @elements[id]?
      state = contents(id)
      index = alias_of(index, true) if index.size > SHORT
      found = state ? element_of(state, index, type) : lasting { fresh("element", Smt.integer(type), type) }
      found = listed(id, found) unless @trusted.includes?(id)
      element_facts(id, found, inside)
      found
    end

    # `a[i]?`: the element of array `id` at `index`, or nil where `inside`
    # does not hold.
    private def possible(id : String, index : String, inside = "(< #{index} #{@vars[id].text})") : Term
      found = element(id, index, inside)
      present = found.present
      return found.copy_with(present: inside) if present == "true"
      found.copy_with(present: "(and #{inside} #{present || flag})")
    end

    # `x || d` in a clause, `x` an optional number, string or object: `x`
    # where it is not nil, and `d` elsewhere.
    private def fallback(e : Binary, x : Term) : Term
      raise Untranslatable.new unless x.int
      present = x.present.as(String)
      return value(e.right) if present == "false"
      other = guarded("(not #{present})") { value(e.right) }
      return Term.new("(or #{present} #{other.text})", false, present: "true") unless other.int
      choose([{present, x.copy_with(present: "true")}, {"(not #{present})", other}])
    end

    # The element at `index` of the contents `state`, the same term each
    # time it is asked.
    private def element_of(state : String, index : String, type : TypeNode?) : Term
      key = "#{state}|#{index}"
      @read[key]? || begin
        found = @read[key] = lasting { traced(state, index, type) }
        index_read(state, index, type)
        found
      end
    end

    private def traced(state : String, index : String, type : TypeNode?) : Term
      change = @contents[state]? || return function(state, index, type)
      before = ->(at : String) { (from = change.from) ? element_of(from, at, type) : function(state, at, type) }
      case change.kind
      in .made?
        change.values.each_with_index.to_a.reverse!.reduce(nil.as(Term?)) do |rest, (v, i)|
          rest ? where(index, i.to_s, fitting(v, type), rest) : where(index, i.to_s, fitting(v, type), function(state, index, type))
        end || function(state, index, type)
      in .filled?            then fitting(change.values[0], type)
      in .added?, .replaced? then where(index, change.at, fitting(change.values[0], type), before.call(index))
      in .fronted?           then where(index, "0", fitting(change.values[0], type), before.call(shifted(index, -1)))
      in .inserted?          then where(index, change.at, fitting(change.values[0], type), choice("(< #{index} #{change.at})", before.call(index), before.call(shifted(index, -1))))
      in .popped?            then before.call(index)
      in .shifted?           then before.call(shifted(index, 1))
      in .deleted?           then choice("(< #{index} #{change.at})", before.call(index), before.call(shifted(index, 1)))
      in .cleared?           then function(state, index, type)
      in .framed?            then change.places.reduce(before.call(index)) { |rest, place| changed_at(place, index, function(state, index, type), rest) }
      in .joined?
        named(choose(change.joins.map { |guard, joined| {guard, element_of(joined, index, type)} }))
      end
    end

    # `v` where `place` is or takes in `index`, and `rest` elsewhere.
    private def changed_at(place : Spot, index : String, v : Term, rest : Term) : Term
      there = place.guard == "true" ? v : choice(place.guard, v, rest)
      place.at.try { |found| where(index, found, there, rest) } || there
    end

    # `v` where `index` is `place`, and `rest` elsewhere.
    private def where(index : String, place : String, v : Term, rest : Term) : Term
      return v if index == place
      return rest if fixed(index) && fixed(place)
      choice("(= #{index} #{place})", v, rest)
    end

    private def choice(cond : String, yes : Term, no : Term) : Term
      named(choose([{cond, yes}, {"(not #{cond})", no}]))
    end

    # The number that an index's text is, when it is one.
    private def fixed(index : String) : BigInt?
      BigInt.new(index) if index.matches?(/\A\d+\z/)
    end

    private def shifted(index : String, by : Int32) : String
      if n = fixed(index)
        return Smt.number(n + by)
      end
      "(+ #{index} #{Smt.number(BigInt.new(by))})"
    end

    # `v` as an element of the type `type`; an unknown one when the prover
    # does not hold it as such.
    private def fitting(v : Term, type : TypeNode?) : Term
      if type.is_a?(TupleType)
        parts = v.parts
        return fresh("element", type: type) unless parts && parts.size == type.types.size
        return tuple(parts.zip(type.types).map { |part, each| fitting(part, each) })
      end
      model = fresh("element", type: type)
      return v.copy_with(array: nil, object: nil) if v.present == "false" && model.optional?
      return model if v.int != model.int || (v.parts && model.kind)
      present = model.optional? ? v.present || flag : model.present || v.present
      Term.new(v.text, v.int, present: present == "true" && model.optional? ? PRESENT : present, members: model.members, kind: model.kind)
    end

    # The element at `index` of contents, named `state`, that the walk knows
    # nothing of.
    private def function(state : String, index : String, type : TypeNode?) : Term
      if optional?(type) && (held = without_nil(type))
        return function(state, index, held).copy_with(present: applied("#{state}_p", index, "Bool"))
      end
      if type.is_a?(TupleType)
        return tuple(type.types.map_with_index { |part, i| function("#{state}_#{i}", index, part) })
      end
      bool = type.is_a?(NamedType) && type.name == "Bool"
      int, enum_name, named = Smt.integer(type), members(type), kind(type)
      text = applied(state, index, bool ? "Bool" : "Int")
      @facts << Smt.in_range(text, int) if int
      @facts << member(text, enum_name) if enum_name
      @untyped << state unless int || bool || enum_name
      Term.new(text, !bool, present: named || never_nil?(type) ? "true" : nil, members: enum_name, kind: named)
    end

    private def applied(function : String, arg : String, result : String) : String
      @decls << "(declare-fun #{function} (Int) #{result})" if @functions.add?(function)
      "(#{function} #{arg})"
    end

    # `t` under a short name, so that reads of reads stay small.
    private def named(t : Term) : Term
      return t if t.text.size <= SHORT
      Term.new(alias_of(t.text, t.int), t.int, present: t.present, members: t.members, parts: t.parts.try(&.map { |part| named(part) }), kind: t.kind)
    end

    private def listed(id : String, t : Term) : Term
      parts = t.parts.try(&.map { |part| listed(id, part) })
      text = alias_of(t.text, t.int)
      share(id, text)
      present = t.present
      if present && !present.in?("true", "false", PRESENT)
        present = alias_of(present, false)
        share(id, present)
      end
      Term.new(text, t.int, present: present, members: t.members, parts: parts, kind: t.kind)
    end

    # A name for the value `text`, the same one each time.
    private def alias_of(text : String, int : Bool) : String
      @names[text]? || (@names[text] = new_alias(text, int))
    end

    private def new_alias(text : String, int : Bool) : String
      sym = symbol("u_element")
      @decls << "(declare-const #{sym} #{int ? "Int" : "Bool"})"
      @definitions << "(= #{sym} #{text})"
      @untyped << sym if int && untyped?(text)
      sym
    end

    # The symbols in the claim of `query`, and in what the aliases among
    # them stand for, with those that a fact among `passing` relates to one.
    private def mentioned(query : Smt::Query, passing : Set(String)) : Set(String)
      texts = query.facts.compact_map { |fact| (found = fact.match(ALIAS)) ? {found[1], found[2]} : nil }.to_h
      seen = Set(String).new
      queue, related = [query.claim], [] of String
      while text = queue.pop?
        text.scan(/[A-Za-z_]\w*/) { |found| queue << texts.fetch(found[0], "") if seen.add?(found[0]) }
      end
      passing.map { |fact| fact.scan(/[A-Za-z_]\w*/).map(&.[0]) }.each { |symbols| related.concat(symbols) if symbols.any? { |symbol| seen.includes?(symbol) } }
      seen.concat(related)
    end

    # The block's result; the facts it adds, which are about new symbols
    # only, hold in every branch.
    private def lasting(& : -> Term) : Term
      before = @facts.size
      found = yield
      @definitions.concat(@facts.pop(@facts.size - before))
      found
    end

    # `a is b` and `a isnt b`: known for two values of one type whose values
    # are each the same as themselves, and for a test for nil.
    private def identity(e : Binary) : Term
      l, r = compared(e)
      same = if tested = {e.left, e.right}.index { |side| nil_literal?(side) }
               (tested == 0 ? r : l).present.try { |present| "(not #{present})" }
             else
               identical(l, r)
             end
      raise Untranslatable.new(NOT_ITSELF) if @clause && same.nil?
      same ||= flag
      Term.new(e.op == "isnt" ? "(not #{same})" : same, false, present: "true")
    end

    private def compared(e : Binary) : {Term, Term}
      {value(e.left), value(e.right)}
    rescue ex : Untranslatable
      raise Untranslatable.new(ex.message || NOT_ITSELF)
    end

    private def identical(l : Term, r : Term) : String?
      return if l.kind.nil? || l.kind != r.kind || l.int != r.int
      a, b = l.present || return, r.present || return
      "(and (= #{a} #{b}) (=> #{a} (= #{l.text} #{r.text})))"
    end

    # The letters of the string `t`: two strings may be equal and not be
    # one object.
    private def letters(t : Term) : String
      applied("spk_letters", t.text, "Int")
    end

    # The string that `e` gives, when it is a local, a parameter, a field,
    # `result`, a literal, or in a clause `x || d`, known to be one. A clause
    # reads an optional one only where it is not nil.
    private def string_value(e : Expr) : Term?
      found = case e
              when Paren     then return string_value(e.expr)
              when Ident     then @vars[e.name]?
              when IVarRef   then @vars["@#{e.name}"]?
              when ResultRef then @vars["result"]?
              when StrLit    then string(e)
              when Binary    then value(e) if @clause && e.op.in?("||", "+")
              when Call      then lasting_field(e)
              end
      return unless found && found.text != ELEMENT
      return unless found.kind == "String" || (@clause && found.present == "false")
      if found.optional?
        return unless @clause
        @sides.try(&.<<(found.present.as(String)))
      end
      found
    end

    # `s.size` or `s.empty?`, for a string that `string_value` knows.
    private def string_size(e : Call, recv : Expr) : Term?
      return unless e.args.empty? && e.name.in?("size", "empty?")
      size = length(string_value(recv) || return)
      e.name == "size" ? Term.new(size, true) : Term.new("(= #{size} 0)", false)
    end

    # The number of bytes of the string `t`, the same for equal strings: a
    # `String` does not change.
    private def length(t : Term) : String
      measured(applied("spk_length", letters(t), "Int")) { |size| Smt.size(size) }
    end

    # A name for the number `text`, the same one each time, with its range.
    private def measured(text : String, & : String -> String) : String
      @lengths[text] ||= begin
        name = symbol("u_length")
        @decls << "(declare-const #{name} Int)"
        @definitions << "(= #{name} #{text})" << yield name
        name
      end
    end

    # `s[i]?`, or `s[i]!`, which raises when `i` is out of range: the byte at
    # `i`, the same one each time.
    private def byte(e : Index) : Term?
      return unless e.args.size == 1 && (e.nilable || e.bang)
      t = string_value(e.recv) || return
      index = int(value(e.args[0]))
      raise Untranslatable.new if @clause && index.includes?(ELEMENT)
      inside = "(< #{index} #{length(t)})"
      if e.nilable
        present = inside
      elsif @clause
        @sides.try(&.<<(inside))
      else
        may_raise(inside)
      end
      @decls << "(declare-fun spk_byte (Int Int) Int)" if @functions.add?("spk_byte")
      found = measured("(spk_byte #{letters(t)} #{index})") { |name| Smt.in_range(name, "U8") }
      Term.new(found, true, present: present || "true", kind: "U8")
    end

    # The string that a literal with an interpolation gives: one with at
    # least the bytes written around it.
    private def interpolated(e : StrLit) : Term
      found = fresh("string", type: NamedType.new(e.line, e.col, "String"))
      least = e.parts.sum { |part| part.is_a?(String) ? Escapes.string(part).try(&.bytesize) || 0 : 0 }
      @definitions << "(>= #{length(found)} #{least})"
      found
    end

    # `a + b`, where `a` is a string: its size is that of the two, and its
    # letters follow from theirs; nil when `a` is not one.
    private def joined(a : Term, b : Term) : Term?
      return if a.kind != "String" || a.optional?
      raise Untranslatable.new if @clause && {a, b}.any?(&.text.includes?(ELEMENT))
      found = fresh("string", type: NamedType.new(0, 0, "String"))
      if b.kind != "String" || b.optional?
        raise Untranslatable.new if @clause
        @definitions << "(>= #{length(found)} #{length(a)})"
        return found
      end
      @decls << "(declare-fun spk_joined (Int Int) Int)" if @functions.add?("spk_joined")
      @definitions << "(= #{letters(found)} (spk_joined #{letters(a)} #{letters(b)}))"
      @definitions << "(= #{length(found)} (+ #{length(a)} #{length(b)}))"
      found
    end

    # `x.name`, for an object `x` whose `name` gives a field that keeps its
    # value once the object is made: a function of which object `x` is. Nil
    # for any other call.
    private def lasting_field(e : Call) : Term?
      return unless e.args.empty? && e.named.empty? && e.block.nil?
      x = e.recv.try { |recv| known_object(recv, e.name) }
      return if x.nil? || x.array || x.text.includes?(ELEMENT) || (tracked(x) && !e.recv.is_a?(ResultRef))
      decl = @named[x.kind]? || return
      field = lasting_name(decl, e.name) || return
      if x.optional?
        return unless @clause
        @sides.try(&.<<(x.present.as(String)))
      end
      ruled(decl, x)
      part(decl, field, x)
    end

    # The value of `x`'s field `field`, which lasts.
    private def part(decl : TypeDecl, field : Field, x : Term) : Term
      function = "spk_field_#{decl.name}_#{field.name}"
      type = without_nil(field.type).as(NamedType)
      present = optional?(field.type) ? applied("#{function}_p", x.text, "Bool") : "true"
      return Term.new(applied(function, x.text, "Bool"), false, present: present, kind: "Bool") if type.name == "Bool"
      enum_name, int = members(type), Smt.integer(type)
      found = applied(function, x.text, "Int")
      if int || enum_name
        found = measured(found) { |name| int ? Smt.in_range(name, int) : member(name, enum_name.as(String)) }
      else
        found = alias_of(found, true)
        @untyped << found
      end
      Term.new(found, true, present: present, members: enum_name, kind: kind(type))
    end

    # Notes what the new object `x` holds in the fields that last, from its
    # `state`.
    private def lasting(decl : TypeDecl, x : Term, state : Hash(String, Term)) : Nil
      decl.fields.each do |field|
        next unless lasting_field?(decl, field)
        value = state["@#{field.name}"]? || next
        read = part(decl, field, x)
        present = value.present
        @facts << "(= #{read.present} #{present})" if read.optional? && present
        next if present == "false" || value.int != read.int
        @facts << "(= #{read.text} #{value.text})"
      end
    end

    # Assumes what the type of `x` maintains of the fields that last, which
    # held once the constructor was done.
    private def ruled(decl : TypeDecl, x : Term) : Nil
      present = x.present
      return if @ruling || decl.maintains.empty? || present.nil?
      @ruling = true
      scope = decl.fields.select { |field| lasting_field?(decl, field) }.to_h { |field| {"@#{field.name}", part(decl, field, x)} }
      clause, early = @clause, @early
      guarded(present) { in_scope(scope, scope, decl) { decl.maintains.each { |each| assume(each) } } }
      @clause, @early = clause, early
      decl.methods.each { |method| @assumed << "#{decl.name}.#{method.name}" if method.self_recv }
    ensure
      @ruling = false
    end

    # The object that a variable, `result` or an element of an array holds,
    # of which `name` is to be read.
    private def known_object(e : Expr, name : String) : Term?
      case e
      when Paren     then known_object(e.expr, name)
      when Ident     then @vars[e.name]?
      when IVarRef   then @vars["@#{e.name}"]?
      when ResultRef then @vars["result"]?
      when Index     then value(e) if @clause || lasting_part?(e, name)
      end
    end

    # Whether `e` is an element, `a[i]!`, whose `name` is a lasting field.
    private def lasting_part?(e : Index, name : String) : Bool
      id = e.bang ? array_value(e.recv).try(&.array) : nil
      decl = @named[kind(id.try { |array| @elements[array]? })]?
      !decl.nil? && !lasting_name(decl, name).nil?
    end

    # The field that `decl`'s `name` gives, when it is a plain getter of one
    # that lasts.
    private def lasting_name(decl : TypeDecl, name : String) : Field?
      read = getter(name, decl).as?(IVarRef) || return
      return unless decl.methods.find { |method| method.name == name && !method.self_recv }.try(&.guarantees.empty?)
      decl.fields.find { |field| field.name == read.name && lasting_field?(decl, field) }
    end

    # Whether only the constructors set `field`, before any other code may
    # see the object, and it holds a plain value or an object, or nil.
    private def lasting_field?(decl : TypeDecl, field : Field) : Bool
      return false if !class_type?(decl) || !decl.tparams.empty? || leaks?(decl) || !fixed(decl).includes?(field.name)
      type = without_nil(field.type)
      return false unless type.is_a?(NamedType) && type.args.empty?
      type.name == "Bool" || !(Smt.integer(type) || members(type)).nil? || kind(type) == "String" || (@named.has_key?(type.name) && never_nil?(type))
    end

    # The string that a literal without interpolation is.
    private def string(e : StrLit) : Term?
      text = e.parts.map { |part| part.is_a?(String) ? Escapes.string(part) || return : return }.join
      found = fresh("string", type: NamedType.new(e.line, e.col, "String"))
      @definitions << "(= #{letters(found)} #{@literals[text] ||= @literals.size})" << "(= #{length(found)} #{text.bytesize})"
      found
    end
  end
end
