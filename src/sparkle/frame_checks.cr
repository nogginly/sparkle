require "./contracts"
require "./parser"

module Sparkle
  # The check of a method's `modifies` clause (spec, *`modifies`*): before
  # the body runs, each field that is not listed is kept, and each array
  # whose slots are not all listed is copied; after it, they are compared.
  class Contracts
    # Statements that keep what `modifies` compares, for the method whose
    # clauses are being made.
    @keeps = [] of Expr

    # An array param whose slots a call may change for its caller.
    def self.lent?(param : Param) : Bool
      type = param.type
      type.is_a?(NamedType) && type.name == "Array" && type.cap.in?(nil, "ref")
    end

    def self.array?(type : TypeNode?) : Bool
      type.is_a?(NamedType) && type.name == "Array"
    end

    # Raises a `ParseError` where `m`'s `modifies` may not stand, or lists
    # what is no field or array.
    private def validate_places(m : Method) : Nil
      clause = m.guarantees.find(&.cond.is_a?(Places)) || return
      places = clause.cond.as(Places)
      if @decl.kind.in?("trait", "interface")
        raise ParseError.new("`modifies` cannot stand in #{@decl.kind == "trait" ? "a trait" : "an interface"}, which has no fields to list: state it in the types that define `#{m.name}`", clause.line, clause.col)
      end
      raise ParseError.new("a constructor cannot have `modifies`: it gives every field its first value", clause.line, clause.col) if m.self_recv
      places.items.each { |item| validate_place(m, item) }
    end

    private def validate_place(m : Method, item : Expr) : Nil
      slot = item.is_a?(Index)
      place = item.is_a?(Index) ? item.recv : item
      name = Places.name(place) || return
      type = if place.is_a?(IVarRef)
               (@decl.fields.find { |field| field.name == place.name } || raise ParseError.new("`#{name}` is not a field of `#{@decl.name}`", item.line, item.col)).type
             else
               param = m.params.find { |each| each.name == name } || raise ParseError.new("`#{name}` is not a parameter; a field is written `@#{name}`", item.line, item.col)
               raise ParseError.new("`modifies` can list a parameter only when it is an `Array` that the method may change", item.line, item.col) unless Contracts.lent?(param)
               param.type
             end
      return if !slot || Contracts.array?(type)
      raise ParseError.new("`#{name}` is not an `Array`, so `modifies` cannot list a slot of it: write `#{name}`", item.line, item.col)
    end

    # An array that a `modifies` speaks of: its name, what its variables in
    # the wrapper end in, and whether a field holds it.
    private record Compared, name : String, id : String, field : Bool

    # The checks that what `clause` does not list is as it was.
    private def place_checks(m : Method, clause : Clause, places : Places, params : Set(String)) : Array(Expr)
      out = [] of Expr
      arrays = compared(m)
      arrays.each do |array|
        @keeps.concat(snippet("spk_held_#{array.id} = #{array.name}", m, clause, params))
        places.slots(array.name).each_with_index do |index, k|
          at = view(index.clone, params, Set(String).new)
          out << Assign.new(clause.line, clause.col, ident(clause, "spk_slot_#{array.id}_#{k}"), at, NamedType.new(clause.line, clause.col, "USize"))
        end
      end
      @decl.fields.each_with_index do |field, i|
        name = "@#{field.name}"
        next if places.whole?(name) || arrays.any? { |array| array.name == name }
        @keeps.concat(snippet("spk_was_f#{i} = #{name}", m, clause, params))
        out.concat(snippet(<<-SPK, m, clause, params))
          spk_same_f#{i} = (#{name} is spk_was_f#{i}) || ((#{name} isnt #{name}) && (spk_was_f#{i} isnt spk_was_f#{i}))
          spk_fail("#{name} changed") unless spk_same_f#{i}
          SPK
      end
      arrays.each { |array| out.concat(slot_checks(m, clause, places, array, arrays, params)) unless places.whole?(array.name) }
      out
    end

    private def compared(m : Method) : Array(Compared)
      fields = @decl.fields.map_with_index { |field, i| Compared.new("@#{field.name}", "f#{i}", true) if Contracts.array?(field.type) }
      fields.compact + m.params.map_with_index { |param, i| Compared.new(param.name, "p#{i}", false) if Contracts.lent?(param) }.compact
    end

    # A slot of `array` is listed also when another of `arrays`, which is the
    # same array, lists it.
    private def slot_checks(m : Method, clause : Clause, places : Places, array : Compared, arrays : Array(Compared), params : Set(String)) : Array(Expr)
      name, id = array.name, array.id
      @keeps.concat(snippet("spk_was_#{id} = #{name}.clone", m, clause, params))
      out = array.field ? snippet("spk_fail(\"#{name} is another array\") unless #{name} is spk_held_#{id}", m, clause, params) : [] of Expr
      listed = arrays.compact_map do |other|
        same = other.id == id ? "true" : "(spk_held_#{id} is spk_held_#{other.id})"
        next same if places.whole?(other.name)
        slots = places.slots(other.name)
        "(#{same} && (#{slots.each_index.map { |k| "(spk_i_#{id} == spk_slot_#{other.id}_#{k})" }.join(" || ")}))" unless slots.empty?
      end
      out.concat(snippet(<<-SPK, m, clause, params))
        spk_i_#{id} : USize = 0
        while spk_i_#{id} < spk_was_#{id}.size || spk_i_#{id} < #{name}.size
          unless #{(listed << "false").join(" || ")}
            spk_same_#{id} = begin
              spk_a = spk_was_#{id}[spk_i_#{id}]!
              spk_b = #{name}[spk_i_#{id}]!
              (spk_a is spk_b) || ((spk_a isnt spk_a) && (spk_b isnt spk_b))
            rescue
              false
            end
            spk_fail("#{name}[\#{spk_i_#{id}}] changed") unless spk_same_#{id}
          end
          spk_i_#{id} &+= 1
        end
        SPK
    end

    # The statements `text` as part of `m`'s wrapper: fields and parameters
    # read as a clause reads them, and `spk_fail(why)` a failure of `clause`.
    private def snippet(text : String, m : Method, clause : Clause, params : Set(String)) : Array(Expr)
      found = Parser.statements(text)
      locals = Set{"spk_fail"}
      Walk.each(found) { |e| locals << e.name if e.is_a?(Ident) && e.name.starts_with?("spk_") }
      found.map do |stmt|
        settle(stmt, clause)
        failing(view(stmt, params, locals), m, clause)
      end
    end

    # Puts `node` and all in it at `at`, before any use of what it declares.
    private def settle(node : Node, at : Node) : Nil
      node.line, node.col = at.line, at.col
      node.name_line, node.name_col = at.line, at.col if node.is_a?(Call)
      node.each_node { |each| settle(each, at) }
    end

    private def failing(e : Expr, m : Method, clause : Clause) : Expr
      if e.is_a?(Call) && e.name == "spk_fail"
        why = e.args[0].as(StrLit).parts
        start = "#{place(clause)}: contract failed in #{Rules.without_holders(label(m))}: modifies #{escape(clause.text)}: "
        message = StrLit.new(clause.line, clause.col, [start.as(String | Expr)] + why)
        return Call.new(clause.line, clause.col, TypeRef.new(clause.line, clause.col, NamedType.new(clause.line, clause.col, SUPPORT)), "fail", [message] of Expr, [] of NamedArg, nil, true, clause.line, clause.col)
      end
      Walk.map_children(e) { |child| failing(child, m, clause) }
      e
    end
  end
end
