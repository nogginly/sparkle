require "./prover"

module Sparkle
  # What a loop may change, and what little its `maintains` say of it, so
  # that a clause after the loop may fail for want of more.
  class Prover
    # A local or field `name` that the loop at `where` may change, the
    # symbol of its value from there on, and the loop's clauses that name it. It is
    # `past` once a loop after that one changes `name` too.
    record Unsaid, symbol : String, name : String, where : String, said : Array(String), past : Bool = false

    # Notes the locals and fields that held another value in `before`, and
    # what the clauses of the loop at `where` say of each. A loop of a
    # method walked in its caller's place is left to that method's lines.
    private def note_unsaid(before : Hash(String, Term), clauses : Array(Clause), where : String) : Nil
      return if @silent
      said = clauses.map { |clause| {clause.text, named_in(clause.cond)} }
      @vars.each do |key, term|
        next if before[key]?.nil? || before[key].text == term.text || term.text.empty?
        next unless name = shown_name(key)
        around = @loops.map(&.where)
        @unsaid.map! { |each| each.name == name && !around.includes?(each.where) ? each.copy_with(past: true) : each }
        @unsaid << Unsaid.new(term.text, name, where, said.select(&.[1].includes?(name)).map(&.[0]))
      end
    end

    # The name in the source of what `key` holds in `@vars`, where for an
    # array's size that is the array's; nil for what the source does not name.
    private def shown_name(key : String) : String?
      key = @vars.find { |_, term| term.array == key }.try(&.[0]) || return if key.starts_with?('#')
      key if key.matches?(/\A@?[a-z_]\w*\z/) && !key.matches?(/\A(?:y\d+_|spk_)/)
    end

    # The locals and fields that `e` names, or reads through a method of
    # this object that is one expression.
    private def named_in(e : Expr, names = Set(String).new) : Set(String)
      Walk.find(e) do |part|
        case part
        when IVarRef then names << "@#{part.name}"
        when Ident   then named_by(part.name, names)
        when Call    then named_by(part.name, names) if part.recv.nil? || part.recv.is_a?(SelfRef)
        end
        false
      end
      names
    end

    private def named_by(name : String, names : Set(String)) : Nil
      return if !names.add?(name) || @vars.has_key?(name)
      getter(name).try { |body| named_in(body, names) }
    end

    # What the claim of `obligation` rests on: its value is in the claim, or
    # the clause names it, no later loop changes it, and a fact speaks of
    # its value. A loop's own
    # clause needs no telling what the loop says.
    private def rests_on(obligation : Obligation) : Array(Unsaid)
      query = obligation.query
      return [] of Unsaid if query.nil? || obligation.unsaid.empty?
      symbols = mentioned(query, Set(String).new)
      obligation.unsaid.select do |each|
        next if !each.said.empty? && obligation.what.includes?(each.where)
        symbols.includes?(each.symbol) || (!each.past && obligation.speaks.includes?(each.name) && query.facts.any?(&.matches?(/\b#{each.symbol}\b/)))
      end
    end
  end
end
