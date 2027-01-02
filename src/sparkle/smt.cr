require "big"

module Sparkle
  # SMT-LIB terms for Sparkle's integers, and a z3 process to answer
  # queries about them (docs/spike-prove.md).
  module Smt
    # The bounds of each Pony integer type, as mathematical integers.
    RANGES = begin
      ranges = {} of String => {BigInt, BigInt}
      {8, 16, 32, 64, 128}.each do |bits|
        ranges["I#{bits}"] = {-(BigInt.new(2) ** (bits - 1)), BigInt.new(2) ** (bits - 1) - 1}
        ranges["U#{bits}"] = {BigInt.new(0), BigInt.new(2) ** bits - 1}
      end
      {"ISize", "ILong"}.each { |name| ranges[name] = ranges["I64"] }
      {"USize", "ULong"}.each { |name| ranges[name] = ranges["U64"] }
      ranges
    end

    class Failure < Exception
    end

    # The Pony integer type a Sparkle or Pony type node names, if any.
    def self.integer(type : TypeNode?) : String?
      return unless type.is_a?(NamedType) && type.args.empty?
      name = PonyType::TO_PONY[type.name]? || type.name
      RANGES.has_key?(name) ? name : nil
    end

    def self.number(value : BigInt) : String
      value < 0 ? "(- #{-value})" : value.to_s
    end

    # `term` lies within the bounds of `type`.
    def self.in_range(term : String, type : String) : String
      low, high = RANGES[type]
      "(and (<= #{number(low)} #{term}) (<= #{term} #{number(high)}))"
    end

    # `term` can be an array's size. No machine's memory holds an array of
    # 2^63 elements, so one more than a size fits in a `USize`.
    def self.size(term : String) : String
      "(and (<= 0 #{term}) (<= #{term} #{RANGES["ISize"][1]}))"
    end

    # `term` wrapped into `type`, as Pony's `+ - *` and `&+ &- &*` wrap.
    def self.wrap(term : String, type : String) : String
      low, high = RANGES[type]
      size = number(high - low + 1)
      low.zero? ? "(mod #{term} #{size})" : "(- (mod (+ #{term} #{number(-low)}) #{size}) #{number(-low)})"
    end

    # Pony's integer division, which rounds toward zero; SMT-LIB's `div`
    # rounds toward negative infinity for a positive divisor.
    def self.quotient(a : String, b : String) : String
      "(ite (>= #{a} 0) (ite (> #{b} 0) (div #{a} #{b}) (- (div #{a} (- #{b})))) (ite (> #{b} 0) (- (div (- #{a}) #{b})) (div (- #{a}) (- #{b}))))"
    end

    def self.remainder(a : String, b : String) : String
      "(- #{a} (* #{b} #{quotient(a, b)}))"
    end

    # One question for z3: is `claim` true whenever `facts` are?
    record Query, declarations : Array(String), facts : Array(String), claim : String, shown : Array(String)

    # z3's answer to a query: `:proved`, `:counterexample` with the values
    # of the shown symbols, or `:unknown`.
    record Answer, verdict : Symbol, values : Hash(String, String) = {} of String => String

    # Answers each query with one z3 process; raises `Failure` when z3 cannot
    # be run. A counterexample's integers are the smallest that break the
    # claim, each in turn, so that every version of z3 gives the same ones,
    # unless finding them takes longer than `SMALLEST_MS`.
    def self.answer(queries : Array(Query), timeout_ms : Int32 = 5000) : Array(Answer)
      return [] of Answer if queries.empty?
      answers = run(queries, timeout_ms, minimize: false)
      found = (0...queries.size).select { |i| answers[i].verdict == :counterexample && !queries[i].shown.empty? }
      return answers if found.empty? || SMALLEST_MS == 0
      smallest = run(found.map { |i| queries[i] }, SMALLEST_MS, minimize: true)
      found.each_with_index do |i, k|
        answers[i] = smallest[k] if smallest[k].verdict == :counterexample && !smallest[k].values.empty?
      end
      answers
    end

    # One z3 process for `queries`. With `minimize`, each shown integer's
    # distance from zero is minimised, in order; z3 then optimises every
    # later query too, so these run apart from the others.
    private def self.run(queries : Array(Query), timeout_ms : Int32, minimize : Bool) : Array(Answer)
      script = String.build do |io|
        io << "(set-option :timeout " << timeout_ms << ")\n"
        queries.each do |query|
          io << "(push)\n"
          problem(io, query)
          if minimize
            query.shown.each do |sym|
              io << "(minimize (ite (< " << sym << " 0) (- " << sym << ") " << sym << "))\n" if query.declarations.includes?("(declare-const #{sym} Int)")
            end
          end
          io << "(check-sat)\n"
          io << "(get-value (" << query.shown.join(' ') << "))\n" unless query.shown.empty?
          io << "(pop)\n"
        end
      end
      output, error, status = ask(script)
      lines = output.lines.reject(&.empty?)
      queries.map do |query|
        verdict = lines.shift? || raise Failure.new("z3 stopped early (#{status}): #{error.strip}")
        values = {} of String => String
        unless query.shown.empty?
          text = take_value(lines)
          values = parse_values(text) if verdict == "sat"
        end
        case verdict
        when "unsat" then Answer.new(:proved)
        when "sat"   then Answer.new(:counterexample, values)
        else              Answer.new(:unknown)
        end
      end
    end

    ATTEMPTS = 3

    # How long z3 may look for the smallest values of one counterexample. With
    # 0, which the hunt for false proofs sets, it gives any that it finds.
    SMALLEST_MS = ENV["SPARKLE_SMALLEST_MS"]?.try(&.to_i?) || 1000

    # What z3 prints for `script`, on its output and its errors. z3 can
    # crash, rarely, on a script it answers the next time, so it is asked
    # again then.
    private def self.ask(script : String) : {String, String, Process::Status}
      attempt = 1
      loop do
        output = IO::Memory.new
        error = IO::Memory.new
        status = tell(script, output, error)
        return {output.to_s, error.to_s, status} if status.normal_exit? || attempt == ATTEMPTS
        attempt += 1
      end
    rescue File::Error
      raise Failure.new("z3 not found: install it (apt install z3, brew install z3, or pip install z3-solver) to use `sparkle prove`")
    end

    # Runs z3 on `script`. One that crashes before it has read all of it
    # breaks the pipe, and its status tells of that.
    private def self.tell(script : String, output : IO, error : IO) : Process::Status
      process = Process.new("z3", ["-in", "-smt2"], input: :pipe, output: output, error: error)
      begin
        process.input.print(script)
        process.input.close
      rescue IO::Error
      end
      process.wait
    end

    # `query` as an SMT-LIB file of its own, for any solver: `unsat`
    # means the claim holds.
    def self.script(query : Query) : String
      String.build do |io|
        io << "(set-logic ALL)\n"
        problem(io, query)
        io << "(check-sat)\n"
      end
    end

    # The declarations and facts of `query`, and the claim negated.
    private def self.problem(io : IO, query : Query) : Nil
      query.declarations.each { |decl| io << decl << '\n' }
      query.facts.each { |fact| io << "(assert " << fact << ")\n" }
      io << "(assert (not " << query.claim << "))\n"
    end

    # The lines of one `get-value` answer or error, which may span lines.
    private def self.take_value(lines : Array(String)) : String
      text = lines.shift? || ""
      while text.count('(') > text.count(')') && (more = lines.shift?)
        text += " " + more.strip
      end
      text
    end

    private def self.parse_values(text : String) : Hash(String, String)
      values = {} of String => String
      text.scan(/\(([A-Za-z_][\w.!$]*) (\(- \d+\)|-?\d+|true|false)\)/) do |match|
        value = match[2].starts_with?("(- ") ? "-" + match[2][3..-2] : match[2]
        values[match[1]] = value
      end
      values
    end
  end
end
