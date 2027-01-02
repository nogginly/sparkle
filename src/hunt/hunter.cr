require "file_utils"
require "./writer"

module Sparkle::Hunt
  # Looks for a false proof: writes a random program, asks `sparkle prove`
  # about it, then runs it with every check on. A check that stops the
  # program where the report says `proved` is a false proof.
  class Hunter
    CALLS = 5
    INTS  = [0, 1, 2, 3, 4, 5, 7, -1, -2, -7, 6, 8, 10, 99, 100, Int32::MAX, Int32::MIN]

    # What one program came to: its clauses and checks proved, the runs made,
    # how many ended at a check, and each false proof found.
    record Result, proved : Int32, runs : Int32, stops : Int32, found : Array(String)

    def initialize(@sparkle : String, @dir : String, @runs : Int32 = 200)
    end

    # Hunts in the program of `seed`, left in `dir/seed` when it finds
    # something.
    def hunt(seed : Int32) : Result
      place = File.join(@dir, seed.to_s)
      FileUtils.mkdir_p(place)
      source = Writer.new(seed).write
      report, source = settled(place, source)
      verdicts = verdicts(report)
      result = tried(place, seed, source, verdicts)
      FileUtils.rm_rf(place) if result.found.empty?
      result
    end

    # The report and source once every clause left is proved. A clause that is
    # not would stop most runs before they reach the others. Those that rest
    # on one that is not proved stay until it is gone.
    private def settled(place : String, source : String) : {String, String}
      file = File.join(place, "main.spk")
      loop do
        File.write(file, source)
        report = sparkle(place, "prove")
        lines = source.lines
        found = verdicts(report)
        open = {Verdict::Open, Verdict::Assuming}.each do |verdict|
          places = found.select { |_, each| each == verdict }.keys.compact_map(&.split(':')[0].to_i?)
          places.select! { |line| clause?(lines[line - 1]) }
          break places unless places.empty?
        end
        return {report, source} unless open
        open.each { |line| lines[line - 1] = lines[line - 1].includes?("unreachable") ? "nil" : "" }
        source = lines.join('\n') + "\n"
      end
    end

    # What a report says of a check: not proved, proved on promises that are
    # not, or proved.
    enum Verdict
      Open
      Assuming
      Proved
    end

    private def clause?(line : String) : Bool
      line.lstrip.starts_with?("guarantees ") || line.lstrip.starts_with?("maintains ") || line.lstrip.starts_with?("modifies ") || line.lstrip.starts_with?("unreachable if ")
    end

    # The least that the report's lines about each check say. A check is named
    # as `key` names the one that stops a program: `line:col what`, or an
    # `expects` clause's text and method.
    private def verdicts(report : String) : Hash(String, Verdict)
      found = {} of String => Verdict
      note = ->(at : String, verdict : Verdict) { found[at] = {found[at]? || verdict, verdict}.min }
      report.each_line do |line|
        line.match(/\A  main\.spk:(\d+:\d+): /).try { |counter| note.call("#{counter[1]} overflow", Verdict::Open) }
        line.match(/\Amain\.spk:(\d+:\d+): not covered: /).try { |open| note.call("#{open[1]} clause", Verdict::Open) }
        match = line.match(/\Amain\.spk:(\d+:\d+): (.*): (proved|counterexample|not covered|unknown|trusted)\b(.*)/) || next
        what = match[2]
        at = what.starts_with?("expects ") ? what : "#{match[1]} #{{"overflow", "division by zero", "unreachable"}.find(&.== what) || "clause"}"
        verdict = match[3] != "proved" ? Verdict::Open : match[4].starts_with?(", assuming") ? Verdict::Assuming : Verdict::Proved
        note.call(at, verdict)
      end
      found
    end

    # The check that `said`, the line a stopped program prints, names.
    private def key(said : String) : String?
      match = said.match(/\Amain\.spk:(\d+:\d+): (.*)/) || return
      case match[2]
      when .includes?("overflow")         then "#{match[1]} overflow"
      when .includes?("division by zero") then "#{match[1]} division by zero"
      when .includes?("unreachable")      then "#{match[1]} unreachable"
      when /contract failed in (.*?): (expects .*)/
        "#{$2} of #{$1}"
      else "#{match[1]} clause"
      end
    end

    # The verdict of the clause that the check `name` is a part of: a clause
    # is proved only when computing it cannot stop the program.
    private def of_clause(name : String, source : String, verdicts : Hash(String, Verdict)) : Verdict?
      line, col = name.split(' ')[0].split(':').map { |each| each.to_i? || 0 }
      return unless source.lines[line - 1]?.try { |text| clause?(text) }
      at = (1..col).reverse_each.find { |each| verdicts.has_key?("#{line}:#{each} clause") }
      at && verdicts["#{line}:#{at} clause"]
    end

    private def tried(place : String, seed : Int32, source : String, verdicts : Hash(String, Verdict)) : Result
      sparkle(place, "build", ["-o", place])
      binary = Dir.children(place).map { |name| File.join(place, name) }.find { |path| File.file?(path) && File::Info.executable?(path) } || raise "seed #{seed}: no program was built"
      random = Random.new(seed)
      methods = source.scan(/if m == \d+/).size
      inputs = Array.new(@runs) { Array.new(CALLS) { [random.rand(methods), INTS.sample(random), random.rand(6)] }.flatten.map(&.to_s) }
      found, stops = {} of String => String, 0
      inputs.zip(ends(binary, inputs)).each do |args, said|
        next unless said
        stops += 1
        verdict = key(said).try { |name| verdicts.fetch(name) { of_clause(name, source, verdicts) } }
        next if verdict && !verdict.proved?
        found[said] ||= "#{said}\n    #{verdict ? "proved" : "not in the report"}; run with #{args.join(' ')}"
      end
      Result.new(verdicts.values.count(&.proved?), @runs, stops, found.values)
    end

    # How many runs are under way at once; each mostly waits.
    AT_ONCE = 16

    # What `binary` says when it stops at a check, for each of `inputs`; nil
    # when it ends well.
    private def ends(binary : String, inputs : Array(Array(String))) : Array(String?)
      said = Array(String?).new(inputs.size, nil)
      done = Channel(Nil).new
      AT_ONCE.times do |lane|
        spawn do
          lane.step(to: inputs.size - 1, by: AT_ONCE) do |i|
            err = IO::Memory.new
            status = Process.run(binary, inputs[i], error: err)
            said[i] = err.to_s.lines.first? || "stopped by #{status.exit_reason}" unless status.success?
          end
          done.send(nil)
        end
      end
      AT_ONCE.times { done.receive }
      said
    end

    private def sparkle(place : String, command : String, options = [] of String) : String
      output, err = IO::Memory.new, IO::Memory.new
      status = Process.run(@sparkle, [command, "."] + options, env: {"SPARKLE_SMALLEST_MS" => "0"}, chdir: place, output: output, error: err)
      refused = !status.success? && (command != "prove" || output.empty?)
      raise "#{place}: #{command} failed:\n#{err.to_s.lines.first(6).join('\n')}" if refused
      output.to_s
    end
  end
end
