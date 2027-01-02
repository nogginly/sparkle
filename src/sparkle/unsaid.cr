require "./prover"

module Sparkle
  # What a loop may change and does not speak of in a `maintains`, so that a
  # clause after the loop may fail for want of it.
  class Prover
    # A local or field `name` that the loop at `where` may change, and the
    # symbol of its value from there on.
    record Unsaid, symbol : String, name : String, where : String

    # Notes the locals and fields that held another value in `before` and
    # that no clause of the loop at `where` names.
    private def note_unsaid(before : Hash(String, Term), clauses : Array(Clause), where : String) : Nil
      said = clauses.reduce(Set(String).new) { |names, clause| names | named_in(clause.cond) }
      @vars.each do |key, term|
        next if before[key]?.nil? || before[key].text == term.text || term.text.empty?
        next unless name = shown_name(key)
        @unsaid << Unsaid.new(term.text, name, where) unless said.includes?(name)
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

    # What was unsaid that the claim of `obligation` rests on: its value is
    # in the claim, or the clause names it and a fact speaks of its value.
    private def rests_on(obligation : Obligation) : Array(Unsaid)
      query = obligation.query
      return [] of Unsaid if query.nil? || obligation.unsaid.empty?
      symbols = mentioned(query, Set(String).new)
      obligation.unsaid.select do |each|
        symbols.includes?(each.symbol) || (obligation.speaks.includes?(each.name) && query.facts.any?(&.matches?(/\b#{each.symbol}\b/)))
      end
    end
  end
end
