require "./ast"
require "./smt"
require "./inliner"

module Sparkle
  # The arithmetic and conversion checks that `build --prove` leaves out
  # (docs/drop-proved-design.md). A check is named by `Drops.key`: its
  # operation and position, and for a node the inliner copied, where it
  # was copied from and into, so that the program `prove` reads and the one
  # `build` lowers name it alike. A name is droppable when every obligation
  # with it is proved outright, in a method walked to the end, and still
  # proved with every fact about an array's size left out.
  class Drops
    # The arithmetic and conversion checks lowered in the root package's
    # files, and how many of them were left out.
    getter checks = 0
    getter dropped = 0

    # Likewise for the checks of contract clauses: a `guarantees` clause, a
    # type's `maintains` after a method, and a loop's or block's
    # `maintains` clause.
    getter clause_checks = 0
    getter clauses_dropped = 0

    # The op of a loop's or block's `maintains` clause.
    MAINTAINS = "maintains"

    # Where the program being lowered took each copied node from: its own
    # inliner's, which need not number copies as the prover's did.
    property origins = {} of {String, Int32, Int32} => Inliner::Origin

    # The names of the checks left out, as `drop?` met them.
    getter used = Set(String).new

    # `names` maps each droppable name to the obligations behind it, each
    # with the query whose proof the drop relies on.
    def initialize(@names : Hash(String, Array(Relied)), @files : Set(String))
    end

    # An obligation, and the query whose `unsat` a drop relies on: its own,
    # or the one without the facts about array sizes.
    record Relied, obligation : Prover::Obligation, query : Smt::Query

    # What a drop of `name` relies on.
    def relied(name : String) : Array(Relied)
      @names[name]
    end

    # The droppable names among `results`, with what each relies on;
    # `origins` maps positions back through the inliner. Asks z3 again for
    # each proof that mentions an array's size; raises `Smt::Failure` when
    # z3 cannot be run.
    def self.find(results : Array(Prover::Result), origins : Hash({String, Int32, Int32}, Inliner::Origin)) : Hash(String, Array(Relied))
      unfinished = results.select { |result| result.verdict == :not_covered && result.obligation.stops }.map(&.obligation.method).to_set
      groups = results.reject(&.obligation.op.empty?).group_by do |result|
        o = result.obligation
        key(o.path, o.at[0], o.at[1], o.op, origins)
      end
      candidates = groups.select do |name, group|
        name && group.all? { |result| result.verdict == :proved && result.assuming.empty? && !unfinished.includes?(result.obligation.method) }
      end
      sized = [] of {String, Smt::Query}
      names = {} of String => Array(Relied)
      candidates.each do |name, group|
        next unless name
        checks = group.map { |result| unsized(result.obligation) }
        next unless checks.all?(&.[0])
        names[name] = group.zip(checks).map do |result, (_, bare)|
          o = result.obligation
          Relied.new(o, bare || o.query || raise "a proved obligation has a query")
        end
        checks.each { |_, query| sized << {name, query} if query }
      end
      answers = Smt.answer(sized.map(&.[1]))
      sized.each_with_index { |(name, _), i| names.delete(name) unless answers[i].verdict == :proved }
      names
    end

    # The op of a `guarantees` clause of the method `label`, as `C.f`.
    def self.guarantees(label : String) : String
      "guarantees #{label}"
    end

    # The op of a type's `maintains` clause after the method `label`.
    def self.after(label : String) : String
      "maintains after #{label}"
    end

    # Whether `op` names a contract clause's check.
    def self.clause?(op : String) : Bool
      op == MAINTAINS || op.starts_with?("guarantees ") || op.starts_with?("maintains after ")
    end

    # `op` at a node of `e`'s kind, as a name's first word: `Binary +`,
    # `Unary neg`, `Call to_u8`.
    def self.op(e : Node, op : String) : String
      "#{e.class.name.split("::").last} #{op}"
    end

    # The name of the check of `op` at `line` and `col` in `file`; nil for
    # a copied node whose origin is not known.
    # A clause is named by where it is written, so a check of it copied
    # into callers has its name: one decision covers every copy.
    def self.key(file : String, line : Int32, col : Int32, op : String, origins : Hash({String, Int32, Int32}, Inliner::Origin)) : String?
      where = clause?(op) ? source(file, line, col, origins) : place(file, line, col, origins)
      where.try { |found| "#{op} #{found}" }
    end

    private def self.source(file : String, line : Int32, col : Int32, origins : Hash({String, Int32, Int32}, Inliner::Origin)) : String?
      return "#{file}:#{line}:#{col}" if col < Inliner::SYNTHETIC_COLUMN
      origin = origins[{file, line, col}]? || return
      source(origin.file, origin.line, origin.col, origins)
    end

    private def self.place(file : String, line : Int32, col : Int32, origins : Hash({String, Int32, Int32}, Inliner::Origin)) : String?
      return "#{file}:#{line}:#{col}" if col < Inliner::SYNTHETIC_COLUMN
      origin = origins[{file, line, col}]? || return
      from = place(origin.file, origin.line, origin.col, origins) || return
      into = place(origin.call_file, origin.call_line, origin.call_col, origins) || return
      "(#{from} in #{into})"
    end

    # Whether the obligation's proof may stand without an array's size,
    # and the query to ask again without the facts that mention one, if
    # any do. It may not when its claim mentions a size.
    private def self.unsized(o : Prover::Obligation) : {Bool, Smt::Query?}
      query = o.query || return {false, nil}
      return {true, nil} if o.sizes.empty?
      sizes = o.sizes.to_set
      mentions = ->(text : String) { text.scan(/[A-Za-z_]\w*/).any? { |symbol| sizes.includes?(symbol[0]) } }
      return {false, nil} if mentions.call(query.claim)
      facts = query.facts.reject { |fact| mentions.call(fact) }
      {true, facts.size == query.facts.size ? nil : Smt::Query.new(query.declarations, facts, query.claim, query.shown)}
    end

    # Whether the check of `op` at `e`, in `file`, is left out. `possible`
    # is false where the plain operation would not compile alike, as with
    # two literals. Counts the check when `file` is in the root package.
    def drop?(file : String, e : Node, op : String, possible : Bool = true) : Bool
      name = Drops.key(file, e.line, e.col, Drops.op(e, op), @origins)
      drop = possible && !name.nil? && @names.has_key?(name)
      @used << name if drop && name
      if @files.includes?(file)
        @checks += 1
        @dropped += 1 if drop
      end
      drop
    end

    # Whether every clause in `clauses`, written in `file`, has a
    # droppable name with `op`, so that their one check is left out;
    # counts the check when `file` is in the root package.
    def drop_clauses?(file : String, clauses : Array(Clause), op : String) : Bool
      names = clauses.map { |clause| Drops.key(file, clause.line, clause.col, op, @origins) }
      drop = @files.includes?(file) && !clauses.empty? && names.all? { |name| name && @names.has_key?(name) }
      names.each { |name| @used << name if name } if drop
      if @files.includes?(file)
        @clause_checks += 1
        @clauses_dropped += 1 if drop
      end
      drop
    end
  end
end
