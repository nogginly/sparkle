require "./ast"
require "./rules"
require "./contracts"
require "./audit"
require "./clause_types"
require "./smt"
require "./dispatch"
require "./reach"
require "./drops"
require "./instances"

module Sparkle
  # Proves, one method at a time, that a package's checks cannot fail
  # (docs/spike-prove.md). A method assumes its `expects` and its type's
  # `maintains`; each checked operation, `guarantees` and `maintains` it
  # must establish becomes an `Obligation`, a query for z3.
  class Prover
    # One thing to prove at a place: `query` is nil when the prover cannot
    # model it, and `reason` says why. `method` is where it arises; `assumed`
    # names the methods whose promises the proof takes on trust; `promise`
    # marks a `guarantees` or `maintains` the method gives, or a gap that
    # leaves them unchecked; `counter` is the source of a counter, such as
    # `@made += 1`; `run` names the unrolled run it arises in, as `run 3 of 5`;
    # `node` is the object id of the node it was found at. For the check of
    # an operation, `op` names it as `Drops.op` does, `path` and `at` give
    # the file and the node's own position, and `sizes` lists the symbols
    # that stand for an array's size (see `Drops`). `before` names the helper
    # that takes the `maintains` proved here for granted, if it need not.
    # `checked` is false for what no check in the program would catch, and
    # `passes` true for a clause whose check goes through an array.
    # `passing` are the facts that the `maintains` of loops add.
    record Obligation, file : String, line : Int32, col : Int32, what : String, query : Smt::Query?, names : Hash(String, String), reason : String? = nil, method : String = "", assumed : Set(String) = Set(String).new, promise : Bool = false, counter : String? = nil, run : String = "", node : UInt64 = 0, op : String = "", path : String = "", at : {Int32, Int32} = {0, 0}, sizes : Array(String) = [] of String, stops : Bool = false, through : String? = nil, before : String? = nil, checked : Bool = true, passes : Bool = false, beside : String = "", passing : Set(String) = Set(String).new, unsaid : Array(Unsaid) = [] of Unsaid, speaks : Set(String) = Set(String).new

    # An obligation and its answer: `:proved`, `:counterexample`, `:unknown`
    # or `:not_covered`, with the inputs' values for a counterexample; or
    # `:trusted`, for one in a `trusted` method that is not proved but
    # checked when the program runs. `assuming` lists, for a proved
    # obligation, the methods whose promises are not proved and on which it
    # rests, and `trusting` those whose promises are trusted.
    record Result, obligation : Obligation, verdict : Symbol, values : Array({String, String}), assuming : Array(String) = [] of String, trusting : Array(String) = [] of String

    # A `trusted` method: whether it is `needed`, as something in it is not
    # proved, and whether it calls something `outside` the program.
    # `clauses` is what it states.
    record Trust, file : String, line : Int32, col : Int32, label : String, clauses : String, needed : Bool, outside : Bool do
      # `Cup.roll guarantees result <= 6`, for a certificate.
      def to_s(io : IO) : Nil
        io << label << ' ' << clauses
      end

      # What is wrong with it, a line each; that it calls nothing outside
      # only when `strict`.
      def problems(strict : Bool) : Array(String)
        at = "#{file}:#{line}:#{col}: #{label}"
        return ["#{at} need not be `trusted`: all of it is proved"] unless needed
        strict && !outside ? ["#{at} is `trusted`, but calls no library: `--strict` wants a proof of the program's own code"] : [] of String
      end
    end

    getter obligations = [] of Obligation

    # A construct the prover cannot model; the walk of its method stops.
    class Uncovered < Exception
      getter node : Node

      def initialize(@node : Node, message : String)
        super(message)
      end
    end

    # A clause that cannot be turned into a term.
    class Untranslatable < Exception
    end

    # The path being walked has ended, at a `return` or `raise`.
    class PathEnd < Exception
    end

    # A branch's walk: the variables at its end, the facts it added, and
    # its value; nil when every path through it ended.
    private record Arm, vars : Hash(String, Term), facts : Array(String), value : Term?, assumed : Set(String)

    # A value: its SMT-LIB text, and whether it is an integer. An array
    # names the variable `#k` that holds its size, shared by every alias;
    # an object the prover follows is named by its variable `$k` (see
    # `Objects` below). `present` says when the value is not nil: `true` for
    # one whose type has no nil, and nil when that is not known. A member of
    # the enum `members` is the integer of its place in it. `kind` names the
    # type of a value that `is` itself, when that is known (see `Elements`).
    private record Term, text : String, int : Bool, array : String? = nil, present : String? = nil, object : String? = nil, members : String? = nil, parts : Array(Term)? = nil, kind : String? = nil do
      # Whether its type is known to allow nil.
      def optional? : Bool
        !present.nil? && present != "true"
      end

      # The same value in a place whose type allows nil.
      def widened : Term
        present == "true" ? copy_with(present: PRESENT) : self
      end
    end

    # `Term#present` of a value that is not nil now, in an optional place.
    PRESENT = "(and true)"

    # What `a.all? { |x| P }` in a clause says of each element: `P`'s
    # text with `ELEMENT` for `x`, and `HELD` for that it is not nil, for
    # arrays of the element type `type`.
    private record Template, type : String, text : String, int : Bool do
      # What it says of `v`; nil when `v` is not known as such an element.
      def of(v : Term) : String?
        return if v.present.nil? && text.includes?(HELD)
        return unless v.int == int || v.present == "false"
        text.gsub(ELEMENT, v.text).gsub(HELD, v.present)
      end
    end

    ELEMENT = "%element%"
    HELD    = "%held%"

    # Where an array may have changed: at the index `at`, or anywhere when
    # nil, if `guard` holds.
    private record Spot, at : String?, guard : String = "true"

    # How a state of an array's contents came from the state `from`: made
    # with `values` as its elements, filled with one value, one added at the
    # end or the front, one replaced or deleted, one or more removed from
    # the end, the first removed, all removed, or, joined, the state in `joins` whose guard
    # holds. `at` is the index of the element that was added at the end,
    # replaced or deleted, or the size of a filled array. Framed, only
    # elements at `places` may have changed, and the size is `at`.
    private record Change, from : String?, kind : Kind, values = [] of Term, joins = [] of {String, String}, at = "", places = [] of Spot do
      enum Kind
        Made
        Filled
        Added
        Fronted
        Inserted
        Replaced
        Popped
        Shifted
        Deleted
        Cleared
        Joined
        Framed
      end
    end

    @file = ""
    @decl : TypeDecl? = nil
    @decls = [] of String
    @facts = [] of String
    @vars = {} of String => Term
    @entry = {} of String => Term
    @inputs = {} of String => String
    @types = {} of String => String
    @counter = 0
    @clause = false
    @result : Term? = nil
    @method : Method? = nil
    @elements = {} of String => TypeNode?
    @raises : Array(Arm)? = nil
    @depth = 0
    @assumed = Set(String).new
    @promising = false
    @walked = Set(String).new
    # Which methods call each method on their own object, by name, and so
    # answer for the `maintains` it starts from.
    @callers = Hash(String, Set(String)).new { |hash, label| hash[label] = Set(String).new }
    # The helpers called where `maintains` may be broken, by name.
    @unruled = Set(String).new
    @posed : Set(String)? = nil
    @loops = [] of LoopFrame
    @runs = [] of String
    @sizes = [] of String
    @trusted = Set(String).new
    @stirred = false
    @unshared = {} of String => Set(String)
    @confining : Set({String, String})? = nil
    @fixed = {} of String => Set(String)
    @defaults = {} of String => Hash(String, BigInt)
    @made = {} of UInt64 => Hash(String, Term)
    @templates = [] of Template
    @holding = {} of String => String
    @params = Set(String).new
    @kept = Set(String).new
    @kept_ids = Set(String).new
    @own = Set(String).new
    @shared = {} of String => Array(String)
    @contents = {} of String => Change
    @definitions = [] of String
    @read = {} of String => Term
    @names = {} of String => String
    @functions = Set(String).new

    # The names of the lengths and bytes of strings.
    @lengths = {} of String => String
    @one_array = {} of {String, String} => String
    @passing = Set(String).new
    @unsaid = [] of Unsaid
    @direct = {} of UInt64 => Bool
    @literals = {} of String => Int32

    # The variables made for values whose type is not known.
    @untyped = Set(String).new

    # A loop being walked: its clauses, how the report names it, and the
    # state at each `break` in it.
    # A loop or block being walked; `step` names one pass or run of it.
    # `once` marks one run of a block copied into a yielding method, which
    # `next` ends. `ghosts` are the blocks with `maintains` whose runs the
    # loop holds.
    private class LoopFrame
      getter clauses : Array(Clause)
      getter where : String
      getter step : String
      getter? once : Bool
      getter breaks = [] of Arm
      getter nexts = [] of Arm
      getter ghosts = [] of Ghost
      getter? rotated : Bool

      # With `rotated`, the walk starts at a checkpoint, and `next` ends
      # the rest of the body: its states are kept in `nexts`.
      def initialize(@clauses, @where, @step = "a pass", @once = false, @rotated = false)
      end
    end

    # A block with `maintains` copied into a yielding method: its clauses,
    # the name of the hidden flag that says a run has happened, and where
    # it was written.
    private record Ghost, clauses : Array(Clause), key : String, where : String

    @label = ""

    @path = ""
    @named = {} of String => TypeDecl
    @homes = {} of UInt64 => String
    # The names of each enum's members, in order.
    @enums = {} of String => Array(String)

    @objects = {} of String => TypeDecl
    @lost = {} of String => {String, Int32}
    @leaky = {} of String => Bool
    @clause_types = {} of UInt64 => String

    # What the clause being read checks when it runs, such as that a sum
    # fits, once per check; and whether one of unknown type is passed over.
    @sides : Array(String)? = nil

    # What computing the `old(…)` values of a clause needs: they are
    # computed on entry, whatever the clause tests before it uses them.
    @early = [] of String
    @lenient = false
    # Whether what an object's type maintains is being read.
    @ruling = false

    # Whether the clause being read may be another type's or method's, so
    # that `@types` does not speak for its names.
    @apart = false
    @self_object : String? = nil
    @returns : Array(Arm)? = nil
    @silent = false
    @foreign = false
    @copies = {} of String => Hash(String, String?)
    @bare_calls = {} of UInt64 => Call
    @walks = 0
    @walking = [] of UInt64

    # `receivers` holds the printed receiver type of each call, by the
    # file, line and column of its method name, as a type-check round
    # reports it; `libraries` the names of the types it takes from libraries.
    def initialize(@files : Array(String), @programs : Array(Program), @root : Array(Int32), @receivers = {} of {String, Int32, Int32} => String, @libraries = Set(String).new)
      @programs.each do |program|
        program.items.each do |item|
          @named[item.name] = item if item.is_a?(TypeDecl)
          @enums[item.name] = item.members.map(&.name) if item.is_a?(EnumDecl)
        end
      end
      @predicates = Rules.enum_predicates(@programs)
      @reach = Reach.new(@programs, @named)
      @instances = Instances.new(@programs, @named)
      @dispatch = Dispatch.new(@named)
      @programs.each { |program| program.items.each { |item| @clause_types.merge!(ClauseTypes.of(item, @named)) if item.is_a?(TypeDecl) } }
      @programs.each_with_index { |program, i| program.items.each { |item| @homes[item.object_id] = @files[i] } }
    end

    # Collects the obligations of every method in the root package.
    def collect : self
      @root.each do |i|
        @path = @files[i]
        @file = File.basename(@path)
        @programs[i].items.each do |item|
          next if !item.is_a?(TypeDecl) || Rules.inline_only?(item)
          @decl = item
          item.methods.each do |method|
            next unless method.body
            @walked << "#{item.name}.#{method.name}"
            method(item, method)
          end
        end
      end
      self
    end

    # Asks z3 about every obligation that has a query. A helper called where
    # `maintains` is not proved to hold is walked again without it, and so
    # is what relies on the helper.
    def results : Array(Result)
      loop do
        found = answered
        broken = found.compact_map { |result| result.obligation.before unless result.verdict == :proved }
        return Promises.new(found, @walked, trusted_labels).link if broken.empty?
        @unruled.concat(broken)
        @obligations.clear
        @walked.clear
        @callers.clear
        collect
      end
    end

    # The `trusted` methods of the root package, given its `results`.
    def trusts(results : Array(Result)) : Array(Trust)
      needed = results.reject { |result| result.verdict == :proved && result.assuming.empty? }.map(&.obligation.method).to_set
      trusted_methods.map do |path, decl, method|
        @path = path
        label = "#{decl.name}.#{method.name}"
        Trust.new(File.basename(path), method.line, method.col, Rules.without_holders(label), stated(method), needed.includes?(label), leaves?(method))
      end
    end

    private def stated(m : Method) : String
      [m.expects, m.guarantees.reject(&.cond.is_a?(Places)), m.guarantees.select(&.cond.is_a?(Places))].reject(&.empty?).join(", ") { |clauses| "#{clauses[0].kind} #{clauses.join(", ", &.text)}" }
    end

    private def trusted_methods : Array({String, TypeDecl, Method})
      @root.flat_map do |i|
        @programs[i].items.select(TypeDecl).flat_map { |decl| decl.methods.select(&.trusted).map { |method| {@files[i], decl, method} } }
      end
    end

    private def trusted_labels : Set(String)
      trusted_methods.map { |_, decl, method| "#{decl.name}.#{method.name}" }.to_set
    end

    # Whether `m` calls a library: a method of a type it declares, or one
    # that makes such a type.
    private def leaves?(m : Method) : Bool
      (m.body || [] of Expr).any? do |stmt|
        Walk.find(stmt) { |e| e.is_a?(Call) && !e.post && library?(e) }
      end
    end

    private def library?(e : Call) : Bool
      case recv = e.recv
      when Nil, SelfRef then false
      when TypeRef      then (type = recv.type).is_a?(NamedType) && @libraries.includes?(type.name)
      else
        printed = @receivers[{@path, e.name_line, e.name_col}]? || return false
        printed.split("->").last.scan(/\b[A-Z]\w*/).any? { |name| @libraries.includes?(name[0]) }
      end
    end

    private def answered : Array(Result)
      @obligations.map! { |obligation| (callers = @callers[obligation.method]?) ? obligation.copy_with(assumed: obligation.assumed + callers) : obligation }
      queries = @obligations.compact_map(&.query)
      answers = Smt.answer(queries).each
      @obligations.map do |obligation|
        answer = obligation.query ? answers.next : nil
        if answer.is_a?(Smt::Answer)
          used = answer.verdict == :counterexample ? obligation.query.try { |query| mentioned(query, obligation.passing) } || Set(String).new : Set(String).new
          values = answer.values.compact_map { |sym, value| (name = obligation.names[sym]?) && used.includes?(sym) ? {name, value} : nil }
          if (through = obligation.through) && answer.verdict != :proved
            hidden = obligation.copy_with(what: "not covered", reason: "#{obligation.what}: #{through}")
            next Result.new(hidden, :not_covered, [] of {String, String})
          end
          obligation = obligation.copy_with(unsaid: answer.verdict == :proved ? [] of Unsaid : rests_on(obligation))
          Result.new(obligation, answer.verdict, values.sort)
        else
          Result.new(obligation, :not_covered, [] of {String, String})
        end
      end
    end

    private def method(decl : TypeDecl, m : Method) : Nil
      reset
      label = "#{decl.name}.#{m.name}"
      @method = m
      @label = label
      starts(decl, m, label)
      accepts(decl, m) unless m.self_recv || m.expects.empty?
      m.expects.each { |clause| assume(clause) }
      name_fields(decl) if places_of(m)
      @entry = @vars.dup
      body = m.body || return
      failures = @raises = [] of Arm if keeps_when_raising?(decl, m)
      begin
        result = block(body, !m.ret.nil?)
        finish(result, nil)
      rescue PathEnd
      rescue e : Uncovered
        @promising = true
        uncovered(e.node, "#{e.message}; the rest of #{label} is not checked", stops: true, checked: decl.maintains.empty?)
        unreached(m) if m.trusted
      ensure
        @promising = false
      end
      failures.try &.each { |failure| finish_raising(decl, m, failure) }
    end

    # The `guarantees` of the `trusted` method `m`, whose walk stopped
    # before them: their checks stand in for proofs.
    private def unreached(m : Method) : Nil
      m.guarantees.each do |clause|
        uncovered(clause, "")
        @obligations[-1] = @obligations[-1].copy_with(what: "#{clause.kind} #{clause.text}", reason: nil, passes: passes?(clause)) unless @silent
      end
    end

    # Whether the check of `clause` goes through an array.
    private def passes?(clause : Clause) : Bool
      !Walk.find(clause.cond) { |e| e.is_a?(Call) && !e.block.nil? }.nil?
    end

    # Whether an error may leave `m`, which must then keep `maintains`.
    private def keeps_when_raising?(decl : TypeDecl, m : Method) : Bool
      m.name.ends_with?('!') && !m.self_recv && !decl.maintains.empty? && (maintained?(m) || posed?(m))
    end

    # The `maintains` that `m` must keep where it raises, in the state
    # `failure`.
    private def finish_raising(decl : TypeDecl, m : Method, failure : Arm) : Nil
      @vars, @facts, @assumed = failure.vars, failure.facts.dup, failure.assumed
      @promising = true
      op = maintained?(m) ? Drops.after(@label) : ""
      decl.maintains.each { |clause| prove_clause(clause, "maintains #{clause.text} after #{@label} raises", op, checked: maintained?(m)) }
    ensure
      @promising = false
    end

    # What the prover knows where `m` starts: its parameters' types, and its
    # object's fields, with the `maintains` that its callers establish.
    private def starts(decl : TypeDecl, m : Method, label : String) : Nil
      m.params.each { |param| input(param.name, param.name, param.type, unshared_cap?(param.type)) }
      @params = m.params.compact_map { |param| unshared_cap?(param.type) ? @vars[param.name]?.try(&.array) : nil }.to_set
      @params.concat(m.params.compact_map { |param| @vars["#{param.name}.args"]?.try(&.array) })
      @kept = kept_locals(m)
      @kept_ids = Set(String).new
      @shared = {} of String => Array(String)
      fields = decl.fields
      @own = unshared(decl)
      if m.self_recv
        type_fields(decl)
        own = unshared(decl)
        fields.each do |field|
          init = field.init
          v = init ? value(init) : fresh("@#{field.name}", Smt.integer(field.type), field.type)
          v.array.try { |id| @trusted << id } if own.includes?(field.name)
          @vars["@#{field.name}"] = held_as(v, field.type)
        end
      else
        own = unshared(decl)
        fields.each { |field| input("@#{field.name}", "f_#{field.name}", field.type, own.includes?(field.name)) }
        defaults(decl).each do |name, value|
          term = @vars["@#{name}"]?
          @facts << "(= #{term.text} #{Smt.number(value)})" if term && term.int
        end
        unless decl.maintains.empty? || @unruled.includes?(label)
          decl.maintains.each { |clause| assume(clause) }
          @assumed.concat(maintainers(decl))
        end
      end
    end

    # `m` must accept every call that a trait's or an interface's method
    # allows, when `decl` includes it, or fits the interface: that method's
    # `expects` must imply each of `m`'s own.
    private def accepts(decl : TypeDecl, m : Method) : Nil
      @dispatch.callers(decl, m).each do |open, declared, included|
        saved = @facts.dup
        scope = @vars.merge(declared.params.zip(m.params).compact_map { |theirs, own| @vars[own.name]?.try { |term| {theirs.name, term} } }.to_h)
        in_scope(scope, scope, decl) { declared.expects.each { |clause| assume(clause) } }
        (m.expects.reject { |clause| @dispatch.same?(clause, declared.expects) }).each { |clause| accept(clause, m, "#{open.name}.#{m.name}", included ? nil : "it can fail, if a `#{decl.name}` is used as `#{open.name}`") }
        @facts = saved
      end
    end

    private def accept(clause : Clause, m : Method, open : String, through : String?) : Nil
      what = "expects #{clause.text}#{" of #{@label}" if clause.source} allows all that #{open} does"
      through = "it reads the object's state, which `#{open}` says nothing of" if reads_state?(clause, m)
      claim = claimed(clause)
      obligation(clause, what, claim)
      @facts.pop
      @obligations[-1] = @obligations[-1].copy_with(through: through, checked: false)
    rescue ex : Untranslatable
      uncovered(clause, "#{what}: #{through || reason(ex)}", checked: false)
    end

    # The methods that must keep `decl`'s `maintains`.
    private def maintainers(decl : TypeDecl) : Array(String)
      decl.methods.select { |method| method.body && (maintained?(method) || posed?(method)) }.map { |method| "#{decl.name}.#{method.name}" }
    end

    # The `guarantees` and `maintains` the method must establish where a
    # path ends with `result`; `at` names an early `return`.
    private def finish(result : Term?, at : Return?) : Nil
      m = @method || return
      decl = @decl || return
      result = result.copy_with(present: "true") if result && result.present.nil? && never_nil?(m.ret)
      result = result.copy_with(kind: kind(without_nil(m.ret))) if result && result.present == "false"
      @result = result.try { |found| held_as(found, m.ret) }
      where = at ? " (return at #{at.line}:#{at.col})" : ""
      @promising = true
      m.guarantees.each do |clause|
        places = clause.cond
        next prove_places(clause, places, where) if places.is_a?(Places)
        prove_clause(clause, "guarantees #{clause.text}#{" in #{@label}" if clause.source}#{where}", Drops.guarantees(@label))
      end
      decl.maintains.each { |clause| prove_clause(clause, "maintains #{clause.text} after #{@label}#{where}", Drops.after(@label)) } if maintained?(m)
      decl.maintains.each { |clause| prove_clause(clause, "maintains #{clause.text} after #{@label}#{where}", "", checked: false) } if posed?(m)
    ensure
      @promising = false
    end

    # Walks a list of statements; the last one's value when `value` is set.
    private def block(list : Array(Expr), value : Bool) : Term?
      result = nil
      list.each_with_index do |stmt, i|
        if value && i == list.size - 1
          result = term(stmt)
        else
          statement(stmt)
        end
      end
      result
    end

    private def reset : Nil
      @decls = [] of String
      @facts = [] of String
      @vars = {} of String => Term
      @inputs = {} of String => String
      @types = {} of String => String
      @elements = {} of String => TypeNode?
      @counter = 0
      @result = nil
      @raises = nil
      @assumed = Set(String).new
      @loops = [] of LoopFrame
      @runs = [] of String
      @sizes = [] of String
      @trusted = Set(String).new
      @stirred = false
      @made = {} of UInt64 => Hash(String, Term)
      @templates = [] of Template
      clear_sweeps
      @holding = {} of String => String
      @contents = {} of String => Change
      @definitions = [] of String
      @read = {} of String => Term
      @names = {} of String => String
      @functions = Set(String).new
      @lengths = {} of String => String
      @one_array = {} of {String, String} => String
      @passing = Set(String).new
      @unsaid = [] of Unsaid
      @untyped = Set(String).new
      @objects = {} of String => TypeDecl
      @newborns = {} of String => Newborn
      @lost = {} of String => {String, Int32}
      @self_object = nil
      @returns = nil
      @silent = false
      @foreign = false
      @walks = 0
    end

    # Whether `maintains` must hold after `m`, as Contracts checks it.
    private def maintained?(m : Method) : Bool
      return false if m.name.starts_with?('_') || m.kind == "abstract"
      m.self_recv || m.kind == "be" || mutates?(m)
    end

    # Whether `m` is a `_` method that may change its object, and that other
    # objects call, or that is a message: no caller of its own restores
    # `maintains` after it.
    private def posed?(m : Method) : Bool
      return false if m.self_recv || m.body.nil? || !m.name.starts_with?('_')
      m.kind == "be" || (mutates?(m) && posed.includes?(m.name))
    end

    # The names of the `_` methods called on something other than `self`.
    private def posed : Set(String)
      @posed ||= begin
        names = Set(String).new
        @programs.each do |program|
          program.items.select(TypeDecl).flat_map(&.methods).each do |method|
            method.body.try &.each do |stmt|
              Walk.find(stmt) do |e|
                recv = e.is_a?(Call) ? e.recv : nil
                names << e.name if e.is_a?(Call) && recv && !recv.is_a?(SelfRef) && e.name.starts_with?('_')
                names << e.name if e.is_a?(AmpMethod) && e.name.starts_with?('_')
                false
              end
            end
          end
        end
        names
      end
    end

    # Whether a method may change its receiver: a `ref` method, written so
    # or so by its name.
    private def mutates?(m : Method) : Bool
      m.kind != "def" || (m.cap || (Rules.mutating_name?(m.name) ? "ref" : nil)).in?("ref", "iso", "trn")
    end

    # An input of the method: a parameter, or a field's value on entry.
    # `unshared` says no other reference can change it, when an array.
    private def input(name : String, symbol : String, type : TypeNode?, unshared = false) : Nil
      if type.is_a?(NamedType) && type.name == "Env" && !@named.has_key?("Env") && !name.starts_with?('@')
        return input("#{name}.args", "args", NamedType.new(0, 0, "Array", [NamedType.new(0, 0, "String")] of TypeNode, "val"), true)
      end
      if array?(type)
        sym = symbol("#{symbol}_size")
        @decls << "(declare-const #{sym} Int)"
        @facts << Smt.size(sym)
        @inputs[sym] = "#{name}.size"
        term = new_array(element_type(type), sym)
        id = term.array.as(String)
        unshared ? (@trusted << id) : share(id, sym)
        @vars[name] = term
        return
      end
      int = Smt.integer(type)
      bool = type.is_a?(NamedType) && type.name == "Bool"
      unless int || bool
        @vars[name] = fresh(symbol, type: type) if optional?(type) || members(type) || type.is_a?(TupleType) || kind(type)
        return
      end
      sym = symbol(symbol)
      @decls << "(declare-const #{sym} #{int ? "Int" : "Bool"})"
      @facts << Smt.in_range(sym, int) if int
      @types[name] = int if int
      @inputs[sym] = name
      @vars[name] = Term.new(sym, !bool, present: "true", kind: kind(type))
    end

    private def symbol(base : String) : String
      @counter += 1
      "#{base.gsub(/[^A-Za-z0-9_]/, "_")}_#{@counter}"
    end

    # The unknown size of an array.
    private def fresh_size : Term
      term = fresh("size", "USize")
      @facts << Smt.size(term.text)
      term
    end

    # A new unknown value, within `int`'s bounds when given, or those of `type`.
    private def fresh(base : String, int : String? = nil, type : TypeNode? = nil) : Term
      if optional?(type) && (value = without_nil(type))
        return fresh(base, int, value).copy_with(present: flag)
      end
      return tuple(type.types.map { |part| fresh(base, type: part) }) if type.is_a?(TupleType)
      bool = type.is_a?(NamedType) && type.name == "Bool"
      int ||= Smt.integer(type)
      enum_name = members(type)
      sym = symbol("u_#{base}")
      @decls << "(declare-const #{sym} #{bool ? "Bool" : "Int"})"
      @facts << Smt.in_range(sym, int) if int
      @facts << member(sym, enum_name) if enum_name
      @untyped << sym unless int || bool || enum_name
      named = kind(type)
      Term.new(sym, !bool, present: named || never_nil?(type) ? "true" : nil, members: enum_name, kind: named)
    end

    # A tuple of `parts`. An array or object in it is read as an unknown one.
    private def tuple(parts : Array(Term)) : Term
      Term.new(fresh("tuple").text, true, present: "true", parts: parts.map(&.copy_with(array: nil, object: nil)))
    end

    # An unknown `Bool`.
    private def flag : String
      fresh("flag", type: NamedType.new(0, 0, "Bool")).text
    end

    # A new unknown value for `name`, which held `old`.
    private def again(name : String, int : String?, old : Term) : Term
      return fresh(name) if old.parts
      type = old.members.try { |enum_name| NamedType.new(0, 0, enum_name) } || (old.int ? nil : NamedType.new(0, 0, "Bool"))
      fresh(name, int, type).copy_with(present: old.optional? ? flag : old.present, kind: old.kind)
    end

    # `value` held by a variable of the type `type`.
    private def held_as(value : Term, type : TypeNode?) : Term
      parts = value.parts
      if type.is_a?(TupleType) && parts && parts.size == type.types.size
        value = value.copy_with(parts: parts.zip(type.types).map { |part, each| held_as(part, each) })
      end
      held = kind(without_nil(type))
      value = value.copy_with(kind: held) if held && (changing?(held) || (held == "String" && value.present == "false"))
      optional?(type) ? value.widened : value
    end

    # Whether values of the kind `name` are strings that can change.
    private def changing?(name : String?) : Bool
      !name.nil? && name.ends_with?(" String")
    end

    # `v` assigned to a local that held `old`: where that was a string that
    # could change, so is `v`.
    private def held_like(v : Term, old : Term?) : Term
      return v if old.nil? || v.kind != "String" || old.kind == "String"
      v.copy_with(kind: old.kind)
    end

    private def optional?(type : TypeNode?) : Bool
      type.is_a?(UnionType) && type.types.any? { |each| nil_type?(each) || optional?(each) }
    end

    private def nil_type?(type : TypeNode) : Bool
      type.is_a?(NamedType) && type.name.in?("Nil", "None")
    end

    # The one type that the optional `type` holds besides nil; a type that
    # says nothing when there are several.
    private def without_nil(type : TypeNode?) : TypeNode?
      return type unless type.is_a?(UnionType)
      rest = type.types.reject { |each| nil_type?(each) }
      rest.size == 1 ? rest[0] : IsectType.new(type.line, type.col, rest)
    end

    # Whether no value of `type` is nil, as far as its name tells: an alias
    # or a type parameter may stand for an optional.
    private def never_nil?(type : TypeNode?) : Bool
      return type.is_a?(TupleType) unless type.is_a?(NamedType)
      return true if Smt.integer(type) || members(type)
      return true if type.name.in?("Bool", "String", "Array", "Hash", "Float32", "Float64")
      @named.has_key?(type.name) && !@decl.try(&.tparams.any? { |tparam| tparam.name == type.name })
    end

    # The enum that `type` names, if any.
    private def members(type : TypeNode?) : String?
      type.name if type.is_a?(NamedType) && @enums.has_key?(type.name)
    end

    # `term` is one of the members of the enum `name`.
    private def member(term : String, name : String) : String
      "(and (<= 0 #{term}) (< #{term} #{@enums[name].size}))"
    end

    # Why a clause is not covered.
    private def reason(ex : Untranslatable) : String
      ex.message || "it uses something the prover cannot model"
    end

    private def assume(clause : Clause) : Nil
      return if clause.cond.is_a?(Places)
      @facts << claimed(clause, lenient: true)
    rescue Untranslatable
    end

    # `op` names the clause's check as `Drops` does: a loop's or block's
    # `maintains` unless given. It is proved at `at`, if not where it is written.
    private def prove_clause(clause : Clause, what : String, op : String = Drops::MAINTAINS, at : Node = clause, checked : Bool = true) : Nil
      saved = @vars
      @vars = @vars.merge({"result" => @result}.compact)
      term = claimed(clause)
      early = !@early.empty? && tested_old?(clause.cond)
      obligation(at, what, term, op, checked)
      return if @silent
      @obligations[-1] = @obligations[-1].copy_with(beside: EARLY) if early
      @obligations[-1] = @obligations[-1].copy_with(unsaid: @unsaid.dup, speaks: named_in(clause.cond)) unless @unsaid.empty?
    rescue ex : Untranslatable
      uncovered(at, "#{what}: #{reason(ex)}", op, checked: checked)
    ensure
      @vars = saved if saved
    end

    EARLY = "or its `old(…)` stops the program: it is worked out on entry, whatever is tested before it"

    # Whether `e` uses an `old(…)` only when something else holds.
    private def tested_old?(e : Expr) : Bool
      tested = [] of Expr
      Walk.find(e) do |part|
        case part
        when Binary  then tested << part.right if part.op.in?("&&", "||")
        when Ternary then tested << part.then_ << part.else_
        end
        false
      end
      tested.any? { |part| !Walk.find(part, &.is_a?(Old)).nil? }
    end

    # That `clause` holds, and that computing it stops nowhere: its sums and
    # conversions fit, and it divides by nothing that is zero. With
    # `lenient`, for a clause taken as given, what cannot be said is left out.
    private def claimed(clause : Clause, lenient = false) : String
      outer, was = @sides, @lenient
      sides = @sides = [] of String
      @early = [] of String
      @lenient = lenient
      claim = bool(clause_term(clause.cond))
      sides.concat(@early)
      sides.empty? ? claim : conjunction(sides + [claim])
    ensure
      @sides, @lenient = outer, was || false
    end

    # Adds what the operation `e` in a clause checks when it runs: that
    # `result` fits its type, and that `divisor` is not zero.
    private def fits(e : Node, result : String, divisor : String? = nil) : Nil
      sides = @sides || return
      type = (Smt.integer(e.checked) if e.is_a?(Binary | Unary)) || @clause_types[e.object_id]? || (sum_type(e) unless @apart)
      unless type
        raise Untranslatable.new unless @lenient
        return
      end
      sides << "(not (= #{divisor} 0))" if divisor
      sides << Smt.in_range(result, type)
    end

    # The integer type of a sum in a clause of the method being walked,
    # which is that of any local, field or array size in it; nil when it
    # has none.
    private def sum_type(e : Node) : String?
      case e
      when Binary     then sum_type(e.left) || sum_type(e.right)
      when Unary      then sum_type(e.operand)
      when Paren, Old then sum_type(e.expr)
      when IVarRef    then @types["@#{e.name}"]?
      when Ident      then @types[e.name]? || getter_type(e.name)
      when Call
        recv = e.recv
        return getter_type(e.name) if recv.nil? || recv.is_a?(SelfRef)
        "USize" if e.name == "size" && (array_value(recv) || string_value(recv))
      end
    end

    private def getter_type(name : String) : String?
      body = getter(name) || return
      @depth += 1
      begin
        sum_type(body)
      ensure
        @depth -= 1
      end
    end

    # The value of a clause's condition, or of a part of it. When it cannot
    # be said, what was assumed on the way, such as `a` being false for the
    # right side of `a || b`, is dropped.
    private def clause_term(e : Expr) : Term
      facts = @facts.dup
      begin
        @clause = true
        value(e)
      rescue ex : Untranslatable
        @facts = facts
        raise ex
      ensure
        @clause = false
      end
    end

    # Records that `claim` must hold here, then assumes it, as the program
    # would have stopped otherwise. `op` names the operation whose check
    # this is, if any, and `checked` whether one runs.
    private def obligation(at : Node, what : String, claim : String, op : String = "", checked : Bool = true) : Nil
      @sides.try(&.<<(claim)) if @silent
      return @facts << claim if @silent
      query = Smt::Query.new(@decls.dup, @definitions + @facts, claim, @inputs.keys)
      file, line, col, inlined = position(at)
      @obligations << Obligation.new(file, line, col, what + inlined, query, @inputs.dup, method: @label, assumed: @assumed.dup, promise: @promising, counter: counter(at, what), run: @runs.join(", "), node: at.object_id, op: op, path: @path, at: {at.line, at.col}, sizes: @stirred ? @sizes.dup : [] of String, checked: checked, passes: at.is_a?(Clause) && passes?(at), passing: at.is_a?(Clause) ? @passing.dup : Set(String).new)
      @facts << claim
    end

    # An obligation the prover cannot decide, for the check `op` names, if
    # any; `stops` when the walk of the method ends there.
    private def uncovered(at : Node, reason : String, op : String = "", stops : Bool = false, checked : Bool = true) : Nil
      return if @silent
      file, line, col, inlined = position(at)
      @obligations << Obligation.new(file, line, col, "not covered", nil, {} of String => String, reason.sub(/;|$/, "#{inlined}\\0"), method: @label, promise: @promising, node: at.object_id, op: op, path: @path, at: {at.line, at.col}, stops: stops, checked: checked)
    end

    # `@f += 1`, or another literal: a counter, whose overflow is reported
    # with the others.
    private def counter(at : Node, what : String) : String?
      return unless what == "overflow" && at.is_a?(OpAssign) && at.op == "+"
      target, amount = at.target, at.value
      "@#{target.name} += #{amount.text}" if target.is_a?(IVarRef) && amount.is_a?(IntLit)
    end

    # Where to report a check: a clause taken from a trait or an interface,
    # where it was written.
    private def position(at : Node) : {String, Int32, Int32, String}
      if at.is_a?(Clause) && (source = at.source)
        return {File.basename(source.file), source.line, source.col, ""}
      end
      {@file, at.line, *column(at)}
    end

    # A node's column, or column 1 and a note for a node copied in by
    # inlining a yielding method, whose column is synthetic.
    private def column(at : Node) : {Int32, String}
      at.col < Inliner::SYNTHETIC_COLUMN ? {at.col, ""} : {1, " in an inlined method"}
    end

    private def statement(e : Expr) : Term?
      case e
      when Assign   then assign(e)
      when OpAssign then op_assign(e)
      else               term(e)
      end
    end

    # The term for `e`, for a use that cannot follow an object: one that
    # `e` gives is lost. `Raises` is stated, here and on `term`, as Crystal
    # does not infer it for the two, which call each other, and would then
    # skip the `rescue` of a caller.
    @[Raises]
    private def value(e : Expr) : Term
      found = term(e)
      if (id = found.object) && !@clause
        lose(id, e)
      end
      found
    end

    # The term for `e`, recording the obligations of the checks inside it.
    @[Raises]
    private def term(e : Expr) : Term
      case e
      when IntLit, BoolLit  then literal(e)
      when Ident            then @vars[e.name]? || bare_call(e)
      when IVarRef          then @vars["@#{e.name}"]? || unknown(e)
      when Paren, Consume   then term(e.expr)
      when Binary           then binary(e)
      when Unary            then unary(e)
      when Call             then call(e)
      when Old              then old(e)
      when ResultRef        then @vars["result"]? || unknown(e)
      when Recover          then recovered(e)
      when Sequence         then sequence(e)
      when Assign, OpAssign then statement(e) || unknown(e)
      when Checkpoint       then checkpoint_(e)
      else                       held(e) || other(e)
      end
    end

    private def literal(e : IntLit | BoolLit) : Term
      e.is_a?(IntLit) ? Term.new(Smt.number(integer(e.text)), true, present: "true") : Term.new(e.value.to_s, false, present: "true")
    end

    # A checkpoint that the walk does not start a loop from: its clauses
    # proved where it stands.
    private def checkpoint_(e : Checkpoint) : Term
      raise Untranslatable.new if @clause
      e.clauses.each { |clause| prove_clause(clause, "maintains #{clause.text} at the checkpoint") }
      fresh("value")
    end

    # A branch, loop, jump or block stops the walk; anything else is an
    # unknown value, after the checks inside it.
    private def other(e : Expr) : Term
      named = named_value(e)
      return named if named
      case e
      when NilLit             then return nil_term
      when ArrayLit           then return array_literal(e)
      when TupleLit           then return tuple(e.items.map { |item| value(item) })
      when Index              then return index(e)
      when If                 then return if_(e)
      when Ternary            then return ternary(e)
      when Case               then return case_(e)
      when Return             then return return_(e)
      when Raise, Unreachable then leave(e)
      when Begin              then return begin_(e)
      when While              then return loop_(e, e.cond, e.inverted, e.body, e.maintains)
      when Break              then return break_(e)
      when Next               then return next_(e)
      when RunOnce            then once_(e, [] of Clause, "")
      when Yield              then raise Uncovered.new(e, "a jump")
      when Lambda             then raise Uncovered.new(e, "a block")
      end
      raise Untranslatable.new if @clause
      @stirred ||= stirs_node?(e)
      Walk.map_children(e) { |child| value(child); child }
      opaque(e)
    end

    # The value of a node that the walk has no rule for.
    private def opaque(e : Expr) : Term
      case e
      when StrLit                     then interpolated(e)
      when FloatLit, CharLit, HashLit then unknown(e).copy_with(present: "true")
      else                                 unknown(e)
      end
    end

    # A constant, a member of an enum, a character, or a string without
    # interpolation;
    # nil for anything else.
    private def named_value(e : Expr) : Term?
      return string(e) if e.is_a?(StrLit)
      return Escapes.char_value(e.text).try { |code| Term.new(code.to_s, true, present: "true") } if e.is_a?(CharLit)
      return unless e.is_a?(TypeRef) || e.is_a?(EnumRef)
      constant_ref(e).try { |v| return Term.new(Smt.number(v), true, present: "true") }
      place = @enums[e.enum_name]?.try(&.index(e.member)) if e.is_a?(EnumRef)
      Term.new(place.to_s, true, present: "true", members: e.enum_name) if place && e.is_a?(EnumRef)
    end

    private def nil_term : Term
      Term.new(fresh("nil").text, true, present: "false")
    end

    # A `recover` block's value; an array it gives as `iso`, `trn` or `val`
    # is unshared from then on.
    private def recovered(e : Recover) : Term
      v = block(e.body, true) || return fresh("value")
      id = v.array
      unshare(id) if id && (e.cap || "iso").in?(UNSHARED_CAPS)
      v
    end

    private def if_(e : If) : Term
      raise Untranslatable.new if @clause
      cond = bool(value(e.cond))
      cond = "(not #{cond})" if e.negate
      yes = arm(cond) { block(e.then_, true) }
      no = arm("(not #{cond})") { (list = e.else_) ? block(list, true) : nil_term }
      merge(cond, yes, no)
    end

    private def ternary(e : Ternary) : Term
      cond = bool(value(e.cond))
      if @clause
        yes = guarded(cond) { value(e.then_) }
        no = guarded("(not #{cond})") { value(e.else_) }
        return choose([{cond, yes}, {"(not #{cond})", no}])
      end
      merge(cond, arm(cond) { value(e.then_) }, arm("(not #{cond})") { value(e.else_) })
    end

    # A `case`: each `when` is a branch, guarded by its patterns where they
    # compare the subject with a literal, and by an unknown flag otherwise.
    private def case_(e : Case) : Term
      raise Untranslatable.new if @clause
      subject = value(e.subject)
      @stirred ||= !(subject.present && e.whens.all? { |branch| narrowing?(branch) })
      arms = [] of {String, Arm?}
      taken = [] of String
      e.whens.each do |branch|
        guards = branch.patterns.map { |pattern| pattern_guard(subject, pattern) }
        guard = guards.size == 1 ? guards[0] : "(or #{guards.join(' ')})"
        if (extra = branch.guard) && !branch.patterns.empty?
          guard = "(and #{guard} #{bool(value(extra))})"
        end
        guard = "(and #{guard} #{taken.map { |earlier| "(not #{earlier})" }.join(' ')})" unless taken.empty?
        arms << {guard, arm(guard) { block(branch.body, true) }}
        taken << guard
      end
      rest = taken.empty? ? "true" : "(and #{taken.map { |earlier| "(not #{earlier})" }.join(' ')})"
      arms << {rest, arm(rest) { (list = e.else_) ? block(list, true) : nil_term }} unless e.exhaustive || every_member?(e, subject)
      merge_all(arms)
    end

    # Whether the branches of `e`, which has no `else`, name every member of
    # the enum that `subject` is one of.
    private def every_member?(e : Case, subject : Term) : Bool
      return false if e.else_ || subject.optional?
      members = @enums[subject.members]? || return false
      named = e.whens.reject(&.guard).flat_map(&.patterns).compact_map { |pattern| member_named(pattern) }
      (members - named).empty?
    end

    # The member of an enum that `pattern` names, as `Colour::Red` or `.red?`.
    private def member_named(pattern : Expr) : String?
      case pattern
      when EnumRef          then pattern.member
      when PredicatePattern then @predicates[pattern.name]?.try { |found| found.first[1].split("::").last if found.size == 1 }
      end
    end

    # Whether a branch only tests that an optional is present, which runs
    # no code of the program's.
    private def narrowing?(branch : When) : Bool
      branch.guard.nil? && branch.patterns.all? { |pattern| pattern.is_a?(TypePattern) && pattern.narrows }
    end

    # `subject` where it matches `pattern`: not nil, if the type has no nil,
    # and a truth value if the type is `Bool`.
    private def matched(subject : Term, pattern : TypePattern) : Term
      type = pattern.type
      return subject unless never_nil?(type)
      return fresh(pattern.name, type: type) if subject.int && type.is_a?(NamedType) && type.name == "Bool"
      subject.copy_with(present: "true", members: subject.members || (members(type) if pattern.narrows))
    end

    private def pattern_guard(subject : Term, pattern : Expr) : String
      case pattern
      when TypePattern
        bounded(subject, pattern.type) if pattern.narrows
        @vars[pattern.name] = matched(subject, pattern)
        if present = subject.present
          return present if pattern.narrows
          return "(and #{present} #{bool(fresh("match", type: NamedType.new(0, 0, "Bool")))})"
        end
      when IntLit, BoolLit, EnumRef
        literal = value(pattern)
        return "(= #{subject.text} #{literal.text})" if literal.int == subject.int
      when PredicatePattern
        place = @enums[subject.members]?.try(&.index(member_named(pattern)))
        same = "(= #{subject.text} #{place})"
        return subject.optional? ? "(and #{subject.present} #{same})" : same if place
      end
      bool(fresh("match", type: NamedType.new(0, 0, "Bool")))
    end

    # Bounds `subject`, which a pattern reads as a `type`: any value will do
    # for one that is nil.
    private def bounded(subject : Term, type : TypeNode?) : Nil
      return unless subject.int && unbounded?(subject)
      if int = Smt.integer(type)
        @facts << Smt.in_range(subject.text, int)
      elsif enum_name = members(type)
        @facts << member(subject.text, enum_name)
      end
      @untyped.delete(subject.text) if int || enum_name
    end

    # Whether `t` has a part whose type the walk did not know.
    private def unbounded?(t : Term) : Bool
      untyped?(t.text)
    end

    private def untyped?(text : String) : Bool
      return false if @untyped.empty?
      text.split(/\W+/).any? { |symbol| @untyped.includes?(symbol) }
    end

    # Walks one branch under `guard`, keeping what it changes apart.
    private def arm(guard : String, & : -> Term?) : Arm?
      vars, facts, assumed = @vars.dup, @facts.dup, @assumed.dup
      @facts << guard
      begin
        result = yield
        Arm.new(@vars, @facts[(facts.size + 1)..], result, @assumed)
      rescue PathEnd
        nil
      ensure
        @vars, @facts, @assumed = vars, facts, assumed
      end
    end

    private def merge(cond : String, yes : Arm?, no : Arm?) : Term
      merge_all([{cond, yes}, {"(not #{cond})", no}])
    end

    # Joins branches: the facts each added hold under its guard, and a
    # variable takes each branch's value under its guard. A branch whose
    # every path ended adds the negation of its guard instead.
    private def merge_all(arms : Array({String, Arm?})) : Term
      live = arms.compact_map { |guard, a| a ? {guard, a} : nil }
      raise PathEnd.new if live.empty?
      arms.each { |guard, a| @facts << "(not #{guard})" unless a }
      split_objects(live.map(&.[1])) if live.size > 1
      if live.size == 1
        guard, only = live[0]
        @facts << guard
        @facts.concat(only.facts)
        @vars = only.vars
        @assumed = only.assumed
        return only.value || fresh("value")
      end
      @facts << "(or #{live.map(&.[0]).join(' ')})"
      @assumed = live.reduce(Set(String).new) { |all, (_, a)| all | a.assumed }
      live.each { |guard, a| @facts << "(=> #{guard} #{conjunction(a.facts)})" unless a.facts.empty? }
      names = live.map { |_, a| a.vars.keys.to_set }.reduce { |x, y| x & y }
      @vars = names.to_h { |name| {name, choose(live.map { |guard, a| {guard, a.vars[name]} })} }
      names.each do |name|
        next unless name.starts_with?("%#")
        states = live.map { |guard, a| {guard, a.vars[name].text} }
        next if states.all? { |_, state| state == states[0][1] }
        live.each { |_, a| a.vars[name.lchop('%')]?.try { |size| @spans[a.vars[name].text] ||= size.text } }
        renew(name.lchop('%'), Change.new(nil, :joined, joins: states))
      end
      values = live.map { |guard, a| {guard, a.value} }
      known = values.compact_map { |guard, v| v ? {guard, v} : nil }
      known.size == values.size ? choose(known) : fresh("value")
    end

    # The value that each guard selects: `(ite g1 v1 (ite g2 v2 … vn))`.
    private def choose(options : Array({String, Term})) : Term
      first = options[0][1]
      return first if options.all? { |_, term| term == first }
      same = options.all? { |_, term| term.int == first.int }
      raise Untranslatable.new if @clause && !same
      text = same ? ite(options.map { |guard, term| {guard, term.text} }) : fresh("value").text
      array = options.all? { |_, term| term.array == first.array } ? first.array : nil
      presents = options.compact_map { |guard, term| (present = term.present) ? {guard, present} : nil }
      enums = options.compact_map { |_, term| term.members unless term.present == "false" }.to_set
      whole = options.all? { |_, term| term.members || term.present == "false" }
      kinds = options.compact_map { |_, term| term.kind || "" unless term.present == "false" }.to_set
      Term.new(text, same ? first.int : true, array, presents.size == options.size ? ite(presents) : nil, members: whole && enums.size == 1 ? enums.first : nil, parts: joined_parts(options), kind: kinds.size == 1 ? kinds.first.presence : nil)
    end

    # The parts of the tuple that each guard selects, when all are tuples of
    # one size.
    private def joined_parts(options : Array({String, Term})) : Array(Term)?
      sizes = options.map { |_, term| term.parts.try(&.size) }.uniq!
      return unless sizes.size == 1 && (size = sizes[0])
      Array.new(size) { |i| choose(options.map { |guard, term| {guard, term.parts.as(Array(Term))[i]} }) }
    end

    private def ite(options : Array({String, String})) : String
      return options[0][1] if options.all? { |_, text| text == options[0][1] }
      options[0...-1].reverse.reduce(options.last[1]) { |rest, (guard, text)| "(ite #{guard} #{text} #{rest})" }
    end

    private def return_(e : Return) : Term
      raise Untranslatable.new if @clause
      result = (v = e.value) ? term(v) : nil
      if returns = @returns
        returns << Arm.new(@vars.dup, @facts.dup, result, @assumed.dup)
      else
        finish(result, e)
      end
      raise PathEnd.new
    end

    private def unknown(e : Expr) : Term
      raise Untranslatable.new if @clause
      fresh("value")
    end

    private def integer(text : String) : BigInt
      digits = text.delete('_')
      negative = digits.starts_with?('-')
      digits = digits.lchop('-')
      parsed = case digits
               when .starts_with?("0x") then BigInt.new(digits[2..], 16)
               when .starts_with?("0b") then BigInt.new(digits[2..], 2)
               else                          BigInt.new(digits)
               end
      negative ? -parsed : parsed
    end

    private def int(t : Term) : String
      raise Untranslatable.new if @clause && !t.int
      t.int ? t.text : fresh("value").text
    end

    # `t` as a condition: an optional holds when it is not nil.
    private def bool(t : Term) : String
      present = t.present
      return present if present && t.optional?
      raise Untranslatable.new if @clause && t.int
      t.int ? flag : t.text
    end

    private def sequence(e : Sequence) : Term
      return run_(e) unless e.maintains.empty?
      return unknown(e) if e.body.empty?
      bound = e.bound.clamp(0, e.body.size - 1)
      e.body[0...bound].each { |stmt| statement(stmt) }
      held = e.reads ? @vars.select { |name, _| name.starts_with?('@') || name.starts_with?('#') || name.starts_with?('%') } : nil
      size = e.asks.try { |call| asked_size(call) }
      e.body[bound...-1].each { |stmt| statement(stmt) }
      found = term(e.body.last)
      @vars.merge!(held) if held
      e.asks.try { |call| asked(call, found, size) } || found
    end

    # The size of the array that `e` is called on, when known.
    private def asked_size(e : Call) : String?
      id = e.recv.try { |recv| array_value(recv) }.try(&.array) || return
      @vars[id].text
    end

    # What is known of the answer `found` to a call whose copy has been
    # walked, where the array had `size` elements before it and still has.
    private def asked(e : Call, found : Term, size : String?) : Term?
      id = e.recv.try { |recv| array_value(recv) }.try(&.array) || return
      return (includes(id, value(e.args[0])) if searched?(@elements[id]?)) if e.name == "includes?"
      return unless size && @vars[id].text == size
      if e.name == "index"
        place = fresh("index", "USize")
        present = flag
        @facts << "(=> #{present} (< #{place.text} #{size}))"
        return place.copy_with(present: present)
      end
      made = found.array.try { |each| @vars[each]? } || return
      @facts << "(#{e.name.in?("select", "reject") ? "<=" : "="} #{made.text} #{size})"
      nil
    end

    private def old(e : Old) : Term
      saved, outer = @vars, @sides
      @vars = @entry
      @sides = [] of String if outer
      found = value(e.expr)
      @sides.try { |needed| @early.concat(needed) } if outer
      found
    ensure
      @vars = saved if saved
      @sides = outer
    end

    COMPARE = {"==" => "=", "<" => "<", "<=" => "<=", ">" => ">", ">=" => ">="}

    private def binary(e : Binary) : Term
      case e.op
      when "&&", "||"                       then logical(e)
      when "==", "!=", "<", "<=", ">", ">=" then comparison(e)
      when "+", "-", "*", "/", "%"
        l, r = value(e.left), value(e.right)
        text = e.op == "+" ? joined(l, r) : nil
        @stirred ||= text.nil? && Smt.integer(e.checked).nil?
        text || arithmetic(e, e.op, l, r, Smt.integer(e.checked))
      when "&+", "&-", "&*"
        type = Smt.integer(e.wraps) || @clause_types[e.object_id]?
        @stirred ||= type.nil?
        l, r = value(e.left), value(e.right)
        type ? Term.new(Smt.wrap("(#{e.op[1]} #{int(l)} #{int(r)})", type), true) : unknown(e)
      else
        @stirred = true
        if e.op == "<<" && (arr = array_value(e.left)) && (id = arr.array)
          added = value(e.right)
          raise Untranslatable.new if @clause
          size = @vars[id]?.try(&.text) || return fresh("value")
          changed(id, :added, [added], size)
          @vars[id] = Term.new("(+ #{size} 1)", true)
          return arr
        end
        return identity(e) if e.op.in?("is", "isnt")
        l, r = value(e.left), value(e.right)
        found = bits(e, l, r)
        operated(e, e.left, [r]) unless found
        found || unknown(e)
      end
    end

    private def comparison(e : Binary) : Term
      @stirred ||= !plain?(e.left) || !plain?(e.right)
      l, r = value(e.left), value(e.right)
      operated(e, e.left, [r])
      equal = e.op.in?("==", "!=")
      opaque = equal && (l.optional? || r.optional? || (contents?(l) && contents?(r)))
      same_type(e, l, r) if l.int && r.int && !@clause && !opaque
      compared = if equal && (tested = {e.left, e.right}.index { |side| nil_literal?(side) })
                   (tested == 0 ? r : l).present.try { |present| "(not #{present})" }
                 elsif equal
                   same(l, r)
                 elsif l.int == r.int
                   "(#{COMPARE[e.op]} #{l.text} #{r.text})"
                 end
      raise Untranslatable.new((OWN_EQUALITY if l.kind && l.kind == r.kind)) if @clause && compared.nil?
      compared ||= flag
      Term.new(e.op == "!=" ? "(not #{compared})" : compared, false, present: "true")
    end

    # That two values are equal, a tuple part by part; nil when unknown.
    private def same(l : Term, r : Term) : String?
      if (ls = l.parts) && (rs = r.parts) && ls.size == rs.size
        each = ls.zip(rs).compact_map { |a, b| same(a, b).as(String?) }
        return each.size == ls.size ? "(and #{each.join(' ')})" : nil
      end
      return if l.int != r.int
      equal = "(= #{l.text} #{r.text})"
      if l.kind == "String" && r.kind == "String"
        equal = "(= #{letters(l)} #{letters(r)})"
      elsif contents?(l) && contents?(r)
        return
      end
      l.optional? || r.optional? ? same_optional(l, r, equal) : equal
    end

    private def nil_literal?(e : Expr) : Bool
      e.is_a?(Paren) ? nil_literal?(e.expr) : e.is_a?(NilLit)
    end

    # Two values, either of which may be nil, are equal when both are nil,
    # or neither is and they are the same; nil when that is not known of one.
    private def same_optional(l : Term, r : Term, equal : String) : String?
      a, b = l.present || return, r.present || return
      "(and (= #{a} #{b}) (=> #{a} #{equal}))"
    end

    # Whether `t` may stand for a value with contents, as an array or an
    # object: `==` says its contents are equal now, which one variable for
    # both would make true for good.
    private def contents?(t : Term) : Bool
      !t.array.nil? || !t.object.nil? || (t.int && unbounded?(t))
    end

    # Bounds each side of a comparison by the type of the other, which is
    # its own: in `i < words.size`, with `i` a `USize`, the size is one.
    private def same_type(e : Binary, l : Term, r : Term) : Nil
      left, right = value_type(e.left), value_type(e.right)
      @facts << Smt.in_range(r.text, left) if left && !right
      @facts << Smt.in_range(l.text, right) if right && !left
    end

    # `a & m`, with `m` a literal, which lies from 0 to `m`, and `a >> n`,
    # with `n` a literal below the width of `a`, which is `a` divided by a
    # power of two and rounded down; nil for any other operation.
    private def bits(e : Binary, l : Term, r : Term) : Term?
      return if @clause || !l.int || !r.int
      if e.op == "&" && (mask = natural(e.right) || natural(e.left))
        masked = fresh("value")
        @facts << "(and (<= 0 #{masked.text}) (<= #{masked.text} #{mask}))"
        masked
      elsif e.op == ">>" && (places = natural(e.right)) && (type = value_type(e.left)) && places < width(type)
        Term.new("(div #{l.text} #{BigInt.new(2) ** places})", true)
      end
    end

    private def width(type : String) : Int32
      type[/\d+\z/]?.try(&.to_i) || 32
    end

    # The value of `e`, when it is a literal that is not negative.
    private def natural(e : Expr) : BigInt?
      e = e.expr if e.is_a?(Paren)
      return unless e.is_a?(IntLit)
      n = integer(e.text)
      n unless n < 0
    end

    # `a && b` and `a || b`: the checks in `b` hold only where `b` runs, so
    # the facts they add are guarded by `a`, or by its negation.
    private def logical(e : Binary) : Term
      left = value(e.left)
      l = bool(left)
      return fallback(e, left) if @clause && left.optional? && e.op == "||"
      r = guarded(e.op == "&&" ? l : "(not #{l})") { bool(value(e.right)) }
      Term.new("(#{e.op == "&&" ? "and" : "or"} #{l} #{r})", false, present: "true")
    end

    # The block's result; the facts and checks that it adds hold where
    # `guard` does.
    private def guarded(guard : String, & : -> T) : T forall T
      before = @facts.size
      @facts << guard
      had = @sides.try(&.size) || 0
      result = yield
      @sides.try { |sides| (had...sides.size).each { |i| sides[i] = "(=> #{guard} #{sides[i]})" } }
      added = @facts.pop(@facts.size - before - 1)
      @facts.pop
      @facts << "(=> #{guard} #{conjunction(added)})" unless added.empty?
      result
    end

    # The mathematical result of `a op b`; when `type` says the operation
    # is checked, an obligation that it fits, and for `/` and `%` that `b`
    # is not zero.
    private def arithmetic(at : Node, op : String, a : Term, b : Term, type : String?) : Term
      x, y = int(a), int(b)
      {a, b}.each { |side| @facts << Smt.in_range(side.text, type) if side.int && unbounded?(side) } if type && !@clause
      result = case op
               when "+" then "(+ #{x} #{y})"
               when "-" then "(- #{x} #{y})"
               when "*" then "(* #{x} #{y})"
               when "/" then Smt.quotient(x, y)
               else          Smt.remainder(x, y)
               end
      if @clause
        fits(at, result, op == "/" || op == "%" ? y : nil)
        return Term.new(result, true, present: "true")
      end
      return fresh("value") unless type
      name = Drops.op(at, op)
      obligation(at, "division by zero", "(not (= #{y} 0))", name) if op == "/" || op == "%"
      obligation(at, "overflow", Smt.in_range(result, type), name)
      Term.new(result, true, present: "true")
    end

    private def unary(e : Unary) : Term
      operand = value(e.operand)
      @stirred ||= e.op == "!" ? operand.int : Smt.integer(e.checked).nil?
      return Term.new("(not #{bool(operand)})", false, present: "true") if e.op == "!"
      result = "(- #{int(operand)})"
      if @clause
        fits(e, result)
        return Term.new(result, true, present: "true")
      end
      type = Smt.integer(e.checked)
      operated(e, e.operand) unless type
      return fresh("value") unless type
      obligation(e, "overflow", Smt.in_range(result, type), Drops.op(e, "neg"))
      Term.new(result, true, present: "true")
    end

    private def assign(e : Assign) : Term?
      raise Untranslatable.new if @clause
      target = e.target
      if target.is_a?(Call) && (recv = target.recv)
        call(Call.new(e.line, e.col, recv, "#{target.name}=", [e.value], [] of NamedArg, nil, true, target.name_line, target.name_col))
        return
      end
      v = target.is_a?(Ident) ? term(e.value) : value(e.value)
      name = case target
             when Ident   then target.name
             when IVarRef then "@#{target.name}"
             end
      return write(target, v) unless name
      v = v.copy_with(object: nil) unless target.is_a?(Ident)
      type = target.is_a?(IVarRef) ? field_type(target) : e.type
      v = held_as(v, type)
      v = held_like(v, @vars[name]?) unless target.is_a?(IVarRef)
      v = v.widened if type.nil? && @vars[name]?.try(&.optional?)
      v = Term.new("false", false, present: v.present) if v.present == "false" && truth?(e.type, @vars[name]?)
      int = Smt.integer(e.type) || @types[name]? || value_type(e.value)
      if int && v.int
        @facts << Smt.in_range(v.text, int)
        @types[name] = int
      end
      v.array.try { |id| hold(id, name, Prover.new_array?(e.value)) }
      @vars[name] = v
    end

    # Whether a variable holds a `Bool` or nil, from its declared type, else
    # from what it held.
    private def truth?(type : TypeNode?, old : Term?) : Bool
      return !old.nil? && !old.int if type.nil?
      held = without_nil(type)
      held.is_a?(NamedType) && held.name == "Bool"
    end

    # `v` assigned to a place other than a variable.
    private def write(target : Expr, v : Term) : Nil
      arr = target.is_a?(Index) ? array_value(target.recv) : nil
      @stirred ||= arr.nil?
      args = write_place(target, arr)
      arr.try(&.array).try { |id| replace(id, args, v) }
      havoc if arr.nil? && changes_self?(target)
    end

    # The array `id` after `v` is written at the index in `args`.
    private def replace(id : String, args : Array(Term), v : Term) : Nil
      at = args[0].text if args.size == 1 && args[0].int
      at ? changed(id, :replaced, [v], at) : renew(id)
      written(id, at)
    end

    # The array `id` assigned to `name`, a local or `@field`: unshared when
    # it is new and only `name` can reach it, a kept local or field, and no
    # longer when an unshared array is given another name.
    private def hold(id : String, name : String, fresh : Bool) : Nil
      if fresh && (@kept.includes?(name) || @own.includes?(name.lchop('@')) && name.starts_with?('@'))
        @trusted << id
        @kept_ids << id
      elsif @kept_ids.includes?(id) && !@kept.includes?(name)
        @trusted.delete(id)
      end
    end

    private def op_assign(e : OpAssign) : Term?
      raise Untranslatable.new if @clause
      target = e.target
      name = case target
             when Ident   then target.name
             when IVarRef then "@#{target.name}"
             end
      return place_op_assign(e, target) unless name
      current = @vars[name]? || fresh(name)
      rhs = value(e.value)
      @stirred ||= Smt.integer(e.checked).nil? && !e.op.starts_with?('&')
      @vars[name] = combined(e, current, rhs, @types[name]?)
    end

    # The value that `e` assigns: `current` and `rhs` under its operator.
    private def combined(e : OpAssign, current : Term, rhs : Term, type : String?) : Term
      if e.op.starts_with?('&')
        type = Smt.integer(e.wraps) || type
        return type ? Term.new(Smt.wrap("(#{e.op[1]} #{int(current)} #{int(rhs)})", type), true, present: "true") : fresh("value")
      end
      checked = Smt.integer(e.checked) || return fresh("value")
      arithmetic(e, e.op, current, rhs, checked)
    end

    # `a[i]! += v`, which reads `a` and `i` once, then the element, then
    # `v`; or `x.n += v`.
    private def place_op_assign(e : OpAssign, target : Expr) : Nil
      arr = target.is_a?(Index) ? array_value(target.recv) : nil
      if target.is_a?(Index) && (id = arr.try(&.array))
        args = write_place(target, arr)
        known = args.size == 1 && args[0].int
        v = combined(e, known ? element(id, args[0].text, "true") : fresh("value"), value(e.value), nil)
        id = array_value(target.recv).try(&.array) || id if target.recv.is_a?(Ident | IVarRef)
        out_of_range(id, args) if target.bang
        @stirred = true
        replace(id, args, v)
        return
      end
      combined(e, value(target), value(e.value), nil)
      @stirred = true
      havoc if changes_self?(target)
    end

    # A call on an array, or to a getter, read in place.
    private def read_call(e : Call) : Term?
      recv = e.recv
      if block = e.block
        return @clause ? sweep(e, block) : nil
      end
      if @clause && recv && (read = object_read(e, recv))
        return read
      end
      if recv && (arr = array_value(recv))
        array_call(e, arr)
      elsif recv && (size = string_size(e, recv))
        size
      elsif recv && (field = lasting_field(e))
        field
      elsif (recv.nil? || recv.is_a?(SelfRef)) && e.args.empty? && e.named.empty? && (body = getter(e.name))
        inline(body)
      elsif recv.is_a?(TypeRef) && e.args.empty? && e.named.empty?
        primitive_getter(e)
      end
    end

    # `env.args`, of a parameter that is the program's `Env`: one array,
    # which never changes; nil for any other call.
    private def env_args(e : Call) : Term?
      recv = e.recv
      @vars["#{recv.name}.args"]? if recv.is_a?(Ident) && e.name == "args" && e.args.empty? && e.named.empty?
    end

    # `P.name` read in place, for a getter of the primitive `P`. One that
    # returns an object is walked as a call, which can follow it.
    private def primitive_getter(e : Call) : Term?
      decl, m = callee(e) || return
      return if decl.kind != "primitive" || returns_object?(m)
      body = getter(e.name, decl) || return
      saved = @decl
      @decl = decl
      inline(body)
    ensure
      @decl = saved if saved
    end

    private def call(e : Call) : Term
      if known = env_args(e) || nil_test(e) || member_test(e) || read_call(e) || type_bound(e)
        return known
      end
      recv = e.recv
      return clause_conversion(e, recv) if @clause
      if body = e.block
        return in_place(e, recv, body) || raise Uncovered.new(e, "a block")
      end
      if (from = e.converts) && recv
        return conversion(e, recv, from)
      end
      if recv.nil? && Rules::CONVERSIONS.has_key?(e.name)
        return unknown(e)
      end
      if found = recv.try { |value| pony_conversion(e, value) || reported_sum(e, value) }
        return found
      end
      receiver = recv ? term(recv) : nil
      if receiver && (id = receiver.array) && @vars.has_key?(id)
        return array_call(e, receiver)
      end
      least_or_greatest(e, receiver) || reaching(e, receiver)
    end

    # `recv.u8`, wrapped into its type; nil for any other call.
    private def pony_conversion(e : Call, recv : Expr) : Term?
      return unless PONY_CONVERSIONS.includes?(e.name) && e.args.empty?
      v = value(recv)
      plain?(recv) && v.int ? wrapped(v, PONY_TARGETS[e.name]) : fresh("value")
    end

    # The operator of each of Pony's operations that report an overflow.
    REPORTED = {"addc" => "+", "subc" => "-", "mulc" => "*", "divc" => "/"}

    # `a.addc(b)` and the like on integers: the result, known when it fits,
    # and whether it does not; nil for any other call.
    private def reported_sum(e : Call, recv : Expr) : Term?
      op = REPORTED[e.name]? || return
      type = value_type(recv) || Smt.integer(receiver_type(e)) || return
      return unless e.args.size == 1 && e.named.empty?
      a, b = value(recv), value(e.args[0])
      return unless a.int && b.int
      {a, b}.each { |side| @facts << Smt.in_range(side.text, type) if unbounded?(side) }
      exact = op == "/" ? Smt.quotient(a.text, b.text) : "(#{op} #{a.text} #{b.text})"
      fits = Smt.in_range(exact, type)
      fits = "(and (not (= #{b.text} 0)) #{fits})" if op == "/"
      result = fresh("sum", type)
      @facts << "(=> #{fits} (= #{result.text} #{exact}))"
      tuple([result.copy_with(present: "true"), Term.new("(not #{fits})", false, present: "true")])
    end

    # The type a round printed for the receiver of `e`.
    private def receiver_type(e : Call) : TypeNode?
      @receivers[{@path, e.name_line, e.name_col}]?.try { |printed| PonyType.parse(printed) }
    end

    # `x.nil?`; nil for any other call.
    private def nil_test(e : Call) : Term?
      recv = e.recv
      return if recv.nil? || e.name != "nil?" || !e.args.empty? || e.block
      present = term(recv).present
      raise Untranslatable.new if @clause && present.nil?
      Term.new(present ? "(not #{present})" : flag, false, present: "true")
    end

    # `x.red?`, for `x` a member of an enum; nil for any other call.
    private def member_test(e : Call) : Term?
      recv = e.recv
      found = @predicates[e.name]? || return
      return if recv.nil? || recv.is_a?(SelfRef | TypeRef) || !e.args.empty? || e.block || callee(e)
      return unless recv.is_a?(Ident | IVarRef | ResultRef | Old | Paren | Call)
      v = (recv.is_a?(Call) ? lasting_field(recv) : value(recv)) || return
      enum_name = v.members || return
      wanted = found.find { |_, shown| shown.starts_with?("#{enum_name}::") } || return
      place = @enums[enum_name].index(wanted[1].lchop("#{enum_name}::")) || return
      Term.new("(= #{v.text} #{place})", false, present: "true")
    end

    # `a.min(b)` and `a.max(b)`, `a` an integer; nil for any other call.
    private def least_or_greatest(e : Call, a : Term?) : Term?
      return unless a && a.int && e.args.size == 1 && {"min", "max"}.includes?(e.name)
      b = value(e.args[0])
      return fresh("value") unless b.int
      Term.new("(ite (#{e.name == "min" ? "<" : ">"} #{a.text} #{b.text}) #{a.text} #{b.text})", true)
    end

    # A call that runs a method, on `receiver` when it names one.
    private def reaching(e : Call, receiver : Term?) : Term
      args = e.args.map { |arg| term(arg) }
      named = e.named.to_h { |arg| {arg.name, term(arg.value)} }
      @stirred = true if !reserves?(e) && !fills?(e) && stirs?(e, args + named.values)
      filled_array(e, args).try { |found| return found }
      object = receiver.try { |found| tracked(found) }
      others_expect(e, args, named)
      target = callee(e, object)
      exposed(e, target)
      if target
        return contracted(e, target, args, named, object)
      end
      if made = empty_array(e) || default_object(e)
        return made
      end
      lose(object, e) if object
      (args + named.values).each { |arg| passed(arg, e) }
      havoc if !e.post && changes_self?(e)
      partial(e)
      fresh("value")
    end

    # Whether the call `e` may run code that changes an array that exists:
    # not when it posts a message, which runs later, nor when it calls a
    # primitive's method given only integers, which holds no state and is
    # handed no reference.
    private def stirs?(e : Call, args : Array(Term)) : Bool
      return false if e.post
      !(e.recv.is_a?(TypeRef) && args.all?(&.int) && callee(e).try(&.[0].kind) == "primitive")
    end

    # `Int32.min_value` and `Int32.max_value`: the integer type's bounds.
    private def type_bound(e : Call) : Term?
      return unless e.args.empty? && {"min_value", "max_value"}.includes?(e.name)
      recv = e.recv
      type = recv.is_a?(TypeRef) ? recv.type : nil
      return unless type.is_a?(NamedType) && type.args.empty?
      low, high = Smt::RANGES[PonyType::TO_PONY[type.name]? || type.name]? || return
      Term.new(Smt.number(e.name == "min_value" ? low : high), true)
    end

    # `x.u8` and the like on an integer: `x` wrapped into the target type,
    # as Pony's conversions do, so a value that fits keeps its value.
    private def wrapped(v : Term, target : String) : Term
      low, high = Smt::RANGES[target]? || return fresh("value")
      base = Smt.number(low)
      Term.new("(+ (mod (- #{v.text} #{base}) #{Smt.number(high - low + 1)}) #{base})", true)
    end

    # A call whose name ends in `!` may raise.
    private def partial(e : Call) : Nil
      return unless e.name.ends_with?('!')
      @unknown_failures << e.name
      may_raise(bool(fresh("ok", type: NamedType.new(0, 0, "Bool"))))
    end

    # An array passed to a call may come back with another size, unless it
    # is an `iso`, `trn` or `val` parameter, which no call can change.
    private def forget(arg : Term) : Nil
      id = arg.array || return
      resize(id) unless @params.includes?(id)
    end

    # An array passed to a call: another reference may hold it from then
    # on, and it may come back changed (`forget`).
    private def passed(arg : Term, at : Expr? = nil) : Nil
      arg.object.try { |id| lose(id, at) }
      escaped(arg)
      forget(arg)
    end

    # An array that another reference may hold from now on: one the walk
    # knew to be unshared until then no longer is.
    private def escaped(arg : Term) : Nil
      id = arg.array || return
      @trusted.delete(id) if @kept_ids.includes?(id)
    end

    # Gives the array `id` an unknown size, listed among the sizes a
    # dropped check may not rest on unless no other reference can change
    # that array.
    private def resize(id : String) : Nil
      @stirred = true
      term = fresh_size
      share(id, term.text) unless @trusted.includes?(id)
      @vars[id] = term
      renew(id)
    end

    # Lists `symbol`, a fact about array `id`, among those a dropped check
    # may not rest on once code has run.
    private def share(id : String, symbol : String) : Nil
      @sizes << symbol
      (@shared[id] ||= [] of String) << symbol
    end

    # Array `id` is now unshared: what is known of it stays known.
    private def unshare(id : String) : Nil
      @trusted << id
      @kept_ids.delete(id)
      @shared.delete(id).try { |symbols| @sizes -= symbols }
    end

    # Starts a new state of the contents of array `id`, made by `change`
    # from the state before, or of which nothing is known.
    private def renew(id : String, change : Change? = nil) : Nil
      change.from.try { |from| @spans[from] ||= @vars[id].text } if change
      state = symbol("contents")
      @contents[state] = change if change
      @vars["%#{id}"] = Term.new(state, false)
    end

    private def contents(id : String) : String?
      @vars["%#{id}"]?.try(&.text)
    end

    # An element of an array the prover knows written with an unknown
    # value; whether `target` is one.
    private def renew_index(target : Expr) : Bool
      return false unless target.is_a?(Index)
      id = array_value(target.recv).try(&.array) || return false
      renew(id)
      written(id)
      true
    end

    # After a write to the element at `at` of array `id`, or to any element
    # when nil: each other array that may be the same one changed there, if
    # it is.
    private def written(id : String, at : String? = nil) : Nil
      @vars.keys.each do |name|
        other = name.lchop('%')
        next if other == name || other == id
        guard = one_array(id, other) || next
        renew(other, Change.new(contents(other), :framed, at: @vars[other].text, places: [Spot.new(at, guard)]))
      end
    end

    # What holds when the arrays `a` and `b` are one: an unknown when other
    # references may hold both, and nil when they cannot be one.
    private def one_array(a : String, b : String) : String?
      return "true" if a == b
      return if @trusted.includes?(a) || @trusted.includes?(b)
      pair = a < b ? {a, b} : {b, a}
      @one_array[pair]? || (@one_array[pair] = fresh("one", type: NamedType.new(0, 0, "Bool")).text)
    end

    # The templates that apply to array `id`'s elements.
    private def templates(id : String) : Array(Template)
      type = template_type(@elements[id]?)
      @templates.select { |template| template.type == type }
    end

    private def template_type(type : TypeNode?) : String
      return "#{template_type(without_nil(type))}?" if type && optional?(type)
      Smt.integer(type) || (type.is_a?(NamedType) ? type.name : "")
    end

    # Whether every element of array `id` satisfies `t` now.
    private def holds(id : String, t : Template) : String
      state = contents(id) || return flag(id)
      held(state, t, id)
    end

    # Whether every element in the state `state` of array `id`'s contents
    # satisfies `t`, folded from the changes that made it: the same term
    # each time it is asked. A state of which nothing is known gives an
    # unknown, listed with the sizes of shared arrays.
    private def held(state : String, t : Template, id : String) : String
      key = "#{state}|#{t.type}|#{t.text}"
      if known = @holding[key]?
        return known
      end
      change = @contents[state]? || return @holding[key] = flag(id)
      @holding[key] = case change.kind
                      in .made?                         then conjunction(change.values.map { |v| satisfies(t, v) })
                      in .filled?                       then "(or (= #{change.at} 0) #{satisfies(t, change.values[0])})"
                      in .added?, .fronted?, .inserted? then "(and #{before(change, t, id)} #{satisfies(t, change.values[0])})"
                      in .replaced?                     then weakened("(and #{before(change, t, id)} #{satisfies(t, change.values[0])})")
                      in .popped?, .shifted?, .deleted? then weakened(before(change, t, id))
                      in .cleared?                      then "true"
                      in .framed?                       then weakened("(and #{before(change, t, id)} #{conjunction(change.places.map { |place| untouched(place, change.at) { |index| satisfies(t, element_of(state, index, @elements[id]?)) } })})")
                      in .joined?                       then ite(change.joins.map { |guard, joined| {guard, held(joined, t, id)} })
                      end
    end

    # That nothing changed at `place` of an array of the size `size`, or
    # that the block's claim holds of the element there.
    private def untouched(place : Spot, size : String, & : String -> String) : String
      apart = "(not #{place.guard})"
      place.at.try { |index| "(or #{apart} (not (< #{index} #{size})) #{yield index})" } || apart
    end

    private def before(change : Change, t : Template, id : String) : String
      change.from.try { |from| held(from, t, id) } || flag(id)
    end

    # A new unknown that holds when `cond` does.
    private def weakened(cond : String) : String
      after = flag("", shared: false)
      @definitions << "(=> #{cond} #{after})"
      after
    end

    private def satisfies(t : Template, v : Term) : String
      t.of(v) || flag("", shared: false)
    end

    private def flag(id : String, shared : Bool = true) : String
      term = fresh("all", type: NamedType.new(0, 0, "Bool")).text
      share(id, term) if shared && !@trusted.includes?(id)
      term
    end

    # Array `id` after a change of `kind` with `values`, `at` an index.
    private def changed(id : String, kind : Change::Kind, values = [] of Term, at = "") : Nil
      renew(id, Change.new(contents(id), kind, values, at: at))
    end

    # What each template says of `v`, an element of array `id` where
    # `inside` holds.
    private def element_facts(id : String, v : Term, inside : String) : Nil
      templates(id).each do |template|
        template.of(v).try { |text| @facts << "(=> (and #{inside} #{holds(id, template)}) #{text})" }
      end
    end

    # `a.all? { |x| P }` in a clause: whether every element of `a`
    # satisfies `P`.
    private def all_term(id : String, block : Lambda) : Term
      raise Untranslatable.new unless block.params.size == 1
      name = block.params[0].name
      type = @elements[id]?
      held = without_nil(type)
      int = !(held.is_a?(NamedType) && held.name == "Bool")
      saved, typed = @vars[name]?, @types[name]?
      @vars[name] = Term.new(ELEMENT, int, present: optional?(type) ? HELD : nil)
      Smt.integer(held).try { |range| @types[name] = range }
      outer = @sides
      sides = @sides = [] of String
      begin
        text = bool(block(block.body, true) || raise Untranslatable.new)
        text = conjunction(sides + [text]) unless sides.empty?
      ensure
        @sides = outer
        if saved
          @vars[name] = saved
        else
          @vars.delete(name)
        end
        if typed
          @types[name] = typed
        else
          @types.delete(name)
        end
      end
      t = Template.new(template_type(type), text, int)
      @templates << t unless @templates.includes?(t)
      Term.new(holds(id, t), false)
    end

    UNSHARED_CAPS = %w[iso trn val]

    # Whether an array of this type can be changed only through this
    # reference: it is `iso` or `trn`, or it cannot change, `val`.
    private def unshared_cap?(type : TypeNode?) : Bool
      type.is_a?(NamedType) && type.cap.in?(UNSHARED_CAPS)
    end

    # The array fields of `decl` that only its own code, through the field,
    # can change: those `unshared_cap?` says so of, and `ref` ones never
    # read as a value, being only the receiver of a call, an index or
    # `<<`, or assigned a new array.
    private def unshared(decl : TypeDecl) : Set(String)
      @unshared[decl.name] ||= begin
        decls = declarations(decl)
        fields = decls.flat_map(&.fields).select { |field| array?(field.type) }
        fields.select { |field| unshared_cap?(field.type) || kept?(field, decls) }.map(&.name).to_set
      end
    end

    # Whether every use of the `ref` array field is safe, as `unshared`
    # says. The local an inlined copy binds its receiver to, `yN_self`,
    # stands for the field, and its uses must be safe too.
    private def kept?(field : Field, decls : Array(TypeDecl)) : Bool
      type = field.type
      return false if type.is_a?(NamedType) && type.cap && type.cap != "ref"
      init = field.init
      return false if init && !Prover.new_array?(init)
      uses = FieldUses.new(field.name, confining)
      decls.each do |decl|
        decl.methods.each do |method|
          (method.body || next).each { |stmt| Walk.find(stmt) { |e| uses.see(e) } }
        end
      end
      uses.safe? && !read_outside?(field.name)
    end

    # The primitives' methods, as `{type, method}`, that can keep no
    # reference to an array passed to them: they return nothing, an
    # integer, a `Bool` or a `String`, and take only such values, floats
    # and arrays of integers.
    private def confining : Set({String, String})
      @confining ||= @named.values.select(&.kind.==("primitive")).flat_map do |decl|
        decl.methods.select { |method| holds_no_array?(method.ret) && method.params.all? { |param| plain_type?(param.type) } }.map { |method| {decl.name, method.name} }
      end.to_set
    end

    private def holds_no_array?(type : TypeNode?) : Bool
      type.nil? || !Smt.integer(type).nil? || (type.is_a?(NamedType) && type.args.empty? && type.name.in?("Bool", "None", "String"))
    end

    private def plain_type?(type : TypeNode?) : Bool
      return false if type.nil?
      holds_no_array?(type) || (type.is_a?(NamedType) && type.name.in?("Float32", "Float64")) || (array?(type) && !Smt.integer(element_type(type)).nil?)
    end

    # The name of the local an inlined copy binds its receiver to.
    COPY_SELF = /\Ay\d+_self\z/

    # The uses of one field met in a walk, and which of them are safe.
    private class FieldUses
      @safe = Set(UInt64).new
      @uses = [] of Expr
      @locals = [] of Ident
      @aliases = Set(String).new

      def initialize(@name : String, @confining : Set({String, String}))
      end

      # Notes `e`; false, so that a walk goes on.
      def see(e : Expr) : Bool
        case e
        when Call    then call(e)
        when Index   then @safe << e.recv.object_id
        when Binary  then @safe << e.left.object_id if e.op == "<<"
        when Assign  then assigned(e.target, e.value)
        when IVarRef then @uses << e if e.name == @name
        when Ident   then @locals << e
        end
        false
      end

      # The receiver is safe, and so is an argument to a primitive's method
      # that can keep no reference to it.
      private def call(e : Call) : Nil
        recv = e.recv || return
        @safe << recv.object_id
        type = recv.is_a?(TypeRef) ? recv.type : nil
        return unless type.is_a?(NamedType) && @confining.includes?({type.name, e.name})
        e.args.each { |arg| @safe << arg.object_id }
      end

      def safe? : Bool
        all = @uses + @locals.select { |local| @aliases.includes?(local.name) }
        all.all? { |use| @safe.includes?(use.object_id) }
      end

      private def assigned(target : Expr, value : Expr) : Nil
        @safe << target.object_id if target.is_a?(IVarRef) && Prover.new_array?(value)
        return unless target.is_a?(Ident) && value.is_a?(IVarRef) && value.name == @name && target.name.matches?(COPY_SELF)
        @aliases << target.name
        @safe << value.object_id << target.object_id
      end
    end

    # The locals met in a walk of a method's body, and which uses of them
    # let no other reference to their arrays out.
    private class LocalUses
      @safe = Set(UInt64).new
      @assigned = {} of String => Bool
      @aliases = {} of String => String
      @uses = [] of Ident

      def initialize(body : Array(Expr))
        body.last?.try { |last| safe(last) }
        body.each { |stmt| Walk.find(stmt) { |e| see(e) } }
      end

      # The locals that are assigned only new arrays or calls' results and
      # have no other use, and the names an inlined copy has for them.
      def kept : Set(String)
        unsafe = @uses.reject { |use| @safe.includes?(use.object_id) }.map(&.name).to_set
        named = @aliases.keys.group_by { |name| source(name) }
        found = Set(String).new
        @assigned.each do |name, fresh|
          names = [name] + named.fetch(name, [] of String)
          found.concat(names) if fresh && names.none? { |each| unsafe.includes?(each) }
        end
        found
      end

      # Notes `e`; false, so that a walk goes on.
      private def see(e : Expr) : Bool
        case e
        when Call
          e.recv.try { |recv| safe(recv) }
          (e.args + e.named.map(&.value)).each { |arg| safe(arg) }
        when Index   then safe(e.recv)
        when Binary  then safe(e.left) if e.op == "<<"
        when Return  then e.value.try { |value| safe(value) }
        when Consume then safe(e.expr)
        when Recover then e.body.last?.try { |last| safe(last) if (e.cap || "iso").in?(UNSHARED_CAPS) }
        when Assign  then assigned(e.target, e.value)
        when Ident   then @uses << e
        end
        false
      end

      private def safe(e : Expr) : Nil
        @safe << e.object_id
      end

      private def assigned(target : Expr, value : Expr) : Nil
        return unless target.is_a?(Ident)
        safe(target)
        if value.is_a?(Ident) && target.name.matches?(COPY_SELF)
          safe(value)
          @aliases[target.name] = value.name
        else
          @assigned[target.name] = @assigned.fetch(target.name, true) && (Prover.new_array?(value) || value.is_a?(Call))
        end
      end

      # The local that `name` stands for.
      private def source(name : String) : String
        while given = @aliases[name]?
          name = given
        end
        name
      end
    end

    # The locals of `m` whose arrays the walk can follow: each is assigned
    # only new arrays or calls' results, and every use is as the receiver
    # or an argument of a call, an index, the left of `<<`, the method's
    # value, a returned value, a `recover`'s value, or consumed. The local
    # an inlined copy binds its receiver to, `yN_self`, stands for the
    # receiver, and its uses must be the same. A call's argument escapes
    # when the walk says so (`passed`).
    private def kept_locals(m : Method) : Set(String)
      body = m.body || return Set(String).new
      LocalUses.new(body).kept
    end

    # Every declaration of `decl`'s type, the first and each reopening.
    private def declarations(decl : TypeDecl) : Array(TypeDecl)
      @programs.flat_map(&.items).compact_map { |item| item.as?(TypeDecl) }.select { |item| item.name == decl.name }
    end

    # The fields of `decl` that only its constructors assign, which keep
    # their value once the object is made: no other method of the type
    # assigns them, and no code anywhere assigns them as `x.@name`.
    private def fixed(decl : TypeDecl) : Set(String)
      @fixed[decl.name] ||= begin
        written = Set(String).new
        @programs.each do |program|
          program.items.each do |item|
            next unless item.is_a?(TypeDecl)
            own = item.name == decl.name
            item.methods.each do |method|
              next if own && method.self_recv
              (method.body || next).each { |stmt| Walk.find(stmt) { |e| assigned_fields(e, own, written) } }
            end
          end
        end
        declarations(decl).flat_map(&.fields).map(&.name).reject { |name| written.includes?(name) }.to_set
      end
    end

    # The fields of `decl` that nothing assigns and that start as an integer
    # literal, with its value.
    private def defaults(decl : TypeDecl) : Hash(String, BigInt)
      @defaults[decl.name] ||= begin
        written = Set(String).new
        declarations(decl).flat_map(&.methods).select(&.self_recv).each do |method|
          (method.body || next).each { |stmt| Walk.find(stmt) { |e| assigned_fields(e, true, written) } }
        end
        kept = fixed(decl)
        found = {} of String => BigInt
        declarations(decl).flat_map(&.fields).each do |field|
          init = field.init
          found[field.name] = integer(init.text) if init.is_a?(IntLit) && kept.includes?(field.name) && !written.includes?(field.name)
        end
        found
      end
    end

    # The fields a call of the constructor `m` sets, bound to the terms in
    # `scope`: those `fixed` says keep their value, that `m` assigns once,
    # as a statement of its own, from a parameter it never reassigns.
    # `@n = n` in `def self.new(n : USize)` gives `@n` the argument's term.
    private def made_fields(decl : TypeDecl, m : Method, scope : Hash(String, Term)) : Hash(String, Term)
      made = {} of String => Term
      body = m.body || return made
      writes = Hash(String, Int32).new(0)
      body.each do |stmt|
        Walk.find(stmt) do |e|
          if e.is_a?(Assign) || e.is_a?(OpAssign)
            target = e.target
            writes["@#{target.name}"] += 1 if target.is_a?(IVarRef)
            writes[target.name] += 1 if target.is_a?(Ident)
          end
          false
        end
      end
      kept = fixed(decl)
      body.each do |stmt|
        next unless stmt.is_a?(Assign)
        target, source = stmt.target, stmt.value
        next unless target.is_a?(IVarRef) && source.is_a?(Ident)
        next unless kept.includes?(target.name) && writes["@#{target.name}"] == 1 && writes[source.name] == 0
        term = scope[source.name]? || next
        made["@#{target.name}"] = term
      end
      made
    end

    # Adds to `written` the fields an assignment `e` writes: `x.@name`
    # anywhere, and `@name` when `own`, in a method of the type. False, so
    # that a walk goes on.
    private def assigned_fields(e : Expr, own : Bool, written : Set(String)) : Bool
      target = case e
               when Assign   then e.target
               when OpAssign then e.target
               end
      case target
      when FieldRead then written << target.name.lchop('@')
      when IVarRef   then written << target.name if own
      end
      false
    end

    # Whether `x.@name` appears anywhere, reading a field from outside.
    private def read_outside?(name : String) : Bool
      @programs.any? do |program|
        program.items.any? do |item|
          item.is_a?(TypeDecl) && item.methods.any? do |method|
            (method.body || [] of Expr).any? { |stmt| Walk.find(stmt) { |e| e.is_a?(FieldRead) && e.name.lchop('@') == name } }
          end
        end
      end
    end

    # Whether `e` makes a new array: a literal, or a call on `Array(T)`.
    protected def self.new_array?(e : Expr) : Bool
      return true if e.is_a?(ArrayLit)
      return false unless e.is_a?(Call)
      recv = e.recv
      recv.is_a?(TypeRef) && (type = recv.type).is_a?(NamedType) && type.name == "Array"
    end

    # The body of a method on this object that cannot change it and is one
    # expression, such as `def size : USize`, which is read in its place.
    private def getter(name : String, decl : TypeDecl? = @decl) : Expr?
      return if @depth >= 3
      m = decl.try(&.methods.find { |each| each.name == name && !each.self_recv }) || return
      return unless m.params.empty? && m.kind == "def" && m.expects.empty?
      return if mutates?(m) || (decl && @dispatch.overridden?(decl, name))
      body = m.body || return
      body.size == 1 ? body[0] : nil
    end

    private def inline(body : Expr) : Term
      @depth += 1
      value(body)
    ensure
      @depth -= 1
    end

    # A call to a method the prover found: its `expects` are proved, and
    # unless it is a message, its `guarantees` are assumed for the result.
    private def contracted(e : Call, target : {TypeDecl, Method, Bool}, args : Array(Term), named : Hash(String, Term), object : String? = nil) : Term
      decl, m, own = target
      scope = bindings(m, args, named)
      @made[e.object_id] = made_fields(decl, m, scope) if m.self_recv
      if !own && (made = e.recv.try { |recv| @made[recv.object_id]? })
        scope = made.merge(scope)
      end
      terms = args + named.values
      entry = own ? scope.merge(fields(@vars)) : scope
      entry = shared_vars(@vars).merge(scope).merge(state(object)) if object
      if object && @newborns.has_key?(object)
        met(e, target, object, scope)
        return unseen(e, target, terms, scope, scope, nil)
      end
      expects(e, decl, m, own, entry)
      made = (followed(e, target, terms, scope, entry, object) unless @dispatch.overridden?(decl, m.name)) || unseen(e, target, terms, scope, entry, object)
      m.self_recv ? newborn(made, decl, m, scope) : made
    end

    # A call whose body the walk does not follow: what it may change is
    # forgotten, and its promises are assumed.
    private def unseen(e : Call, target : {TypeDecl, Method, Bool}, terms : Array(Term), scope : Hash(String, Term), entry : Hash(String, Term), object : String?) : Term
      decl, m, own = target
      before = Before.new(@vars.dup, @trusted.dup)
      confined = confined?(e, decl, m, terms)
      terms.each { |arg| confined ? forget(arg) : passed(arg, e) } unless confined && reads_only?(m)
      havoc if !e.post && changes_self?(e, @reach.types(decl, m, mutates?(m))) && (!own || mutates?(m))
      made = m.self_recv && !e.post ? unseen_new(decl) : nil
      result = made ? object_term(made) : returned(e, decl, m)
      return result if e.post
      id = after_unseen(object, decl, m, e) || made
      reframe(target, id, before, scope, entry, result)
      after = after_call(scope, result, own, id)
      kept = (own || !id.nil?) && maintained?(m)
      in_scope(after, entry, decl) { decl.maintains.each { |clause| assume(clause) } } if kept
      trust(decl, m, kept && !decl.maintains.empty?)
      partial(e)
      in_scope(after, entry, decl) { m.guarantees.each { |clause| assume(clause) } }
      result
    end

    # Names the methods whose promises a call of `m` has just assumed: its
    # `guarantees`, and the type's rule when `ruled`.
    private def trust(decl : TypeDecl, m : Method, ruled : Bool) : Nil
      if @dispatch.open?(decl)
        @assumed.concat(@dispatch.keepers(decl, m)) unless m.guarantees.empty?
      elsif ruled || !m.guarantees.empty?
        @assumed << "#{decl.name}.#{m.name}"
      end
    end

    # What the clauses of a method see once a call of it has returned.
    private def after_call(scope : Hash(String, Term), result : Term, own : Bool, id : String?) : Hash(String, Term)
      after = scope.merge({"result" => result})
      return after.merge(fields(@vars)) if own
      id ? after.merge(state(id)) : after
    end

    # A call's result: a new array of unknown size and contents when `m`
    # returns an array, shared unless its type is `iso`, `trn` or `val`;
    # else a value within the return type.
    private def returned(e : Call, decl : TypeDecl, m : Method) : Term
      return fresh("value", Smt.integer(m.ret), m.ret) unless array?(m.ret)
      size = fresh_size.text
      term = new_array(element_type(m.ret), size)
      id = term.array.as(String)
      if unshared_cap?(m.ret)
        @trusted << id
      elsif decl.kind == "primitive" && arguments(e).all? { |arg| plain?(arg) }
        @trusted << id
        @kept_ids << id
      else
        share(id, size)
      end
      term
    end

    # Whether a call on a primitive can keep no reference to the arrays
    # passed to it: the others are plain values or arrays of integers, and
    # it returns nothing that could hold one: nothing, an integer, a `Bool`
    # or a `String`.
    private def confined?(e : Call, decl : TypeDecl, m : Method, terms : Array(Term)) : Bool
      return false unless decl.kind == "primitive"
      ret = m.ret
      return false unless ret.nil? || Smt.integer(ret) || (ret.is_a?(NamedType) && ret.name.in?("Bool", "None", "String"))
      arguments(e).zip(terms).all? do |arg, term|
        plain?(arg) || !!term.array.try { |id| Smt.integer(@elements[id]?) }
      end
    end

    # Whether `m` takes each array as `box` or `val`, so that a call to it
    # cannot write any array it is given.
    private def reads_only?(m : Method) : Bool
      m.params.all? { |param| !array?(param.type) || param.type.as(NamedType).cap.in?("box", "val") }
    end

    private def arguments(e : Call) : Array(Expr)
      e.args + e.named.map(&.value)
    end

    # A bare name that is no variable: a call on `self` when the type has a
    # method of that name.
    private def bare_call(e : Ident) : Term
      if body = getter(e.name)
        return inline(body)
      end
      return unknown(e) if @clause || @decl.try { |decl| !@dispatch.method?(decl, e.name) }
      made = @bare_calls[e.object_id] ||= Call.new(e.line, e.col, nil, e.name, [] of Expr, [] of NamedArg, nil, false, e.line, e.col)
      call(made)
    end

    # The type and method a call reaches, and whether it is on the object
    # being proved, when the prover can tell: a call on `self`, on a named
    # type (a primitive's own methods among them), or on a receiver whose
    # type a round reported.
    private def callee(e : Call, object : String? = nil) : {TypeDecl, Method, Bool}?
      recv = e.recv
      decl = case recv
             when Nil, SelfRef then @decl
             when TypeRef      then (type = recv.type).is_a?(NamedType) ? @named[type.name]? : nil
             else                   object ? @objects[object] : receiver_decl(e)
             end
      decl || return
      static = recv.is_a?(TypeRef)
      m = decl.methods.find { |each| each.name == e.name && each.self_recv == static }
      m ||= decl.methods.find { |each| each.name == e.name && !each.self_recv } if static && decl.kind == "primitive"
      m || return
      {decl, m, !static && (recv.nil? || recv.is_a?(SelfRef))}
    end

    # The types a call's receiver may have: more than one for a union.
    private def receiver_decls(e : Call) : Array(TypeDecl)
      case recv = e.recv
      when Nil, SelfRef then [@decl].compact
      when TypeRef      then [(type = recv.type).is_a?(NamedType) ? @named[type.name]? : nil].compact
      else
        printed = @receivers[{@path, e.name_line, e.name_col}]? || return [] of TypeDecl
        while printed.includes?('[')
          printed = printed.gsub(/\[[^\[\]]*\]/, "")
        end
        printed.split("->").last.scan(/\b[A-Z]\w*/).compact_map { |name| @named[name[0]]? }.uniq!
      end
    end

    private def receiver_decl(e : Call) : TypeDecl?
      printed = @receivers[{@path, e.name_line, e.name_col}]? || return
      name = printed.split("->").last.split(/[\[ ]/).first
      @named[name]?
    end

    # The callee's parameters, bound to the arguments' terms.
    private def bindings(m : Method, args : Array(Term), named : Hash(String, Term)) : Hash(String, Term)
      bound = {} of String => Term
      m.params.each_with_index do |param, i|
        arg = named[param.name]? || args[i]?
        bound[param.name] = held_as(arg, param.type) if arg
      end
      bound
    end

    private def fields(vars : Hash(String, Term)) : Hash(String, Term)
      vars.select { |name, _| name.starts_with?('@') || name.starts_with?('#') || name.starts_with?('%') }
    end

    # The callee's `expects` must hold at the call, and so must the type's
    # `maintains` when the callee is on this object (see `established`).
    private def expects(e : Call, decl : TypeDecl, m : Method, own : Bool, scope : Hash(String, Term)) : Nil
      label = "#{decl.name}.#{m.name}"
      clauses = m.expects.map { |clause| {clause, "expects #{clause.text} of #{label}"} }
      established(e, decl, m, label, scope) if own && !e.post && !@silent && !m.self_recv
      clauses.each do |clause, what|
        in_scope(scope, scope, decl) { obligation(e, what, claimed(clause)) }
        @facts.pop if @dispatch.open?(decl)
      rescue ex : Untranslatable
        why = !own && reads_state?(clause, m) ? "it reads the object's state, which the prover does not know here#{lost_at(e)}" : reason(ex)
        uncovered(e, "#{what}: #{why}")
      end
    end

    # The type's `maintains` must hold before a call of `m` on this object,
    # as `m` takes it for granted. A helper need not (see `results`).
    private def established(e : Call, decl : TypeDecl, m : Method, label : String, scope : Hash(String, Term)) : Nil
      return if decl.maintains.empty? || @unruled.includes?(label)
      saved, @promising = @promising, true
      @callers[label] << @label
      helper = maintained?(m) ? nil : label
      decl.maintains.each do |clause|
        what = "maintains #{clause.text} before #{label}"
        begin
          in_scope(scope, scope, decl) { obligation(e, what, claimed(clause)) }
        rescue ex : Untranslatable
          uncovered(e, "#{what}: #{reason(ex)}")
        end
        @obligations[-1] = @obligations[-1].copy_with(before: helper, checked: false)
      end
    ensure
      @promising = saved || false
    end

    # A call on another object that may call back into this one finds its
    # `maintains` holding, as every method that it can call relies on it.
    private def exposed(e : Call, target : {TypeDecl, Method, Bool}?) : Nil
      decl = @decl
      return if decl.nil? || decl.maintains.empty? || @silent || e.post || e.recv.nil? || e.recv.is_a?(SelfRef)
      return unless changes_self?(e, target.try { |type, method, _| @reach.types(type, method, mutates?(method)) })
      @promising = true
      decl.maintains.each do |clause|
        prove_clause(clause, "maintains #{clause.text} before `#{e.name}`, which may call back into this `#{decl.name}`", "", e, checked: false)
      end
      @assumed << @label
    ensure
      @promising = false
    end

    # The `expects` of the methods that the call may run besides the one that
    # `callee` finds. Nothing is assumed of them after it, as another may run.
    private def others_expect(e : Call, args : Array(Term), named : Hash(String, Term)) : Nil
      return if @silent
      decls = receiver_decls(e)
      targets = decls.flat_map { |decl| @dispatch.targets(decl, e.name) }
      if decls.size > 1
        decls.each { |decl| decl.methods.each { |each| targets << Dispatch::Target.new(decl, each, nil) if each.name == e.name && !each.self_recv } }
      end
      targets.uniq!(&.method.object_id).each do |target|
        scope = bindings(target.method, args, named)
        hidden = target.through.try { |name| "it can fail, if this `#{name}` is a `#{target.decl.name}`" }
        next if hidden && accepted?(target, decls, e.name)
        target.method.expects.each { |clause| other_expects(e, target, clause, scope, hidden) }
      end
    end

    # Whether what `target` expects is proved where it is written, against
    # what the trait or interface of the call states.
    private def accepted?(target : Dispatch::Target, decls : Array(TypeDecl), name : String) : Bool
      return false unless @root.any? { |i| @programs[i].items.any?(&.same?(target.decl)) }
      decls.all? { |decl| @dispatch.declared(decl, name).try { |declared| !declared.expects.empty? } }
    end

    private def other_expects(e : Call, target : Dispatch::Target, clause : Clause, scope : Hash(String, Term), hidden : String?) : Nil
      what = "expects #{clause.text} of #{target.decl.name}.#{target.method.name}"
      claim = nil
      in_scope(scope, scope, target.decl) { claim = claimed(clause) }
      return unless claim
      obligation(e, what, claim)
      @facts.pop
      @obligations[-1] = @obligations[-1].copy_with(through: hidden) if hidden
    rescue ex : Untranslatable
      why = reads_state?(clause, target.method) ? "it reads the object's state, which the prover does not know here" : reason(ex)
      uncovered(e, "#{what}: #{why}")
    end

    # Whether `clause` of `m` reads a field, or calls a method, of its object.
    private def reads_state?(clause : Clause, m : Method) : Bool
      params = m.params.map(&.name)
      found = false
      Walk.find(clause.cond) do |e|
        found ||= case e
                  when IVarRef, SelfRef then true
                  when Ident            then !params.includes?(e.name)
                  when Call             then e.recv.nil?
                  else                       false
                  end
      end
      found
    end

    # Runs the block with `vars` as the names in scope, `entry` as what
    # `old` reads, and `decl` as the type whose methods are read. The
    # sizes and contents of arrays stay known.
    private def in_scope(vars : Hash(String, Term), entry : Hash(String, Term), decl : TypeDecl, &) : Nil
      saved = {@vars, @entry, @decl, @apart}
      @vars, @entry, @decl, @apart = shared_vars(@vars).merge(vars), entry, decl, true
      begin
        yield
      ensure
        @vars, @entry, @decl, @apart = saved
      end
    end

    # Objects. A new object of a class is followed while every reference to
    # it is one the walk knows: locals, and `self` in its own methods. Its
    # variable `$k` is present while it is, and `$k@f` holds its field `@f`;
    # while one of its methods is walked in place, `@f` does. A use the walk
    # cannot follow loses it (`lose`), as another reference may change it
    # from then on.

    MAX_WALKS = 200
    MAX_DEPTH =   4

    # The followed object that `term` is, if any.
    private def tracked(term : Term) : String?
      term.object.try { |id| id if @vars.has_key?(id) }
    end

    # Whether the object whose method is being walked is followed, so that
    # only its own methods can change it.
    private def alone? : Bool
      !!@self_object.try { |id| @vars.has_key?(id) }
    end

    private def self_term : Term?
      @self_object.try { |id| Term.new(fresh("self").text, true, object: id) if @vars.has_key?(id) }
    end

    private def class_type?(decl : TypeDecl?) : Bool
      !decl.nil? && decl.kind == "class" && !Rules.inline_only?(decl) && declarations(decl).size == 1
    end

    # The variables that no method's scope hides: arrays and objects.
    private def shared_vars(vars : Hash(String, Term)) : Hash(String, Term)
      vars.select { |name, _| name.starts_with?('#') || name.starts_with?('%') || name.starts_with?('$') }
    end

    # The fields of object `id`, as its methods name them.
    private def state(id : String) : Hash(String, Term)
      prefix = "#{id}@"
      own = @self_object == id
      @vars.compact_map do |name, term|
        next own && name.starts_with?('@') ? {name, term} : nil unless name.starts_with?(prefix)
        {name.lchop(id), term} unless own
      end.to_h
    end

    # Stops following object `id`, which `at` used in a way the walk cannot
    # follow. What it holds may change from now on.
    private def lose(id : String, at : Expr? = nil) : Nil
      return unless @vars.has_key?(id)
      if at && !@silent
        names = @vars.compact_map { |name, term| name if term.object == id }
        @lost[id] = {names.first? || "it", at.line}
      end
      drop_arrays(@vars, state(id))
      @vars.delete(id)
      @vars.reject! { |name, _| name.starts_with?("#{id}@") }
    end

    # Forgets the sizes and contents of the arrays that `fields` hold, but
    # for those in `known`, which others hold too.
    private def drop_arrays(vars : Hash(String, Term), fields : Hash(String, Term), known : Hash(String, Term)? = nil) : Nil
      fields.each_value do |term|
        array = term.array || next
        @trusted.delete(array)
        next if known.try(&.has_key?(array))
        vars.delete(array)
        vars.delete("%#{array}")
      end
    end

    # Why the prover no longer knows the state of the call's receiver.
    private def lost_at(e : Call) : String
      recv = e.recv
      id = recv.is_a?(Ident) ? @vars[recv.name]?.try(&.object) : nil
      name, line = id.try { |object| @lost[object]? } || return ""
      ": it lost track of `#{name}` on line #{line}, where something else may have kept it"
    end

    # Where branches give a name, or a value, different objects, none of
    # them is followed after the join.
    private def split_objects(arms : Array(Arm)) : Nil
      names = arms.flat_map(&.vars.keys).to_set
      mixed = names.compact_map { |name| arms.map { |a| a.vars[name]?.try(&.object) }.to_set }
      mixed << arms.map(&.value.try(&.object)).to_set
      gone = mixed.select { |ids| ids.size > 1 }.flat_map(&.to_a).compact.to_set
      return if gone.empty?
      arms.each do |a|
        saved, @vars = @vars, a.vars
        gone.each { |id| lose(id) }
        @vars = saved
      end
    end

    # `self`, or a field read from outside, where the object is followed.
    private def held(e : Expr) : Term?
      case e
      when SelfRef   then self_term
      when FieldRead then field_of(e) || part_of(e)
      end
    end

    # `t._1`, which a round makes of `t[0]` for a tuple.
    private def part_of(e : FieldRead) : Term?
      place = e.name[/\A_(\d+)\z/, 1]?.try(&.to_i) || return
      found = value(e.recv).parts.try(&.[place - 1]?)
      raise Untranslatable.new if @clause && found.nil?
      found || fresh("value")
    end

    # `x.@name` on a followed object.
    private def field_of(e : FieldRead) : Term?
      recv = e.recv
      id = recv.is_a?(Ident) ? @vars[recv.name]?.try { |found| tracked(found) } : nil
      id.try { |object| state(object)["@#{e.name.lchop('@')}"]? }
    end

    # In a clause, a getter of a followed object, read in place.
    private def object_read(e : Call, recv : Expr) : Term?
      return unless recv.is_a?(Ident) && e.args.empty? && e.named.empty?
      id = @vars[recv.name]?.try { |found| tracked(found) } || return
      decl = @objects[id]
      body = getter(e.name, decl) || return
      found = nil
      scope = state(id)
      in_scope(scope, scope, decl) { found = inline(body) }
      found
    end

    # `Foo.new` where `Foo` declares no constructor: an object whose fields
    # have their defaults.
    private def default_object(e : Call) : Term?
      type = e.recv.as?(TypeRef).try(&.type)
      decl = type.is_a?(NamedType) ? @named[type.name]? : nil
      return if decl.nil? || e.name != "new" || e.post
      return newborn(fresh("value"), decl, nil, {} of String => Term) if decl.kind == "actor" && decl.methods.none?(&.self_recv)
      return if !class_type?(decl) || !Rules.implicit_constructor?(decl)
      id = new_object(decl)
      in_place_of(decl, nil, id, false, {} of String => Term, true) || return
      object_term(id)
    end

    private def new_object(decl : TypeDecl) : String
      id = "$" + symbol("object")
      @objects[id] = decl
      @vars[id] = Term.new("true", false)
      id
    end

    private def object_term(id : String) : Term
      decl = @objects[id]
      made = Term.new(fresh("object").text, true, object: id, present: "true", kind: (decl.name if decl.tparams.empty?))
      lasting(decl, made, state(id))
      made
    end

    # A new object whose constructor the walk could not follow, with
    # unknown fields; nil when its methods may hand it to others.
    private def unseen_new(decl : TypeDecl) : String?
      return if !class_type?(decl) || leaks?(decl)
      id = new_object(decl)
      forget_fields(id)
      id
    end

    # Whether the object `object`, after a call of `m` whose body the walk
    # could not follow, is still followed: with unknown fields when `m`
    # may change them, and not when its methods may hand it to others.
    private def after_unseen(object : String?, decl : TypeDecl, m : Method, e : Call) : String?
      id = object || return
      return id if quiet?(m)
      return lose(id, e) if leaks?(decl)
      forget_fields(id)
      id
    end

    # Whether a call of `m` leaves its object as it was, and gives nothing
    # through which it could be changed.
    private def quiet?(m : Method) : Bool
      m.kind == "def" && !mutates?(m) && holds_no_array?(m.ret)
    end

    # Whether some method of `decl` uses `self` other than to call or read
    # it, so that another reference to the object may come to exist.
    private def leaks?(decl : TypeDecl) : Bool
      known = @leaky[decl.name]?
      return known unless known.nil?
      safe = Set(UInt64).new
      @leaky[decl.name] = decl.methods.any? do |method|
        (method.body || [] of Expr).any? do |stmt|
          Walk.find(stmt) do |e|
            case e
            when Call
              e.recv.try { |recv| safe << recv.object_id }
              block = e.block
              !block.nil? && !Rules::LOOP_METHODS.includes?(e.name) && !Contracts.endless?(e)
            when FieldRead
              safe << e.recv.object_id
              false
            when Lambda  then true
            when SelfRef then !safe.includes?(e.object_id)
            else              false
            end
          end
        end
      end
    end

    # Gives the fields of object `id` that its methods may change unknown
    # values. An array only those methods can reach is a new one.
    private def forget_fields(id : String) : Nil
      decl = @objects[id]
      kept, own = fixed(decl), unshared(decl)
      decl.fields.each do |field|
        key = "#{id}@#{field.name}"
        type = field.type
        if array?(type)
          old = @vars.delete(key)
          drop_arrays(@vars, {key => old}) if old
          @vars[key] = unknown_array(type) if own.includes?(field.name)
        elsif !kept.includes?(field.name) || !@vars.has_key?(key)
          @vars[key] = fresh("@#{field.name}", Smt.integer(type), type)
        end
      end
    end

    private def unknown_array(type : TypeNode?) : Term
      term = new_array(element_type(type), fresh_size.text)
      term.array.try { |id| @trusted << id }
      term
    end

    # What a loop's body may do to each followed object: nothing, when it
    # only calls quiet methods; change its fields, when it calls others,
    # which keep its `maintains` if it holds now; else lose it.
    private def forget_objects(body : Array(Expr), skip : Set(UInt64)?) : Nil
      calls = {} of String => Array(Method?)
      safe = Set(UInt64).new
      gone = {} of String => Expr
      body.each do |stmt|
        Walk.find(stmt) do |e|
          next false if skip.try(&.includes?(e.object_id))
          case e
          when Call
            recv = e.recv
            safe << recv.object_id if recv
            id = recv.is_a?(Ident) ? @vars[recv.name]?.try { |found| tracked(found) } : nil
            (calls[id] ||= [] of Method?) << @objects[id].methods.find { |each| each.name == e.name && !each.self_recv } if id
          when FieldRead then safe << e.recv.object_id
          when Ident     then @vars[e.name]?.try { |found| tracked(found) }.try { |id| gone[id] = e unless safe.includes?(e.object_id) }
          when SelfRef   then @self_object.try { |id| gone[id] = e unless safe.includes?(e.object_id) }
          end
          false
        end
      end
      gone.each { |id, use| lose(id, use) }
      calls.each { |id, methods| after_passes(id, methods, body.first) if @vars.has_key?(id) }
    end

    private def after_passes(id : String, methods : Array(Method?), at : Expr) : Nil
      known = methods.compact
      decl = @objects[id]
      return if known.size == methods.size && decl.kind != "actor" && known.all? { |each| quiet?(each) }
      return lose(id, at) if known.size < methods.size || decl.kind == "actor" || leaks?(decl)
      held = known.all? { |each| quiet?(each) || maintained?(each) } ? invariant(id, decl) : nil
      forget_fields(id)
      return unless held && (holds = invariant(id, decl))
      @facts << "(=> #{held} #{holds})"
      @assumed.concat(maintainers(decl))
    end

    # The `maintains` of object `id`, as a term, when it has any that the
    # prover can model.
    private def invariant(id : String, decl : TypeDecl) : String?
      return if decl.maintains.empty?
      scope = state(id)
      terms = [] of String
      in_scope(scope, scope, decl) { terms = decl.maintains.map { |clause| claimed(clause, lenient: true) } }
      conjunction(terms)
    rescue Untranslatable
    end

    # A call that the walk follows into the callee's body: a constructor of
    # a class, a method of a followed object, or one, on `self` or on a
    # primitive, that is given such an object or returns one. Its checks
    # are taken as passed, since the program would have stopped, and its
    # `guarantees` are assumed. nil when the walk cannot follow it.
    private def followed(e : Call, target : {TypeDecl, Method, Bool}, terms : Array(Term), scope : Hash(String, Term), entry : Hash(String, Term), object : String?) : Term?
      decl, m, own = target
      return if e.post
      makes = m.self_recv && class_type?(decl)
      object ||= @self_object if own && alone?
      return unless makes || object || helper?(decl, m, own, terms)
      return if hands_itself?(e, terms, object)
      id = makes ? new_object(decl) : object
      result = in_place_of(decl, m, id, own, scope, makes) || return
      result = object_term(id) if makes && id
      unless m.guarantees.empty?
        in_scope(after_call(scope, result, own, id), entry, decl) { m.guarantees.each { |clause| assume(clause) } }
        @assumed << "#{decl.name}.#{m.name}"
      end
      result
    end

    # Whether a call, on `self` or on a primitive, is given a followed
    # object or may return a new one.
    private def helper?(decl : TypeDecl, m : Method, own : Bool, terms : Array(Term)) : Bool
      return false unless own || decl.kind == "primitive"
      returns_object?(m) || terms.any? { |arg| tracked(arg) }
    end

    # Whether the call gives an object to one of its own methods, or gives
    # away the object whose method is being walked. Either is then lost.
    private def hands_itself?(e : Call, terms : Array(Term), object : String?) : Bool
      shared = terms.compact_map(&.object).select { |id| id == object || id == @self_object }
      shared.each { |id| lose(id, e) }
      !shared.empty?
    end

    private def returns_object?(m : Method) : Bool
      type = m.ret
      type.is_a?(NamedType) && class_type?(@named[type.name]?)
    end

    # What the walk of a method knows of the method itself, which a call
    # walked in place sets aside.
    private record Place, decl : TypeDecl?, method : Method?, types : Hash(String, String), raises : Array(Arm)?, loops : Array(LoopFrame), own : Set(String), kept : Set(String), path : String, file : String, opaque : String?, returns : Array(Arm)?, silent : Bool, self_object : String?, entry : Hash(String, Term), inputs : Hash(String, String), foreign : Bool

    # What the walk knows, to go back to when a call cannot be walked.
    private record Known, vars : Hash(String, Term), facts : Array(String), assumed : Set(String), sizes : Array(String), trusted : Set(String), kept_ids : Set(String), shared : Hash(String, Array(String))

    # Walks the body of `m`, or with no `m` only the defaults of `decl`'s
    # fields, as a call with the parameters in `scope` runs it: on the
    # object `id`, on this object when `own`, or, when `makes`, on `id` as
    # a new object. Its value; nil, with nothing changed, when the body
    # holds something the walk cannot model.
    private def in_place_of(decl : TypeDecl, m : Method?, id : String?, own : Bool, scope : Hash(String, Term), makes : Bool) : Term?
      return unless walkable?(m)
      @walks += 1
      before = known
      vars = before.vars
      place = Place.new(@decl, @method, @types, @raises, @loops, @own, @kept, @path, @file, @opaque, @returns, @silent, @self_object, @entry, @inputs.dup, @foreign)
      raises = place.raises ? [] of Arm : nil
      result = nil
      begin
        @walking << (m ? m.object_id : 0_u64)
        enter(decl, m, id, starting(vars, id, own, makes).merge(scope), raises)
        new_fields(decl) if makes
        result = m ? joined_returns(m) : fresh("value")
      rescue PathEnd
      rescue Uncovered | Untranslatable
        go_back(before)
        return
      ensure
        @walking.pop
        foreign = @foreign
        go_back(place)
      end
      raises.try &.each { |a| place.raises.try &.<<(Arm.new(outward(a.vars, vars, id, own), a.facts, nil, a.assumed)) }
      raise PathEnd.new unless result
      @vars = outward(@vars, vars, id, own)
      havoc if foreign && !alone? && @decl.try(&.kind) != "actor"
      result
    end

    private def walkable?(m : Method?) : Bool
      return false if @walking.size >= MAX_DEPTH || @walks >= MAX_WALKS
      m.nil? || !(m.body.nil? || m.block || @walking.includes?(m.object_id))
    end

    # The variables a method starts with, besides its parameters.
    private def starting(vars : Hash(String, Term), id : String?, own : Bool, makes : Bool) : Hash(String, Term)
      start = shared_vars(vars)
      start.reject! { |name, _| name.starts_with?("#{id}@") } if id
      return start.merge!(fields(vars)) if own
      id && !makes ? start.merge!(state(id)) : start
    end

    private def known : Known
      Known.new(@vars, @facts.dup, @assumed.dup, @sizes.dup, @trusted.dup, @kept_ids.dup, @shared.transform_values(&.dup))
    end

    private def go_back(before : Known) : Nil
      @vars, @facts, @assumed = before.vars, before.facts, before.assumed
      @sizes, @trusted, @kept_ids, @shared = before.sizes, before.trusted, before.kept_ids, before.shared
    end

    private def enter(decl : TypeDecl, m : Method?, id : String?, vars : Hash(String, Term), raises : Array(Arm)?) : Nil
      @decl, @method, @self_object, @vars = decl, m, id, vars
      @types = @types.select { |name, _| name.starts_with?('#') }
      @raises, @returns, @loops, @opaque = raises, [] of Arm, [] of LoopFrame, nil
      @own, @kept = unshared(decl), (m ? kept_locals(m) : Set(String).new)
      @silent, @foreign = true, false
      @homes[decl.object_id]?.try { |path| @path, @file = path, File.basename(path) }
      type_fields(decl)
      return unless m
      m.params.each do |param|
        int = Smt.integer(param.type)
        @types[param.name] = int if int
        default = param.default
        given = @vars[param.name]?
        given = default ? value(default) : fresh(param.name, int, param.type) unless given
        @facts << Smt.in_range(given.text, int) if int && given.int && !given.optional?
        @vars[param.name] = held_as(given, param.type)
      end
    end

    private def go_back(place : Place) : Nil
      sizes = @types.select { |name, _| name.starts_with?('#') }
      @decl, @method, @types, @raises, @loops = place.decl, place.method, place.types.merge(sizes), place.raises, place.loops
      @own, @kept, @path, @file, @opaque = place.own, place.kept, place.path, place.file, place.opaque
      @returns, @silent, @self_object, @entry, @inputs = place.returns, place.silent, place.self_object, place.entry, place.inputs
      @foreign ||= place.foreign
    end

    # Records the type of each integer field of `decl`.
    private def type_fields(decl : TypeDecl) : Nil
      decl.fields.each { |field| Smt.integer(field.type).try { |int| @types["@#{field.name}"] = int } }
    end

    # The fields of a new object of `decl`, before its constructor's body.
    private def new_fields(decl : TypeDecl) : Nil
      own = unshared(decl)
      decl.fields.each do |field|
        init = field.init
        v = init ? value(init) : fresh("@#{field.name}", Smt.integer(field.type), field.type)
        v.array.try { |array| @trusted << array } if own.includes?(field.name)
        @vars["@#{field.name}"] = held_as(v.copy_with(object: nil), field.type)
      end
    end

    # The value of `m`'s body, joined from its end and each `return`.
    private def joined_returns(m : Method) : Term
      body = m.body || return fresh("value")
      base = @facts.size
      normal = arm("true") { block(body, !m.ret.nil?) }
      ends = [normal].concat(@returns || [] of Arm).compact
      raise PathEnd.new if ends.empty?
      result = if ends.size == 1
                 only = ends[0]
                 @facts.concat(normal ? only.facts : only.facts[base..])
                 @vars, @assumed = only.vars, only.assumed
                 only.value || fresh("value")
               else
                 exit = fresh("exit", "USize").text
                 merge_all(ends.map_with_index { |a, i| {"(= #{exit} #{i})", Arm.new(a.vars, normal && i == 0 ? a.facts : a.facts[base..], a.value, a.assumed).as(Arm?)} })
               end
      Smt.integer(m.ret).try { |int| @facts << Smt.in_range(result.text, int) if result.int }
      result = result.copy_with(present: "true") if result.present.nil? && never_nil?(m.ret)
      held_as(result, m.ret)
    end

    # The caller's variables after a call walked in place left `after`:
    # its own as they were in `before`, arrays and objects as they are now,
    # and the fields of the object the call was on.
    private def outward(after : Hash(String, Term), before : Hash(String, Term), id : String?, own : Bool) : Hash(String, Term)
      shared = shared_vars(after)
      kept = before.reject { |name, _| name.starts_with?('#') || name.starts_with?('%') || name.starts_with?('$') }.merge(shared)
      fields = after.select { |name, _| name.starts_with?('@') }
      if own
        kept.merge!(fields)
      elsif id && after.has_key?(id)
        fields.each { |name, term| kept["#{id}#{name}"] = term }
      else
        drop_arrays(kept, fields, before)
      end
      kept
    end

    PONY_CONVERSIONS = Audit::CONVERSIONS

    # `x.to_u8` and the like: an obligation that the value fits the target.
    private def conversion(e : Call, recv : Expr, from : TypeNode) : Term
      v = value(recv)
      target = Rules::CONVERSIONS[e.name]
      return fresh("value") unless Smt::RANGES.has_key?(target)
      unless Smt.integer(from)
        uncovered(e, "a conversion from a float", Drops.op(e, e.name))
        return fresh("value", target)
      end
      Smt.integer(from).try { |int| @facts << Smt.in_range(v.text, int) if v.int && unbounded?(v) }
      obligation(e, "overflow", Smt.in_range(int(v), target), Drops.op(e, e.name))
      v.copy_with(present: "true")
    end

    # `x.to_u8` in a clause, which is `x`, and `x.u8`, which is `x` wrapped,
    # for an integer `x`. No other call can be read there.
    private def clause_conversion(e : Call, recv : Expr?) : Term
      raise Untranslatable.new if recv.nil? || !@clause_types.has_key?(e.object_id)
      if target = PONY_TARGETS[e.name]?
        return wrapped(value(recv), target)
      end
      target = Rules::CONVERSIONS[e.name]
      raise Untranslatable.new unless Smt::RANGES.has_key?(target)
      v = value(recv)
      @sides.try(&.<<(Smt.in_range(int(v), target)))
      v
    end

    # Whether evaluating `e` may change a field of the object whose method
    # is being proved. An actor's fields change only through its own
    # methods; a class's, through any object that holds it.
    private def changes_self?(e : Expr, reached : Set(String)? = nil) : Bool
      recv = case e
             when Call  then e.recv
             when Index then e.recv
             else            return true
             end
      return true if recv.nil? || recv.is_a?(SelfRef)
      return false if e.is_a?(Call) && e.name == "nil?" && e.args.empty?
      return false if e.is_a?(Call) && (recv.is_a?(TypeRef) ? hands_values?(e) : on_value?(e))
      reached ||= reached_by(e, recv) unless e.is_a?(Call) && e.block
      changed_through?(reached)
    end

    # Whether code run on another object, which reaches the types `reached`,
    # or any when nil, may change a field of this one; forgets the arrays
    # that it may change.
    private def changed_through?(reached : Set(String)?) : Bool
      @foreign = true
      apart = @decl.try(&.kind) == "actor" || alone? || (reached && !reached.includes?(@decl.try(&.name)))
      stray(reached) if apart
      !apart
    end

    # The declared type of the field `e` reads, or that `e` stands for in
    # an inlined copy, whose receiver is the local `yN_self`.
    private def field_type(e : Expr) : TypeNode?
      decl = @decl || return
      name = case e
             when IVarRef then e.name
             when Ident   then receivers(decl)[e.name]?
             end
      declarations(decl).flat_map(&.fields).find { |field| field.name == name }.try(&.type) if name
    end

    # The field each local `yN_self` in `decl` stands for.
    private def receivers(decl : TypeDecl) : Hash(String, String?)
      @copies[decl.name] ||= begin
        copies = {} of String => String?
        declarations(decl).flat_map(&.methods).each do |method|
          (method.body || next).each do |stmt|
            Walk.find(stmt) do |e|
              if e.is_a?(Assign) && (target = e.target).is_a?(Ident) && target.name.matches?(COPY_SELF)
                field = (value = e.value).is_a?(IVarRef) ? value.name : nil
                copies[target.name] = copies.fetch(target.name, field) == field ? field : nil
              end
              false
            end
          end
        end
        copies
      end
    end

    # Whether a call on a type's name gives its method no object: only plain
    # values, strings, and arrays, which `passed` follows. An object may
    # lead back to this one.
    private def hands_values?(e : Call) : Bool
      params = callee(e).try(&.[1].params) || [] of Param
      typed = e.args.map_with_index { |arg, i| {arg, params[i]?} }
      typed.concat(e.named.map { |arg| {arg.value, params.find { |param| param.name == arg.name }} })
      typed.all? do |arg, param|
        plain?(arg) || arg.is_a?(StrLit) || !array_value(arg).nil? || (!param.nil? && @reach.harmless?(param.type))
      end
    end

    PLAIN_ARRAY = /\AArray\[(?:[IUF]\d+|[IU]Long|[IU]Size|Bool|String)(?: val)?\] \w+\z/

    # Whether `e` copies an array of plain values, reads a tuple's part, or calls a method of a number, a
    # `Bool` or, given nothing but strings and plain values, a `String`:
    # none holds a reference to change anything through.
    private def on_value?(e : Call) : Bool
      return true if e.name.matches?(/\A_\d+\z/) && @named.each_value.none?(&.methods.any? { |method| method.name == e.name })
      printed = @receivers[{@path, e.name_line, e.name_col}]? || return false
      return true if printed.matches?(/\A(?:[IUF]\d+|[IU]Long|[IU]Size|Bool)(?: val)?\z/)
      return true if (e.name == "clone" && e.args.empty? || reads?(e)) && printed.matches?(PLAIN_ARRAY)
      printed == "String val" && e.block.nil? && arguments(e).all? { |arg| arg.is_a?(StrLit) || !string_value(arg).nil? || plain?(arg) || converted?(arg) }
    end

    # Whether `e` converts a plain value to another integer type.
    private def converted?(e : Expr) : Bool
      return false unless e.is_a?(Call) && (recv = e.recv) && e.args.empty? && e.named.empty? && e.block.nil?
      (Rules::CONVERSIONS.has_key?(e.name) || PONY_CONVERSIONS.includes?(e.name)) && (plain?(recv) || converted?(recv))
    end

    # What evaluating `e` on a `Hash` or `Set` field may change: nothing when
    # it stores a value, `h[k] = v`; nil on any other receiver.
    private def reached_by(e : Expr, recv : Expr) : Set(String)?
      found = @reach.collection(field_type(recv))
      found && e.is_a?(Index) ? Set(String).new : found
    end

    # Forgets the arrays another object may hold, once it has run code
    # that reaches the types `reached`, or any type when nil. An array of
    # objects may be any array that was reached.
    private def stray(reached : Set(String)?) : Nil
      return if reached.try(&.empty?)
      @vars.keys.select(&.starts_with?('#')).each do |id|
        next if @trusted.includes?(id) || @params.includes?(id)
        type = Reach.array(@elements[id]?)
        resize(id) if reached.nil? || (type ? reached.includes?(type) : reached.any?(&.starts_with?("Array")))
      end
    end

    # Forgets what is known about the fields, keeping their bounds.
    # A field only constructors assign keeps its value, and an array held
    # by an `iso`, `trn` or `val` parameter is unchanged.
    private def havoc : Nil
      kept = @decl.try { |decl| fixed(decl) } || Set(String).new
      @vars.keys.select { |name| name.starts_with?('@') || name.starts_with?('#') }.each do |name|
        old = @vars[name]
        next if old.array || kept.includes?(name.lchop('@')) || @params.includes?(name)
        next resize(name) if name.starts_with?('#')
        @vars[name] = again(name, @types[name]?, old)
      end
    end

    private def array?(type : TypeNode?) : Bool
      type.is_a?(NamedType) && type.name == "Array"
    end

    private def element_type(type : TypeNode?) : TypeNode?
      type.is_a?(NamedType) ? type.args[0]? : nil
    end

    # A new array of `size` elements of type `element`, made by `change`.
    private def new_array(element : TypeNode?, size : String, change : Change? = nil) : Term
      id = "#" + symbol("array")
      @vars[id] = Term.new(size, true)
      @types[id] = "USize"
      @elements[id] = element
      renew(id, change)
      Term.new(fresh("array").text, true, array: id, present: "true")
    end

    private def array_literal(e : ArrayLit) : Term
      raise Untranslatable.new if @clause
      elems = e.elems.map { |elem| value(elem) }
      new_array(e.of_type || element_type(e), e.elems.size.to_s, Change.new(nil, :made, elems))
    end

    # The integer type that every element of an array literal is known to have.
    private def element_type(e : ArrayLit) : TypeNode?
      types = e.elems.map { |elem| value_type(elem) }.uniq!
      types.size == 1 ? types[0].try { |name| NamedType.new(e.line, e.col, name) } : nil
    end

    # `Array(T).new`, or `Array(T).new(n)`, which only reserves space.
    private def reserves?(e : Call) : Bool
      e.name == "new" && !e.post && Prover.new_array?(e) && e.args.size <= 1 && e.named.empty?
    end

    # `Array(T).init(v, n)`, which holds `v` `n` times.
    private def fills?(e : Call) : Bool
      e.name == "init" && !e.post && Prover.new_array?(e) && e.args.size == 2 && e.named.empty?
    end

    private def filled_array(e : Call, args : Array(Term)) : Term?
      return unless fills?(e) && args[1].int && (type = e.recv.as?(TypeRef).try(&.type))
      passed(args[0], e)
      size = args[1].text
      @facts << Smt.size(size)
      new_array(element_type(type), size, Change.new(nil, :filled, [args[0]], at: size))
    end

    private def empty_array(e : Call) : Term?
      type = e.recv.as?(TypeRef).try(&.type) || return
      new_array(element_type(type), "0", Change.new(nil, :made)) if reserves?(e)
    end

    # The array a variable holds, when the prover knows its size.
    private def array_value(e : Expr) : Term?
      term = case e
             when Ident     then @vars[e.name]?
             when IVarRef   then @vars["@#{e.name}"]?
             when ResultRef then @vars["result"]?
             when FieldRead then field_of(e)
             when Call      then env_args(e)
             end
      term if term && (id = term.array) && @vars.has_key?(id)
    end

    # A call on an array of known size: `size` and `empty?` read it, `push`,
    # `<<`, `unshift`, `insert!`, `pop!`, `shift!`, `delete_at!` and `clear` change it,
    # and a partial one may raise. Any other call may change it.
    private def array_call(e : Call, arr : Term) : Term
      id = arr.array || return fresh("value")
      if found = array_read(e, id)
        return found
      end
      raise Untranslatable.new if @clause
      if Reach.array(@elements[id]?)
        return copied(id) if e.name == "clone" && e.args.empty?
        return read_only(e, id) if reads?(e)
      end
      args = e.args.map { |arg| value(arg) }
      e.named.each { |arg| value(arg.value) }
      args.each { |arg| escaped(arg) }
      @stirred = true
      size = @vars[id]?.try(&.text) || return fresh("value")
      case {e.name, args.size}
      when {"push", 1}, {"<<", 1}, {"unshift", 1}
        changed(id, e.name == "unshift" ? Change::Kind::Fronted : Change::Kind::Added, [args[0]], size)
        @vars[id] = Term.new("(+ #{size} 1)", true)
        return arr
      when {"insert!", 2}
        at = int(args[0])
        may_raise("(<= #{at} #{size})")
        changed(id, :inserted, [args[1]], at)
        @vars[id] = Term.new("(+ #{size} 1)", true)
        return fresh("value")
      when {"pop!", 0}, {"shift!", 0}
        may_raise("(> #{size} 0)")
        how, at = e.name == "pop!" ? {Change::Kind::Popped, "(- #{size} 1)"} : {Change::Kind::Shifted, "0"}
      when {"delete_at!", 1}, {"delete!", 1}
        how, at = Change::Kind::Deleted, int(args[0])
        may_raise("(< #{at} #{size})")
      when {"clear", 0}
        changed(id, :cleared)
        @vars[id] = Term.new("0", true)
        return fresh("value")
      when {"truncate", 1}
        kept = int(args[0])
        changed(id, :popped)
        @vars[id] = Term.new("(ite (< #{kept} #{size}) #{kept} #{size})", true)
        return fresh("value")
      else
        raise Uncovered.new(e, "a block") if e.block
        return array_unseen(e, arr)
      end
      removed = element(id, at, "true")
      changed(id, how, at: at)
      @vars[id] = Term.new("(- #{size} 1)", true)
      removed
    end

    # A call that only reads the array `id`, followed as such.
    private def array_read(e : Call, id : String) : Term?
      size = @vars[id].text
      case {e.name, e.args.size}
      when {"size", 0}      then Term.new(size, true)
      when {"empty?", 0}    then Term.new("(= #{size} 0)", false)
      when {"first?", 0}    then possible(id, "0")
      when {"last?", 0}     then possible(id, "(- #{size} 1)", "(> #{size} 0)")
      when {"includes?", 1} then includes(id, value(e.args[0])) if searched?(@elements[id]?)
      end
    end

    # The methods that only read an array of plain values, and how many
    # arguments each takes.
    READERS = {"reverse" => 0, "slice" => 2}

    private def reads?(e : Call) : Bool
      READERS[e.name]? == e.args.size && e.named.empty? && e.block.nil? && !e.post
    end

    # The new array that one of `READERS` gives, called on the array `id`.
    private def read_only(e : Call, id : String) : Term
      args = e.args.map { |arg| value(arg) }
      size = @vars[id].text
      return new_array(@elements[id]?, size) if e.name == "reverse"
      from, to = int(args[0]), int(args[1])
      last = "(ite (< #{to} #{size}) #{to} #{size})"
      new_array(@elements[id]?, "(ite (< #{from} #{last}) (- #{last} #{from}) 0)")
    end

    # Any other call on the array `arr`: it may change that array, and what
    # its arguments and elements lead to.
    private def array_unseen(e : Call, arr : Term) : Term
      forget(arr)
      plain = Reach.array(arr.array.try { |id| @elements[id]? })
      if plain && arguments(e).all? { |arg| plain?(arg) || arg.is_a?(StrLit) || array_value(arg) }
        stray(Set{plain})
      elsif changes_self?(e)
        havoc
      end
      partial(e)
      fresh("value")
    end

    # A new array with the size and contents of the array `id`.
    private def copied(id : String) : Term
      copy = new_array(@elements[id]?, @vars[id].text)
      held = @vars["%#{id}"]?
      copy.array.try { |made| @vars["%#{made}"] = held } if held
      copy
    end

    # Walks the parts of a place that is written, other than a variable;
    # `arr` is the array it is an element of, when known. `a[i]! = v`
    # raises when `i` is out of range, as reading it does. Returns the
    # indices.
    @[Raises]
    private def write_place(target : Expr, arr : Term?) : Array(Term)
      unless target.is_a?(Index)
        Walk.map_children(target) { |child| value(child); child }
        return [] of Term
      end
      value(target.recv) unless arr
      args = target.args.map { |arg| value(arg) }
      out_of_range(arr.try(&.array), args) if target.bang
      args
    end

    # The failure of a `!` index of `args` into the array `id`, if known.
    private def out_of_range(id : String?, args : Array(Term)) : Nil
      if id && args.size == 1
        may_raise("(< #{int(args[0])} #{@vars[id].text})")
      else
        @unknown_failures << "[…]!"
        may_raise(bool(fresh("ok", type: NamedType.new(0, 0, "Bool"))))
      end
    end

    # A point where the walk may raise when `cond` is false: inside a
    # `begin` with `rescue`, the state there is kept for the rescue; the
    # walk goes on assuming `cond`.
    private def may_raise(cond : String) : Nil
      if raises = @raises
        raises << Arm.new(@vars.dup, @facts + ["(not #{cond})"], nil, @assumed.dup)
      end
      @facts << cond
    end

    private def raise_ : NoReturn
      if raises = @raises
        raises << Arm.new(@vars.dup, @facts.dup, nil, @assumed.dup)
      end
      raise PathEnd.new
    end

    # `raise`, or `unreachable`; the program stops at one the `Inliner` made.
    private def leave(e : Expr) : NoReturn
      raise Untranslatable.new if @clause
      raise_ unless e.is_a?(Unreachable)
      e.type ? raise PathEnd.new : unreachable(e)
    end

    # `unreachable`: proved when no path leads here. In the rescue of a call
    # whose reasons to fail are unknown, that cannot be decided.
    private def unreachable(e : Unreachable) : NoReturn
      if call = @opaque
        uncovered(e, "unreachable: the prover does not know when `#{call}` fails")
      else
        obligation(e, "unreachable", "false")
      end
      raise PathEnd.new
    end

    # The call whose failure the `rescue` being walked handles, if when it
    # fails is unknown, and those met in the `begin` being walked.
    @opaque : String? = nil
    @unknown_failures = [] of String

    # `begin … rescue … end`: the body's normal end, joined with the rescue
    # walked from every point in the body that may raise.
    private def begin_(e : Begin) : Term
      raise Untranslatable.new if @clause
      raise Uncovered.new(e, "an ensure") if e.ensure_body
      rescue_body = e.rescue_body
      return block(e.body, true) || fresh("value") unless rescue_body
      outer = @raises
      raises = [] of Arm
      @raises = raises
      base = @facts.size + 1
      failures, @unknown_failures = @unknown_failures, [] of String
      normal = begin
        arm("true") { block(e.body, true) }
      ensure
        @raises = outer
        unknown, @unknown_failures = @unknown_failures, failures
      end
      points = raises.map { |point| added = point.facts[base..]; {conjunction(added), Arm.new(point.vars, added, nil, point.assumed)} }
      rescued = points.empty? ? nil : arm("(or #{points.map(&.[0]).join(' ')})") do
        merge_all(points.map { |guard, point| {guard, point.as(Arm?)} })
        opaque, @opaque = @opaque, unknown.first?
        begin
          block(rescue_body, true)
        ensure
          @opaque = opaque
        end
      end
      arms = [] of {String, Arm?}
      arms << {normal ? conjunction(normal.facts) : "false", normal}
      arms << {rescued ? "(or #{points.map(&.[0]).join(' ')})" : "false", rescued}
      merge_all(arms)
    end

    # A loop (spec, *`maintains` on a loop*): its clauses proved on entry;
    # then one pass from any state the loop may reach, with what the body
    # changes forgotten and the clauses and condition assumed, proving the
    # clauses at its end; then the state after the loop, where the clauses
    # hold and the condition is false, joined with each `break`.
    private def loop_(at : Expr, cond : Expr?, inverted : Bool, body : Array(Expr), clauses : Array(Clause)) : Term
      raise Untranslatable.new if @clause
      if k = body.index(&.is_a?(Checkpoint))
        return rotated_loop(at, cond, inverted, body, k)
      end
      col, inlined = column(at)
      frame = LoopFrame.new(clauses, "the loop at #{at.line}:#{col}#{inlined}")
      clauses.each { |clause| prove_clause(clause, "maintains #{clause.text} on entry to #{frame.where}") }
      test = "true"
      base = @facts.size
      stirring do
        forget_pass(body, frame, clauses)
        rely(clauses)
        test = cond ? bool(value(cond)) : "true"
        test = "(not #{test})" if inverted
        base = @facts.size
        @loops << frame
        begin
          arm(test) do
            block(body, false)
            end_pass(frame, "")
            nil
          end
        ensure
          @loops.pop
        end
      end
      arms = [{"(not #{test})", Arm.new(@vars.dup, [] of String, nil, @assumed.dup).as(Arm?)}]
      frame.breaks.each do |point|
        added = point.facts[base..]
        arms << {conjunction(added), Arm.new(point.vars, added, nil, point.assumed).as(Arm?)}
      end
      merge_all(arms)
      fresh("value")
    end

    # A loop whose body holds a checkpoint (spec, *`maintains` after
    # statements*), walked from it: its clauses proved where the first pass
    # reaches them; then, from any state at the checkpoint, with what the
    # body changes forgotten and the clauses assumed, the rest of the body,
    # the condition, and the body up to the checkpoint, proving the clauses
    # there; then the state after the loop, joined from each way out.
    private def rotated_loop(at : Expr, cond : Expr?, inverted : Bool, body : Array(Expr), k : Int32) : Term
      col, inlined = column(at)
      point = body[k].as(Checkpoint)
      head, tail = body[0...k], body[(k + 1)..]
      where = "the loop at #{at.line}:#{col}#{inlined}"
      first = LoopFrame.new([] of Clause, where)
      entry = loop_test(cond, inverted)
      before, assumed = @vars.dup, @assumed.dup
      start = @facts.size
      @loops << first
      begin
        arm(entry) do
          block(head, false)
          reach(point, "on first reaching it in #{where}")
          nil
        end
      ensure
        @loops.pop
      end
      frame = LoopFrame.new([] of Clause, where, rotated: true)
      base = @facts.size
      stirring do
        forget_pass(body, frame, point.clauses)
        base = @facts.size
        rely(point.clauses)
        @loops << frame
        begin
          arm("true") do
            rest(tail, frame)
            test = loop_test(cond, inverted)
            frame.breaks << Arm.new(@vars.dup, @facts + ["(not #{test})"], nil, @assumed.dup)
            @facts << test
            block(head, false)
            reach(point, "on reaching it again in #{where}")
            frame.ghosts.each { |ghost| between(ghost) }
            nil
          end
        ensure
          @loops.pop
        end
      end
      leave([{"(not #{entry})", Arm.new(before, [] of String, nil, assumed).as(Arm?)}], entry, first, start, frame, base, [] of String)
    end

    # The state after a loop or block walked from its checkpoint: `arms`,
    # then, when `ran`, each way out of the first pass, then of any other.
    private def leave(arms : Array({String, Arm?}), ran : String, first : LoopFrame, start : Int32, frame : LoopFrame, base : Int32, names : Array(String)) : Term
      exit = fresh("exit", "USize").text
      outs = first.breaks.map { |point| {point, start} } + frame.breaks.map { |point| {point, base} }
      outs.each_with_index do |(point, from), i|
        arms << {"(and #{ran} (= #{exit} #{i}))", Arm.new(outside(point.vars, names), point.facts[from..], nil, point.assumed).as(Arm?)}
      end
      @facts.pop(@facts.size - base)
      merge_all(arms)
      fresh("value")
    end

    # Whether a loop runs its body again: its condition, or `true`.
    private def loop_test(cond : Expr?, inverted : Bool) : String
      test = cond ? bool(value(cond)) : "true"
      inverted ? "(not #{test})" : test
    end

    private def reach(point : Checkpoint, how : String) : Nil
      point.clauses.each { |clause| prove_clause(clause, "maintains #{clause.text} #{how}") }
    end

    # The rest of a body after its checkpoint, joined with each `next` in it.
    private def rest(tail : Array(Expr), frame : LoopFrame) : Nil
      frame.nexts.clear
      base = @facts.size
      normal = arm("true") do
        block(tail, false)
        nil
      end
      exit = fresh("exit", "USize").text
      arms = [{"(= #{exit} 0)", normal}]
      frame.nexts.each_with_index do |point, i|
        arms << {"(= #{exit} #{i + 1})", Arm.new(point.vars, point.facts[base..], nil, point.assumed).as(Arm?)}
      end
      merge_all(arms)
    end

    # Walks a pass that runs again after itself: when the pass changes what
    # sizes rest on, the obligations it recorded before the change follow
    # that change on the next pass, so they lose the sizes too.
    private def stirring(&) : Nil
      start, was = @obligations.size, @stirred
      yield
      return if was || !@stirred
      (start...@obligations.size).each do |i|
        @obligations[i] = @obligations[i].copy_with(sizes: @sizes.dup)
      end
    end

    private def end_pass(frame : LoopFrame, suffix : String) : Nil
      frame.clauses.each { |clause| prove_clause(clause, "maintains #{clause.text} after #{frame.step} of #{frame.where}#{suffix}") }
      frame.ghosts.each { |ghost| between(ghost) }
    end

    # One run of a block with `maintains` copied into a yielding method
    # (spec, *`maintains` in a block*): its clauses proved at its start and
    # at its end, and at each `next`; then the flag that says it has run.
    private def run_(e : Sequence) : Term
      key = ghost_key(e)
      @vars[key] ||= Term.new("false", false)
      col, inlined = column(e)
      where = "the block at #{e.line}:#{col}#{inlined}#{e.label}"
      e.maintains.each { |clause| prove_clause(clause, "maintains #{clause.text} at the start of a run of #{where}") }
      body = e.body
      last = body.last?
      body[0...-1].each { |stmt| statement(stmt) }
      result = if last.is_a?(RunOnce)
                 once_(last, e.maintains, where)
               else
                 found = last ? value(last) : fresh("value")
                 end_run(e.maintains, where, "")
                 found
               end
      @vars[key] = Term.new("true", false)
      result
    end

    private def ghost_key(e : Sequence) : String
      "%ran#{e.maintains.object_id}"
    end

    private def end_run(clauses : Array(Clause), where : String, suffix : String) : Nil
      clauses.each { |clause| prove_clause(clause, "maintains #{clause.text} after a run of #{where}#{suffix}") }
    end

    # Statements run once, which `next` ends and, when they give a value,
    # `break v` ends with `v`: a block's run copied into a yielding method.
    # A block's `clauses` are proved at each end but the one that stands
    # for its `break`.
    private def once_(e : RunOnce, clauses : Array(Clause), where : String) : Term
      one_run(e.body, clauses, where, !e.value.nil?)
    end

    # Forgets what a pass of a loop may change. A block with `maintains`
    # whose runs the loop holds keeps its clauses between runs, under the
    # hidden flag that says a run has happened: until then, what only its
    # runs change keeps its value from before the loop.
    private def forget_pass(body : Array(Expr), frame : LoopFrame, clauses : Array(Clause)) : Nil
      before = @vars.dup
      forget_runs(body, frame)
      note_unsaid(before, clauses, frame.where)
    end

    private def forget_runs(body : Array(Expr), frame : LoopFrame) : Nil
      runs = [] of Sequence
      body.each do |stmt|
        Walk.find(stmt) do |e|
          runs << e if e.is_a?(Sequence) && !e.maintains.empty?
          false
        end
      end
      return forget_changes(body) if runs.empty?
      inside = Set(UInt64).new
      runs.each { |run| Walk.find(run) { |e| inside << e.object_id; false } }
      runs.uniq(&.maintains.object_id).each do |run|
        key = ghost_key(run)
        @vars[key] ||= Term.new("false", false)
        col, inlined = column(run)
        frame.ghosts << Ghost.new(run.maintains, key, "the block at #{run.line}:#{col}#{inlined}")
      end
      frame.ghosts.each { |ghost| between(ghost) unless @vars[ghost.key].text == "false" }
      forget_changes(body, inside)
      outside = @vars.dup
      forget_changes(body)
      flags = frame.ghosts.map do |ghost|
        flag = fresh("ran", type: NamedType.new(0, 0, "Bool")).text
        @facts << "(=> #{@vars[ghost.key].text} #{flag})"
        {ghost.key, flag}
      end
      ran = flags.size == 1 ? flags[0][1] : "(or #{flags.map(&.[1]).join(' ')})"
      @vars = @vars.to_h do |name, term|
        old = outside[name]?
        {name, old && old != term ? choose([{ran, term}, {"(not #{ran})", old}]) : term}
      end
      flags.each { |key, flag| @vars[key] = Term.new(flag, false) }
      frame.ghosts.each do |ghost|
        ghost.clauses.each do |clause|
          term = claimed(clause, lenient: true)
          @facts << "(=> #{@vars[ghost.key].text} #{term})"
        rescue Untranslatable
        end
      end
    end

    # A block's clauses hold whenever it has run.
    private def between(ghost : Ghost) : Nil
      ran = @vars[ghost.key].text
      ghost.clauses.each do |clause|
        what = "maintains #{clause.text} between runs of #{ghost.where}"
        begin
          obligation(clause, what, "(=> #{ran} #{claimed(clause)})", Drops::MAINTAINS)
        rescue ex : Untranslatable
          uncovered(clause, "#{what}: #{reason(ex)}", Drops::MAINTAINS)
        end
      end
    end

    # `loop do`, or a block that `each`, `each_with_index` or `times` runs
    # in place; nil for any other block.
    private def in_place(e : Call, recv : Expr?, block : Lambda) : Term?
      return loop_(e, nil, false, block.body, block.maintains) if Contracts.endless?(e)
      block_loop(e, recv, block) if recv && sugar?(e, block)
    end

    # `each`, `each_with_index` or `times` with a block, which runs it in
    # place, as a loop does.
    private def sugar?(e : Call, block : Lambda) : Bool
      return false unless Rules::LOOP_METHODS.includes?(e.name) && e.args.empty? && e.named.empty?
      e.name == "each_with_index" ? block.params.size == 2 : block.params.size <= 1
    end

    # A block run by `each`, `each_with_index` or `times` (spec, *`maintains`
    # in a block*): its clauses proved at the start of a run from the state
    # before the call, when a run happens; then one run from any state the
    # runs may reach, with what the body changes forgotten, the clauses
    # assumed and the parameters unknown, proving the clauses at its end;
    # then, after the call, the state before it when nothing ran, or the
    # clauses, joined with each `break`.
    private def block_loop(e : Call, recv : Expr, block : Lambda) : Term
      raise Untranslatable.new if @clause
      col, inlined = column(e)
      if values = unrolled(e, recv, block)
        value(recv)
        return unroll(block, values, "the block at #{e.line}:#{col}#{inlined}")
      end
      if k = block.body.index(&.is_a?(Checkpoint))
        return rotated_block(e, recv, block, k, "the block at #{e.line}:#{col}#{inlined}")
      end
      frame = LoopFrame.new(block.maintains, "the block at #{e.line}:#{col}#{inlined}", "a run")
      runs, params = runs_of(e, recv, block)
      before, assumed = @vars.dup, @assumed.dup
      source = e.name.in?("each", "each_with_index") ? array_value(recv).try(&.array) : nil
      arm(runs) do
        block.maintains.each { |clause| prove_clause(clause, "maintains #{clause.text} at the start of a run of #{frame.where}") }
        nil
      end
      base = @facts.size
      held = [] of String
      names = [] of String
      stirring do
        forget_pass(block.body, frame, block.maintains)
        base = @facts.size
        rely(block.maintains)
        held = @facts[base..]
        element = source.try { |id| @elements[id]? }
        names = params.map_with_index do |param, i|
          term = fresh(param.name, param.int, i == 0 && kind(element) ? element : nil)
          param.low.try { |low| @facts << "(<= #{low} #{term.text})" }
          param.high.try { |high| @facts << "(< #{term.text} #{high})" }
          @vars[param.name] = term
          @inputs[term.text] = param.name
          param.int.try { |int| @types[param.name] = int }
          param.name
        end
        if source && (first = names.first?) && @vars["%#{source}"]? == before["%#{source}"]?
          element_facts(source, @vars[first], "true")
        end
        @loops << frame
        begin
          arm("true") do
            block(block.body, false)
            end_pass(frame, "")
            nil
          end
        ensure
          @loops.pop
        end
      end
      exit = fresh("exit", "USize").text
      arms = [{"(not #{runs})", Arm.new(before, [] of String, nil, assumed).as(Arm?)}]
      arms << {"(and #{runs} (= #{exit} 0))", Arm.new(outside(@vars, names), held, nil, @assumed.dup).as(Arm?)}
      frame.breaks.each_with_index do |point, i|
        added = point.facts[base..]
        arms << {"(and #{runs} (= #{exit} #{i + 1}))", Arm.new(outside(point.vars, names), added, nil, point.assumed).as(Arm?)}
      end
      @facts.pop(@facts.size - base)
      names.each { |name| @types.delete(name) }
      merge_all(arms)
      fresh("value")
    end

    # A block given to `each`, `each_with_index` or `times` whose body
    # holds a checkpoint, walked from it as `rotated_loop` walks a loop.
    # For `times` and `each` on a range the next run's parameter is one
    # more, and the last run's is one below the end. On an array, whether
    # another run follows is unknown; `each_with_index`'s index starts at 0
    # and goes up by one, and an element is an unknown value.
    private def rotated_block(e : Call, recv : Expr, block : Lambda, k : Int32, where : String) : Term
      point = block.body[k].as(Checkpoint)
      head, tail = block.body[0...k], block.body[(k + 1)..]
      runs, params = runs_of(e, recv, block)
      counted = e.name == "times" || (e.name == "each" && (recv.is_a?(Paren) ? recv.expr : recv).is_a?(RangeLit))
      indexed = params.map_with_index { |_, i| e.name == "each_with_index" && i == 1 }
      before, assumed = @vars.dup, @assumed.dup
      source = e.name.in?("each", "each_with_index") ? array_value(recv).try(&.array) : nil
      names = params.map(&.name)
      first = LoopFrame.new([] of Clause, where, "a run")
      start = @facts.size
      @loops << first
      begin
        arm(runs) do
          bind(params, before, source, counted ? params.map(&.low) : indexed.map { |i| i ? "0" : nil })
          block(head, false)
          reach(point, "on first reaching it in #{where}")
          nil
        end
      ensure
        @loops.pop
      end
      frame = LoopFrame.new([] of Clause, where, "a run", rotated: true)
      base = @facts.size
      stirring do
        forget_pass(block.body, frame, point.clauses)
        base = @facts.size
        bind(params, before, source, nil)
        rely(point.clauses)
        @loops << frame
        begin
          arm("true") do
            rest(tail, frame)
            current = names.map { |name| @vars[name].text }
            more = if counted && (high = params.first?.try(&.high))
                     "(< (+ #{current[0]} 1) #{high})"
                   else
                     bool(fresh("more", type: NamedType.new(0, 0, "Bool")))
                   end
            frame.breaks << Arm.new(@vars.dup, @facts + ["(not #{more})"], nil, @assumed.dup)
            @facts << more
            step = current.map_with_index { |v, i| counted || indexed[i] ? "(+ #{v} 1)" : nil }
            bind(params, before, source, step)
            block(head, false)
            reach(point, "on reaching it again in #{where}")
            frame.ghosts.each { |ghost| between(ghost) }
            nil
          end
        ensure
          @loops.pop
        end
      end
      found = leave([{"(not #{runs})", Arm.new(before, [] of String, nil, assumed).as(Arm?)}], runs, first, start, frame, base, names)
      names.each { |name| @types.delete(name) }
      found
    end

    # Binds a run's parameters: to `values` when given, else to unknown
    # values within their bounds; the element of an array the runs do not
    # change satisfies what is known of its elements.
    private def bind(params : Array(RunParam), before : Hash(String, Term), source : String?, values : Array(String?)?) : Nil
      params.each_with_index do |param, i|
        if v = values.try(&.[i]?)
          term = Term.new(v, true)
        else
          term = fresh(param.name, param.int)
          @inputs[term.text] = param.name
        end
        param.low.try { |low| @facts << "(<= #{low} #{term.text})" }
        param.high.try { |high| @facts << "(< #{term.text} #{high})" }
        @vars[param.name] = term
        param.int.try { |int| @types[param.name] = int }
      end
      first = params.first?
      if source && first && values.try(&.first?).nil? && @vars["%#{source}"]? == before["%#{source}"]?
        element_facts(source, @vars[first.name], "true")
      end
    end

    UNROLL = 8

    # The parameter's value in each run, when a block runs a small, fixed
    # number of times with no `break`: `n.times` with `n` fixed, or `each`
    # on a range with fixed bounds.
    private def unrolled(e : Call, recv : Expr, block : Lambda) : Array(BigInt)?
      return if block.params.size > 1 || block.body.any? { |stmt| Walk.find(stmt, &.is_a?(Break)) }
      inner = recv.is_a?(Paren) ? recv.expr : recv
      values = if e.name == "times" && (n = fixed(inner))
                 (BigInt.new(0)...n).to_a
               elsif e.name == "each" && inner.is_a?(RangeLit) && (low = fixed(inner.from)) && (high = fixed(inner.to))
                 (inner.exclusive ? (low...high) : (low..high)).to_a
               end
      values if values && values.size <= UNROLL
    end

    # The value of an integer literal or of a constant whose value is one,
    # also converted, as `N.to_usize` or `N.usize`, when the value fits the
    # target type.
    private def fixed(e : Expr) : BigInt?
      e = e.expr if e.is_a?(Paren)
      case e
      when IntLit           then integer(e.text)
      when TypeRef, EnumRef then constant_ref(e)
      when Call
        recv = e.recv
        target = Rules::CONVERSIONS[e.name]? || PONY_TARGETS[e.name]?
        return if recv.nil? || target.nil? || !e.args.empty? || e.block
        v = fixed(recv) || return
        low, high = Smt::RANGES[target]? || return
        v if low <= v <= high
      end
    end

    # The value of an integer constant whose value is a literal: `N` in
    # the type that declares it, or `C::N`.
    private def constant_ref(e : TypeRef | EnumRef) : BigInt?
      case e
      in TypeRef
        type = e.type
        constant(@decl, type.name) if type.is_a?(NamedType) && type.args.empty?
      in EnumRef then constant(@named[e.enum_name]?, e.member)
      end
    end

    PONY_TARGETS = PONY_CONVERSIONS.to_h do |name|
      {name, name.sub(/^./, &.upcase).sub("size", "Size").sub("long", "Long")}
    end

    private def constant(decl : TypeDecl?, name : String) : BigInt?
      found = decl.try(&.constants.find { |constant| constant.name == name }) || return
      value = found.value
      integer(value.text) if value.is_a?(IntLit) && (found.type.nil? || Smt.integer(found.type))
    end

    # Walks a block once per run, with its parameter bound to each of
    # `values`: its clauses proved at the start of each run and at its end
    # and each `next`, from the exact state.
    private def unroll(block : Lambda, values : Array(BigInt), where : String) : Term
      name = block.params.first?.try(&.name)
      saved = name.try { |param| {@vars[param]?, @types[param]?} }
      values.each_with_index do |v, k|
        @runs << "run #{k + 1} of #{values.size}"
        begin
          if name
            @vars[name] = Term.new(v.to_s, true)
            @types[name] = "USize"
          end
          block.maintains.each { |clause| prove_clause(clause, "maintains #{clause.text} at the start of a run of #{where}") }
          one_run(block.body, block.maintains, where)
        ensure
          @runs.pop
        end
      end
      if name && saved
        old_var, old_type = saved
        old_var ? (@vars[name] = old_var) : @vars.delete(name)
        old_type ? (@types[name] = old_type) : @types.delete(name)
      end
      fresh("value")
    end

    # One run of a block's body, which `next` ends: its clauses proved at
    # each end, and the states at those ends joined. With `valued`, the
    # body gives the run's value.
    private def one_run(body : Array(Expr), clauses : Array(Clause), where : String, valued : Bool = false) : Term
      frame = LoopFrame.new(clauses, where, "a run", once: true)
      base = @facts.size
      @loops << frame
      normal = begin
        arm("true") do
          found = block(body, valued)
          end_run(clauses, where, "")
          found
        end
      ensure
        @loops.pop
      end
      exit = fresh("exit", "USize").text
      arms = [{"(= #{exit} 0)", normal}]
      frame.breaks.each_with_index do |point, i|
        arms << {"(= #{exit} #{i + 1})", Arm.new(point.vars, point.facts[base..], point.value, point.assumed).as(Arm?)}
      end
      merge_all(arms)
    end

    private def outside(vars : Hash(String, Term), names : Array(String)) : Hash(String, Term)
      vars.reject { |name, _| names.includes?(name) }
    end

    # A block's parameter in a run: its name, integer type, and the bounds
    # `low <= p < high` it lies in.
    private record RunParam, name : String, int : String?, low : String?, high : String?

    # Whether a block given to `each`, `each_with_index` or `times` runs at
    # least once, and its parameters.
    private def runs_of(e : Call, recv : Expr, block : Lambda) : {String, Array(RunParam)}
      names = block.params.map(&.name)
      inner = recv.is_a?(Paren) ? recv.expr : recv
      if e.name == "times"
        n = int(value(recv))
        return {"(> #{n} 0)", names.map { |name| RunParam.new(name, "USize", "0", n) }}
      end
      if e.name == "each" && inner.is_a?(RangeLit)
        from, to = int(value(inner.from)), int(value(inner.to))
        high = inner.exclusive ? to : "(+ #{to} 1)"
        return {"(< #{from} #{high})", names.map { |name| RunParam.new(name, "USize", from, high) }}
      end
      element = element_type(e)
      id = array_value(recv).try(&.array)
      size = id ? @vars[id].text : nil
      value(recv) unless size
      params = names.map_with_index { |name, i| i == 1 ? RunParam.new(name, "USize", "0", size) : RunParam.new(name, element, nil, nil) }
      {size ? "(> #{size} 0)" : bool(fresh("runs", type: NamedType.new(0, 0, "Bool"))), params}
    end

    # The integer type of the elements of the array that `each` or
    # `each_with_index` is called on, from the type of the receiver of the
    # `values()` or `pairs()` call it becomes, at the call's position.
    private def element_type(e : Call) : String?
      printed = @receivers[{@path, e.line, e.col}]? || return
      name = printed.match(/Array\[(\w+)/).try(&.[1]) || return
      Smt::RANGES.has_key?(name) ? name : nil
    end

    private def next_(e : Next) : Term
      frame = @loops.last? || raise Uncovered.new(e, "a jump")
      e.value.try { |v| value(v) }
      if frame.rotated?
        frame.nexts << Arm.new(@vars.dup, @facts.dup, nil, @assumed.dup)
      elsif frame.once?
        end_run(frame.clauses, frame.where, " (next at #{e.line}:#{e.col})") unless e.leaves
        frame.breaks << Arm.new(@vars.dup, @facts.dup, nil, @assumed.dup)
      else
        end_pass(frame, " (next at #{e.line}:#{e.col})")
      end
      raise PathEnd.new
    end

    private def break_(e : Break) : Term
      frame = @loops.last? || raise Uncovered.new(e, "a jump")
      found = e.value.try { |v| value(v) }
      end_run(frame.clauses, frame.where, " (next at #{e.line}:#{e.col})") if frame.once?
      frame.breaks << Arm.new(@vars.dup, @facts.dup, found, @assumed.dup)
      raise PathEnd.new
    end

    READS = %w[size empty? first? last? includes? index contains]

    # Forgets what a loop's body may change: the variables it assigns, the
    # sizes of the arrays it may change, and, when it may change this
    # object, the fields. A forgotten integer keeps the bounds of its type,
    # known before the loop or from the body's arithmetic on it.
    private def forget_changes(body : Array(Expr), skip : Set(UInt64)? = nil) : Nil
      forget_objects(body, skip)
      names = {} of String => String?
      listing = [] of Method
      fields = false
      skip = skip.try(&.dup) || Set(UInt64).new
      body.each do |stmt|
        Walk.find(stmt) do |e|
          harmless(e, skip)
          next false if skip.try(&.includes?(e.object_id))
          case e
          when Assign, OpAssign
            target = e.target
            if name = variable(target)
              names[name] ||= assigned_type(e)
            else
              fields ||= changes_self?(target) unless renew_index(target)
            end
          when Call
            changed = call_changes(e)
            changed && (m = framed(e)) ? listing << m : (fields ||= changed)
          when Binary, Unary, Index
            if e.is_a?(Binary) && e.op == "<<" && (arr = array_value(e.left))
              forget(arr)
            else
              fields ||= operator_in_loop(e)
            end
          when Ident then (m = named_call(e)) && (listed?(m) ? listing << m : (fields = true))
          end
          false
        end
      end
      names.each { |name, hint| reassign(name, hint) }
      return havoc if fields
      havoc_listed(listing) unless listing.empty?
    end

    # Adds to `skip` the nodes of a copy that changes nothing, past what
    # binds its receiver and arguments.
    private def harmless(e : Expr, skip : Set(UInt64)) : Nil
      return unless e.is_a?(Sequence) && e.reads
      e.body[e.bound..]?.try(&.each { |stmt| Walk.find(stmt) { |each| skip << each.object_id; false } })
    end

    # Gives `name`, which a loop's body assigns, an unknown value, of the
    # integer type `hint` when no other is known.
    private def reassign(name : String, hint : String?) : Nil
      old = @vars[name]? || return
      int = @types[name]? || hint
      @types[name] = int if int
      term = again(name, int, old)
      show(name, term)
      @vars[name] = term
    end

    # The method on this object that `e` calls, when it says with a
    # `modifies` what it may change.
    private def framed(e : Call) : Method?
      _, m, own = callee(e) || return
      m if own && !e.post && listed?(m)
    end

    # The method on this object that the bare name `e` calls, when it may
    # change the object.
    private def named_call(e : Ident) : Method?
      return if @vars.has_key?(e.name)
      @decl.try(&.methods.find { |method| method.name == e.name && !method.self_recv && mutates?(method) })
    end

    # Whether every method that a call of this object's `m` may run states
    # a `modifies`.
    private def listed?(m : Method) : Bool
      decl = @decl
      !decl.nil? && !places_of(m).nil? && !@dispatch.overridden?(decl, m.name)
    end

    # Shows the value of `name`, changed in a loop, in a counterexample,
    # when it is one that can be read there.
    private def show(name : String, term : Term) : Nil
      return if term.members || term.optional? || (term.kind && @untyped.includes?(term.text))
      @inputs[term.text] = @inputs.values.includes?(name) ? "#{name} in the loop" : name
    end

    # The name in `@vars` of the local or field that `target` is, if one.
    private def variable(target : Expr) : String?
      case target
      when Ident   then target.name
      when IVarRef then "@#{target.name}"
      end
    end

    QUIET = READS + Rules::LOOP_METHODS.to_a

    # Whether a call in a loop's body may run code or change an array, so
    # that a size read in one pass may differ in the next through another
    # reference: anything but a read or loop on a known array, or a
    # conversion.
    private def stirs?(e : Call) : Bool
      return false if Rules::CONVERSIONS.has_key?(e.name) || (PONY_CONVERSIONS.includes?(e.name) && e.args.empty?)
      recv = e.recv
      !(recv && QUIET.includes?(e.name) && array_value(recv))
    end

    # Whether evaluating `e` itself, a node the walk models as an unknown
    # value, may run code of the program's: anything but a literal, `self`,
    # a field read, a type, or a string without interpolation.
    private def stirs_node?(e : Expr) : Bool
      case e
      when FloatLit, CharLit, SelfRef, FieldRead, TypeRef, EnumRef then false
      when StrLit                                                  then e.parts.any?(Expr)
      else                                                              true
      end
    end

    # Whether `e` is evidently an integer or a `Bool` the prover knows, so
    # that comparing it runs no code of the program's: a literal, a typed
    # local or field, an array's size, checked arithmetic, or a comparison
    # or logical operation of such.
    private def plain?(e : Expr) : Bool
      case e
      when IntLit, BoolLit then true
      when Paren           then plain?(e.expr)
      when Ident           then @types.has_key?(e.name) || @vars[e.name]?.try { |term| !term.int } || (!@vars.has_key?(e.name) && plain_getter?(e.name))
      when IVarRef         then @types.has_key?("@#{e.name}") || @vars["@#{e.name}"]?.try { |term| !term.int } || false
      when Unary           then e.op == "!" ? plain?(e.operand) : !Smt.integer(e.checked).nil?
      when Binary
        case e.op
        when "+", "-", "*", "/", "%"                      then !Smt.integer(e.checked).nil?
        when "&+", "&-", "&*"                             then !Smt.integer(e.wraps).nil?
        when "==", "!=", "<", "<=", ">", ">=", "&&", "||" then plain?(e.left) && plain?(e.right)
        else                                                   false
        end
      when Call then plain_call?(e)
      else           false
      end
    end

    # An array's `size` or `empty?`, or a getter read in place whose
    # expression is plain.
    private def plain_call?(e : Call) : Bool
      recv = e.recv
      return false unless e.args.empty? && e.named.empty? && e.block.nil?
      if recv.is_a?(TypeRef)
        decl = callee(e).try(&.[0])
        return !decl.nil? && decl.kind == "primitive" && plain_getter?(e.name, decl)
      end
      return !!(array_value(recv) || string_value(recv)) && e.name.in?("size", "empty?") if recv && !recv.is_a?(SelfRef)
      plain_getter?(e.name)
    end

    private def plain_getter?(name : String, decl : TypeDecl? = @decl) : Bool
      body = getter(name, decl)
      !body.nil? && plain?(body)
    end

    # The integer type an assignment shows its target has, if any.
    private def assigned_type(e : Assign | OpAssign) : String?
      case e
      in OpAssign then Smt.integer(e.checked)
      in Assign   then Smt.integer(e.type) || value_type(e.value)
      end
    end

    # The integer type of `x || d` on an optional integer, which narrowing
    # makes a `case` whose one branch gives the value it binds.
    private def narrowed_type(e : Case) : String?
      branch = e.whens.first? || return
      pattern = branch.patterns.first?
      last = branch.body.last?
      return unless e.whens.size == 1 && pattern.is_a?(TypePattern) && last.is_a?(Ident) && last.name == pattern.name
      Smt.integer(pattern.type)
    end

    # The integer type checked arithmetic shows `e` has: its own, that
    # of the local or field it reads, or, for a ternary or parentheses, that
    # of a part.
    private def value_type(e : Expr) : String?
      case e
      when Binary  then Smt.integer(e.checked || e.wraps)
      when Unary   then Smt.integer(e.checked)
      when IntLit  then ClauseTypes.suffix(e)
      when Paren   then value_type(e.expr)
      when Ternary then value_type(e.then_) || value_type(e.else_)
      when Ident   then @types[e.name]?
      when IVarRef then @types["@#{e.name}"]?
      when Case    then narrowed_type(e)
      when Call    then Rules::CONVERSIONS.merge(PONY_TARGETS)[e.name]?.try { |type| type if Smt::RANGES.has_key?(type) } if converted?(e)
      end
    end

    # Forgets the arrays that the call `e` of `target` is given and may change.
    private def forget_given(e : Call, target : {TypeDecl, Method, Bool}?) : Nil
      terms = arguments(e).map { |arg| array_value(arg) || Term.new("", true) }
      confined = target.try { |decl, method, _| confined?(e, decl, method, terms) }
      return if confined && target && reads_only?(target[1])
      e.args.each { |arg| (arr = array_value(arg)) && (confined ? forget(arr) : passed(arr)) }
    end

    # Assumes the `maintains` of a loop, and notes them for a counterexample.
    private def rely(clauses : Array(Clause)) : Nil
      base = @facts.size
      clauses.each { |clause| assume(clause) }
      @passing.concat(@facts[base..])
    end

    # What a call in a loop's body may change: arrays it is given, the
    # array it is called on, and, returned, whether this object.
    private def call_changes(e : Call) : Bool
      recv = e.recv
      return false if recv && (block = e.block) && sugar?(e, block)
      target = callee(e)
      forget_given(e, target)
      return false if recv && e.args.empty? && (e.name == "nil?" || READS.includes?(e.name))
      if recv && (arr = array_value(recv))
        forget(arr)
        return false
      end
      if recv.is_a?(Ident) && !@vars.has_key?(recv.name) && !target.try { |decl, _, _| object?(decl) }
        @vars.keys.select { |name| name.starts_with?('#') && !@params.includes?(name) }.each { |name| resize(name) }
      end
      reached = target.try { |decl, method, _| @reach.types(decl, method, mutates?(method)) }
      return false if e.post || !changes_self?(e, reached)
      !(target && target[2] && !mutates?(target[1]))
    end

    # Whether a value of the type `decl` is an object of the program's, and
    # so never an array.
    private def object?(decl : TypeDecl) : Bool
      !@dispatch.open?(decl) && !Rules.inline_only?(decl)
    end

    private def conjunction(facts : Array(String)) : String
      facts.empty? ? "true" : "(and #{facts.join(' ')})"
    end
  end

  # Prints `sparkle prove`'s report: a line per obligation and wrapping
  # operation, in source order, then the totals.
  # Which methods keep their promises, their `guarantees` and `maintains`,
  # and which proved obligations rest on one that is not proved.
  class Promises
    # `trusted` names the methods whose promises need no proof.
    def initialize(@results : Array(Prover::Result), @walked : Set(String), @trusted : Set(String))
      @by_method = @results.group_by(&.obligation.method).as(Hash(String, Array(Prover::Result)))
      @sound = @results.map { |result| result.verdict == :proved }.as(Array(Bool))
    end

    # The results, with each proved one's unproved assumptions. A method
    # keeps its promises when it was walked to the end and each of its
    # promises is proved soundly; an obligation is sound when it is proved
    # and every method it assumes keeps its promises. Methods that rely on
    # each other, as `maintains` does, keep them unless one fails. What a
    # `trusted` method promises is checked in every build, so it keeps it.
    def link : Array(Prover::Result)
      loop do
        changed = false
        @results.each_with_index do |result, i|
          next unless @sound[i] && result.obligation.assumed.any? { |name| !keeps?(name) }
          @sound[i] = false
          changed = true
        end
        break unless changed
      end
      @results.map_with_index do |result, i|
        next result.copy_with(verdict: :trusted) if result.verdict != :proved && trusted?(result)
        next result if result.verdict != :proved
        next result.copy_with(trusting: trusting(result.obligation.assumed, Set(String).new).to_a.sort) if @sound[i]
        result.copy_with(assuming: roots(result.obligation.assumed, Set(String).new).to_a.sort)
      end
    end

    private def keeps?(name : String) : Bool
      return false unless @walked.includes?(name)
      @results.each_with_index.all? { |result, i| result.obligation.method != name || !result.obligation.promise || @sound[i] || trusted?(result) }
    end

    # Whether the check of `result`, in a `trusted` method, stands in for
    # its proof.
    private def trusted?(result : Prover::Result) : Bool
      result.obligation.checked && @trusted.includes?(result.obligation.method)
    end

    # The `trusted` methods among `names`, and among those that they assume,
    # with a promise that is not proved outright.
    private def trusting(names : Set(String), seen : Set(String)) : Set(String)
      found = Set(String).new
      names.each do |name|
        next unless seen.add?(name)
        promises = (@by_method[name]? || [] of Prover::Result).select(&.obligation.promise)
        if @trusted.includes?(name) && promises.any? { |result| result.verdict != :proved || result.obligation.assumed.any? { |each| !keeps?(each) } }
          found << name
        else
          promises.each { |result| found.concat(trusting(result.obligation.assumed, seen)) }
        end
      end
      found
    end

    # The methods that break a promise themselves, rather than through
    # what they assume.
    private def roots(names : Set(String), seen : Set(String)) : Set(String)
      found = Set(String).new
      names.each do |name|
        next if keeps?(name) || !seen.add?(name)
        promises = (@by_method[name]? || [] of Prover::Result).select(&.obligation.promise)
        if !@walked.includes?(name) || promises.any? { |result| result.verdict != :proved && !trusted?(result) }
          found << name
        else
          promises.each { |result| found.concat(roots(result.obligation.assumed, seen)) }
        end
      end
      found
    end
  end

  module ProofReport
    def self.text(results : Array(Prover::Result), wrapping : Array(Audit::Wrapping), trusts : Array(Prover::Trust)) : String
      results = merged(results)
      counters = results.select { |result| counter?(result) }
      lines = (results - counters).map do |result|
        o = result.obligation
        {o.file, o.line, o.col, line(result)}
      end
      wrapping.each { |op| lines << {op.file, op.line, op.col, "wraps: #{op.op}"} }
      String.build do |io|
        lines.sort_by { |file, line, col, _| {file, line, col} }.each do |file, line, col, text|
          io << file << ':' << line << ':' << col << ": " << text << '\n'
        end
        unless counters.empty?
          io << "unbounded counters (" << counters.size << "): each overflows only after its type's largest number of steps\n"
          counters.sort_by { |result| {result.obligation.file, result.obligation.line, result.obligation.col} }.each do |result|
            o = result.obligation
            io << "  " << o.file << ':' << o.line << ':' << o.col << ": " << o.counter << '\n'
          end
        end
        io << totals(results) << ", #{wrapping.size} wrapping\n"
        io << "trusted: " << trusts.size << " method" << (trusts.size == 1 ? "" : "s") << ", " << trusts.join(", ", &.label) << '\n' unless trusts.empty?
      end
    end

    # One result per check: a check walked once per unrolled run keeps its
    # worst verdict. So does a `modifies`, for each thing that it does not
    # list, and only those that are not proved are told apart.
    private def self.merged(results : Array(Prover::Result)) : Array(Prover::Result)
      checks = results.group_by { |result| o = result.obligation; {o.file, o.line, o.col, o.what, o.reason, o.node} }.values
      checks.flat_map do |group|
        worst = group.group_by(&.obligation.beside).values.map { |same| same.max_by { |result| RANK[result.verdict] + (result.assuming.empty? ? 0 : 1) } }
        unproved = worst.reject { |result| result.verdict == :proved }
        unproved.empty? ? [worst.max_by(&.assuming.size)] : unproved
      end
    end

    RANK = {:proved => 0, :trusted => 2, :not_covered => 3, :unknown => 4, :counterexample => 5}

    # A counter whose only counterexample is the counter itself, at its
    # largest value.
    private def self.counter?(result : Prover::Result) : Bool
      counter = result.obligation.counter || return false
      result.verdict == :counterexample && result.values.size == 1 && result.values[0][0] == counter.split(' ')[0]
    end

    private def self.line(result : Prover::Result) : String
      o = result.obligation
      case result.verdict
      when :not_covered    then "not covered: #{o.reason}"
      when :counterexample then "#{o.what}: counterexample#{beside(o)}#{o.run.empty? ? "" : " in #{o.run}"}#{when_(result.values)}#{unsaid(o)}"
      when :unknown        then "#{o.what}: unknown#{beside(o)}#{unsaid(o)}"
      when :trusted        then trusted(o)
      else                      "#{o.what}: proved#{resting("assuming", result.assuming)}#{resting("trusting", result.trusting)}"
      end
    end

    # What a `modifies` that is not proved leaves out.
    private def self.beside(o : Prover::Obligation) : String
      o.beside.empty? ? "" : ", #{o.beside}"
    end

    # The loops that may have lost what the claim needs.
    private def self.unsaid(o : Prover::Obligation) : String
      o.unsaid.group_by { |each| {each.where, each.said} }.join do |(where, said), found|
        names = found.map { |each| "`#{each.name}`" }.uniq!
        them = names.size == 1 ? "it" : "them"
        known = said.empty? ? "no `maintains` there names #{them}" : "all it maintains of #{them} is `#{said.join("`, `")}`"
        "; #{where} may change #{names.join(" and ")}, and #{known}"
      end
    end

    private def self.resting(word : String, names : Array(String)) : String
      names.empty? ? "" : ", #{word} #{names.join(", ")}"
    end

    private def self.trusted(o : Prover::Obligation) : String
      if reason = o.reason
        return "trusted, as the prover cannot follow it: #{reason.sub("is not checked", "is checked only when it runs")}"
      end
      "#{o.what}: trusted, checked when it runs#{", by going through the whole array" if o.passes}"
    end

    private def self.totals(results : Array(Prover::Result)) : String
      count = ->(verdict : Symbol) { results.count { |result| result.verdict == verdict } }
      proved = results.count { |result| result.verdict == :proved && result.assuming.empty? }
      assuming = count.call(:proved) - proved
      trusted = count.call(:trusted)
      unproved = results.size - count.call(:proved) - trusted
      counters = results.count { |result| counter?(result) }
      counted = counters > 0 ? ", #{counters} unbounded counter#{"s" if counters > 1}" : ""
      "#{proved} proved, #{assuming} proved assuming, #{unproved} unproved (#{count.call(:counterexample) - counters} counterexample#{counted}, #{count.call(:unknown)} unknown, #{count.call(:not_covered)} not covered)#{", #{trusted} trusted" if trusted > 0}"
    end

    private def self.when_(values : Array({String, String})) : String
      values.empty? ? "" : ", when " + values.map { |name, value| "#{name} = #{value}" }.join(", ")
    end
  end
end
