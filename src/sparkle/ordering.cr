require "./elements"

module Sparkle
  # `a.sorted? { |x, y| x < y }` and `a.includes?(x)`: claims about every
  # element of an array, or about some element. No fact says "for all": each
  # claim is a named truth value, tied to the elements at the indices that
  # the walk reads (spec, *CLI*).
  class Prover
    NOT_AN_ORDER = "the prover follows `sorted?` on integers, where the block compares its two parameters with `<`, `<=`, `>` or `>=`"
    MIRRORED     = {"<" => ">", "<=" => ">=", ">" => "<", ">=" => "<="}

    # The most indices of one state of an array that its claims are tied to.
    MOST_READS = 48

    # A claim about the elements of an array of the size `size`, which holds
    # where `flag` does: that each two of them are in the order `order`, or,
    # without one, that some element is `item`. An array out of order has
    # neighbours out of order, the second at `witness`; one that holds
    # `item` holds it at `witness`.
    private record Sweep, flag : String, size : String, witness : String, order : String? = nil, item : Term? = nil

    # The indices read, and the claims made, of each state of an array, and
    # the size it had in each state that a change was made to.
    @reads = Hash(String, Array(String)).new { |all, state| all[state] = [] of String }
    @sweeps = Hash(String, Array(Sweep)).new { |all, state| all[state] = [] of Sweep }
    @spans = {} of String => String

    private def clear_sweeps : Nil
      @reads.clear
      @sweeps.clear
      @spans.clear
    end

    # `a.all? { … }` or `a.sorted? { … }` in a clause; nil for any other
    # call, and for an array that the walk does not know.
    private def sweep(e : Call, block : Lambda) : Term?
      return unless e.name.in?("all?", "sorted?") && e.args.empty?
      id = e.recv.try { |recv| array_value(recv) }.try(&.array) || return
      e.name == "all?" ? all_term(id, block) : sorted_term(id, block)
    end

    # `a.sorted? { |x, y| … }` in a clause.
    private def sorted_term(id : String, block : Lambda) : Term
      type = @elements[id]?
      raise Untranslatable.new(type ? NOT_AN_ORDER : nil) unless Smt.integer(type)
      order = order_of(block) || raise Untranslatable.new(NOT_AN_ORDER)
      state = contents(id) || raise Untranslatable.new
      Term.new(sorted(id, state, order), false, present: "true")
    end

    # How `block` compares its first parameter with its second, if that is
    # all it does.
    private def order_of(block : Lambda) : String?
      names = block.params.map(&.name)
      return unless names.uniq.size == 2 && block.body.size == 1
      body = block.body[0]
      while body.is_a?(Paren)
        body = body.expr
      end
      return unless body.is_a?(Binary) && MIRRORED.has_key?(body.op)
      left, right = body.left, body.right
      return unless left.is_a?(Ident) && right.is_a?(Ident)
      case {left.name, right.name}
      when {names[0], names[1]} then body.op
      when {names[1], names[0]} then MIRRORED[body.op]
      end
    end

    private def sorted(id : String, state : String, order : String) : String
      size, type = @vars[id].text, @elements[id]?
      known = @sweeps[state].find { |sweep| sweep.order == order && sweep.size == size }
      return known.flag if known
      sweep = Sweep.new(flag(id), size, symbol("u_place"), order: order)
      @decls << "(declare-const #{sweep.witness} Int)"
      at = sweep.witness
      left = element_of(state, shifted(at, -1), type).text
      right = element_of(state, at, type).text
      @definitions << "(or #{sweep.flag} (and (< 0 #{at}) (< #{at} #{size}) (not (#{order} #{left} #{right}))))"
      made(state, sweep, type)
      sweep.flag
    end

    # Whether the prover follows `includes?` for elements of this type:
    # integers, `Bool`, strings and members of an enum.
    private def searched?(type : TypeNode?) : Bool
      !Smt.integer(type).nil? || !members(type).nil? || kind(type).in?("Bool", "String")
    end

    # `a.includes?(x)`.
    private def includes(id : String, x : Term) : Term
      state = contents(id)
      plain = x.parts.nil? && (x.present.nil? || x.present == "true") && !x.text.includes?(ELEMENT)
      found = included(id, state, @vars[id].text, named(x), @elements[id]?) if state && plain
      raise Untranslatable.new if @clause && found.nil?
      Term.new(found || flag(id), false, present: "true")
    end

    private def included(id : String, state : String, size : String, x : Term, type : TypeNode?) : String?
      known = @sweeps[state].find { |sweep| sweep.item.try(&.text) == x.text && sweep.size == size }
      return known.flag if known
      at = symbol("u_place")
      @decls << "(declare-const #{at} Int)"
      found = same(element_of(state, at, type), x) || return
      sweep = Sweep.new(flag(id), size, at, item: x)
      @definitions << "(=> #{sweep.flag} (and (<= 0 #{at}) (< #{at} #{size}) #{found}))"
      likely(id, state, x, type).each { |index| element_of(state, index, type) }
      made(state, sweep, type)
      sweep.flag
    end

    # Where the item `x` may lie in the state `state`: where a change put a
    # value, and where it lay before, if it did.
    private def likely(id : String, state : String, x : Term, type : TypeNode?) : Array(String)
      change = @contents[state]? || return [] of String
      before = [change.from].compact.concat(change.joins.map(&.[1])).flat_map { |from| lay(id, from, x, type) }
      case change.kind
      in .made?              then change.values.each_index.first(MOST_READS).map(&.to_s).to_a
      in .filled?, .cleared? then ["0"]
      in .added?, .replaced? then before << change.at
      in .fronted?           then before.map { |place| shifted(place, 1) } << "0"
      in .inserted?          then before.flat_map { |place| [place, shifted(place, 1)] } << change.at
      in .popped?, .joined?  then before
      in .shifted?           then before.map { |place| shifted(place, -1) }
      in .deleted?           then before.flat_map { |place| [place, shifted(place, -1)] }
      in .framed?            then before.concat(change.places.compact_map(&.at))
      end
    end

    # The same, once it is asked whether the state `from` held `x`.
    private def lay(id : String, from : String, x : Term, type : TypeNode?) : Array(String)
      size = @spans[from]? || return [] of String
      included(id, from, size, x, type)
      sweep = @sweeps[from].find { |known| known.item.try(&.text) == x.text && known.size == size }
      likely(id, from, x, type).concat([sweep.try(&.witness)].compact)
    end

    # Ties the new claim `sweep` to the indices read so far.
    private def made(state : String, sweep : Sweep, type : TypeNode?) : Nil
      @sweeps[state] << sweep
      reads = @reads[state]
      reads.each_with_index { |index, i| tie(state, sweep, index, reads[0...i], type) }
    end

    # Ties the claims about the state `state` to `index`, read for the first
    # time.
    private def index_read(state : String, index : String, type : TypeNode?) : Nil
      reads = @reads[state]
      return if reads.size >= MOST_READS
      @sweeps[state].each { |sweep| tie(state, sweep, index, reads, type) }
      reads << index
    end

    # What `sweep` says of the element at `index`, with those at `others`.
    private def tie(state : String, sweep : Sweep, index : String, others : Array(String), type : TypeNode?) : Nil
      here = element_of(state, index, type)
      if x = sweep.item
        found = same(here, x) || return
        @definitions << "(=> (and (<= 0 #{index}) (< #{index} #{sweep.size}) #{found}) #{sweep.flag})"
        return
      end
      others.each do |other|
        there = element_of(state, other, type)
        @definitions << follows(sweep, {index, here}, {other, there}) << follows(sweep, {other, there}, {index, here})
      end
    end

    # That the first of two elements comes before the second, where its index
    # is the lower.
    private def follows(sweep : Sweep, a : {String, Term}, b : {String, Term}) : String
      "(=> (and #{sweep.flag} (<= 0 #{a[0]}) (< #{a[0]} #{b[0]} #{sweep.size})) (#{sweep.order} #{a[1].text} #{b[1].text}))"
    end
  end
end
