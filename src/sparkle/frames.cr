require "./prover"
require "./frame_checks"

module Sparkle
  # What a `modifies` clause does not list (spec, *`modifies`*). The method
  # must leave it as it was; a caller that the walk does not follow into the
  # method takes that as given.
  class Prover
    # Whether `m` states a `modifies`.
    private def places_of(m : Method) : Places?
      m.guarantees.each { |clause| (cond = clause.cond).is_a?(Places) && return cond }
      nil
    end

    # Gives each field of `decl` that the prover knows nothing of a name of
    # its own, so that it can be told whether it changed.
    private def name_fields(decl : TypeDecl) : Nil
      decl.fields.each do |field|
        name = "@#{field.name}"
        @vars[name] ||= fresh("f_#{field.name}", Smt.integer(field.type), field.type)
      end
    end

    # What `clause` does not list must be as it was when the method began.
    private def prove_places(clause : Clause, places : Places, where : String) : Nil
      what = "modifies #{clause.text}#{where}"
      op = Drops.guarantees(@label)
      saved = @vars
      @vars = @vars.merge({"result" => @result}.compact)
      claims = [] of {String, String}
      decl = @decl || return
      decl.fields.each do |field|
        name = "@#{field.name}"
        next if places.whole?(name)
        claims << (array?(field.type) ? slots_claim(name, places, @vars[name]?) : {"#{name} may change", unchanged(@entry[name]?, @vars[name]?, field.type)})
      end
      (@method.try(&.params) || [] of Param).each do |param|
        claims << slots_claim(param.name, places, @entry[param.name]?) if Contracts.lent?(param) && !places.whole?(param.name)
      end
      claims.reject! { |_, claim| claim == "true" }
      claims << {"", "true"} if claims.empty?
      claims.each do |beside, claim|
        obligation(clause, what, claim, op)
        @obligations[-1] = @obligations[-1].copy_with(beside: beside) unless @silent
      end
    rescue ex : Untranslatable
      uncovered(clause, "#{what}: #{reason(ex)}", op.to_s)
    ensure
      @vars = saved if saved
    end

    # That a value of the type `type` is the one it was. Values that may be
    # of several types are only known to be the same by name.
    private def unchanged(was : Term?, now : Term?, type : TypeNode?) : String
      raise Untranslatable.new unless was && now
      a, b = was.present || "true", now.present || "true"
      a, b = {a, b}.map { |present| present == PRESENT ? "true" : present }
      return "true" if was.text == now.text && a == b
      if (parts = was.parts) && (others = now.parts) && parts.size == others.size
        types = type.as?(TupleType).try(&.types)
        return conjunction(parts.zip(others).map_with_index { |(x, y), i| unchanged(x, y, types.try(&.[i]?)) })
      end
      held = without_nil(type)
      raise Untranslatable.new if was.int != now.int || held.is_a?(IsectType) || held.is_a?(UnionType)
      same = "(= #{was.text} #{now.text})"
      a == "true" && b == "true" ? same : "(and (= #{a} #{b}) (=> #{a} #{same}))"
    end

    # That the slots of the array `name`, which holds `now`, are what they
    # were, but for those listed: asked of any one slot that is not.
    private def slots_claim(name : String, places : Places, now : Term?) : {String, String}
      was = @entry[name]?
      id = was.try(&.array)
      raise Untranslatable.new("the prover no longer knows which array `#{name}` is") unless id && now && @entry.has_key?(id) && @vars.has_key?(id)
      return {"#{name} may be another array", "false"} unless now.array == id
      slots = places.slots(name)
      beside = "#{name} may change#{" elsewhere" unless slots.empty?}#{late(places, slots)}"
      return {beside, "true"} if @entry[id].text == @vars[id].text && @entry["%#{id}"]? == @vars["%#{id}"]?
      sides = [] of String
      slot = fresh("slot", "USize").text
      listed = exempt(id, places, sides).map { |place| "(and #{place.guard} #{place.at.try { |index| "(= #{slot} #{index})" } || "true"})" }
      @inputs[slot] = "slot"
      inside, inside_now = "(< #{slot} #{@entry[id].text})", "(< #{slot} #{@vars[id].text})"
      after = element(id, slot, inside_now)
      saved, @vars = @vars, @entry
      before = begin
        element(id, slot, inside)
      ensure
        @vars = saved
      end
      same = "(and (= #{inside} #{inside_now}) (=> #{inside} #{unchanged(before, after, @elements[id]?)}))"
      claim = listed.empty? ? same : "(=> (not (or false #{listed.join(' ')})) #{same})"
      {beside, conjunction(sides + [claim])}
    end

    # The places of array `id` that `places` lists, under its own name or that
    # of an array that may be the same one.
    private def exempt(id : String, places : Places, sides : Array(String)) : Array(Spot)
      params = (@method.try(&.params) || [] of Param).select { |param| Contracts.lent?(param) }.map(&.name)
      names = (@decl.try(&.fields) || [] of Field).select { |field| array?(field.type) }.map { |field| "@#{field.name}" } + params
      names.flat_map do |name|
        guard = @entry[name]?.try(&.array).try { |other| one_array(id, other) } || next [] of Spot
        next [Spot.new(nil, guard)] if places.whole?(name)
        indices(places.slots(name), sides).map { |index| Spot.new(index, guard) }
      end
    end

    # A hint for an index that reads a field which `places` lists: it is
    # read at the end.
    private def late(places : Places, slots : Array(Expr)) : String
      moved = nil
      slots.each { |slot| moved ||= now_read(slot) { |field| places.whole?(field) || !places.slots(field).empty? } }
      moved ? " (the index reads `#{moved}` at the end: `old(…)` reads it at the start)" : ""
    end

    # The first field that `e` reads outside `old`, for which the block is true.
    private def now_read(e : Expr, &block : String -> Bool) : String?
      return if e.is_a?(Old)
      name = Places.name(e) if e.is_a?(IVarRef)
      return name if name && block.call(name)
      found = nil
      Walk.map_children(e) do |child|
        found ||= now_read(child, &block)
        child
      end
      found
    end

    # The values of the indices `slots`, with what computing them needs
    # added to `sides`.
    private def indices(slots : Array(Expr), sides : Array(String)) : Array(String)
      outer, @sides = @sides, sides
      @early = [] of String
      found = slots.map { |slot| int(clause_term(slot)) }
      sides.concat(@early)
      found
    ensure
      @sides = outer
    end

    # What the walk knew before a call whose method states a `modifies`.
    private record Before, vars : Hash(String, Term), trusted : Set(String)

    # After a call of `m` that the walk did not follow, on this object when
    # `own`, or on the object `id`: what its `modifies` does not list is as it
    # was `before`. `scope` holds the arguments and `entry` what `old` reads.
    private def reframe(target : {TypeDecl, Method, Bool}, id : String?, before : Before, scope : Hash(String, Term), entry : Hash(String, Term), result : Term) : Nil
      decl, m, own = target
      places = places_of(m) || return
      listed = Hash(String, Array(Expr)?).new
      keep_fields(places, decl, own ? "" : id.to_s, before, listed) if own || id
      m.params.each do |param|
        next unless Contracts.lent?(param) && (array = scope[param.name]?.try(&.array))
        list(listed, array, places, param.name) if before.vars.has_key?(array) && @vars.has_key?(array)
      end
      found = {} of String => Array(Spot)
      in_scope(after_call(scope, result, own, id), entry, decl) { listed.each { |array, slots| found[array] = known_places(slots) } }
      untouched(decl, m, own ? "" : id.to_s, before).each { |array| found[array] ||= [] of Spot } if own || id
      found.each_key { |array| keep_slots(array, before.vars, places_in(array, found)) }
    end

    # The arrays the caller knew that a call of `m`, on the object whose
    # fields are named with `prefix`, changes only where they are one of that
    # object's own or were passed to it.
    private def untouched(decl : TypeDecl, m : Method, prefix : String, before : Before) : Array(String)
      held = decl.fields.all? { |field| !array?(field.type) || before.vars["#{prefix}@#{field.name}"]?.try(&.array) }
      return [] of String unless held && direct?(decl, m)
      before.vars.keys.select { |name| name.starts_with?('#') && !@params.includes?(name) && @vars.has_key?(name) }
    end

    # After a pass of a loop whose only changes to this object are calls of
    # `methods`, each of which states a `modifies`: what none of them lists
    # is as it was. An array that one of them lists a slot of may have
    # changed anywhere, as the slot may differ in each pass.
    private def havoc_listed(methods : Array(Method)) : Nil
      decl = @decl || return
      before = Before.new(@vars.dup, @trusted.dup)
      havoc
      items = methods.compact_map { |method| places_of(method) }.flat_map(&.items).map { |item| item.is_a?(Index) ? item.recv : item }
      items.select!(IVarRef)
      listed = Hash(String, Array(Expr)?).new
      keep_fields(Places.new(0, 0, items), decl, "", before, listed)
      found = listed.transform_values { |slots| slots ? [] of Spot : [Spot.new(nil)] }
      others = methods.map { |method| untouched(decl, method, "", before) }
      others.reduce { |all, each| all & each }.each { |array| found[array] ||= [] of Spot }
      found.each_key { |array| keep_slots(array, before.vars, places_in(array, found)) }
    end

    # Gives each field of `decl` that `places` does not list whole the value
    # it had. Adds the slots that are listed of each array to `listed`.
    private def keep_fields(places : Places, decl : TypeDecl, prefix : String, before : Before, listed : Hash(String, Array(Expr)?)) : Nil
      decl.fields.each do |field|
        name = "@#{field.name}"
        key = prefix + name
        old = before.vars[key]? || next
        array = old.array
        whole = places.whole?(name)
        next @vars[key] = old if !whole && array.nil? && !holds_array?(old)
        next unless array && array?(field.type) && before.vars.has_key?(array)
        @trusted << array if before.trusted.includes?(array)
        resize(array) unless @vars.has_key?(array)
        @vars[key] = old unless whole
        list(listed, array, places, name)
      end
    end

    # Adds to `listed` the slots of `array` that `places` lists under `name`:
    # nil for the whole array.
    private def list(listed : Hash(String, Array(Expr)?), array : String, places : Places, name : String) : Nil
      known = listed.fetch(array, [] of Expr)
      listed[array] = places.whole?(name) || known.nil? ? nil : known + places.slots(name)
    end

    # The places that the clause `slots` come to; the whole array when they
    # are nil or cannot be told.
    private def known_places(slots : Array(Expr)?) : Array(Spot)
      slots ? indices(slots, [] of String).map { |index| Spot.new(index) } : [Spot.new(nil)]
    rescue Untranslatable
      [Spot.new(nil)]
    end

    # Where `array` may have changed: its own places in `found`, and those of
    # each array that may be the same one.
    private def places_in(array : String, found : Hash(String, Array(Spot))) : Array(Spot)
      found.flat_map do |other, places|
        guard = places.empty? ? nil : one_array(array, other)
        guard ? places.map { |place| Spot.new(place.at, guard) } : [] of Spot
      end
    end

    # Whether `term` is a tuple that holds an array: that the tuple is the
    # same says nothing of the array's slots.
    private def holds_array?(term : Term) : Bool
      (term.parts || [] of Term).any? { |part| !part.array.nil? || holds_array?(part) }
    end

    # The contents of `array` are those in `before`, but at `places`; so its
    # size changed by at most as many, and both ends of what came or went are
    # among them.
    private def keep_slots(array : String, before : Hash(String, Term), places : Array(Spot)) : Nil
      was, now = before[array].text, @vars[array].text
      return if places.any? { |place| place.at.nil? && place.guard == "true" }
      return if was == now && before["%#{array}"]? == @vars["%#{array}"]?
      before["%#{array}"]?.try { |state| @spans[state.text] ||= was }
      renew(array, Change.new(before["%#{array}"]?.try(&.text), :framed, at: now, places: places))
      whole, slots = places.partition(&.at.nil?)
      among = ->(at : String) { "(or false #{slots.map { |place| "(and #{place.guard} (= #{place.at} #{at}))" }.join(' ')})" }
      moved = ->(less : String, more : String) { "(and (< #{less} #{more}) (<= (- #{more} #{less}) #{slots.size}) #{among.call(less)} #{among.call("(- #{more} 1)")})" }
      @facts << "(or (= #{was} #{now}) #{moved.call(was, now)} #{moved.call(now, was)} #{whole.map(&.guard).join(' ')})"
    end
  end
end
