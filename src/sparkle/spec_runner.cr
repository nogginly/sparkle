require "./specs"

module Sparkle
  # Runs the examples of a compiled spec program, each in a process of its
  # own, since a broken contract stops the process it happens in.
  class SpecRunner
    # How an example ended: what went wrong, if anything, and what the
    # example printed.
    record Outcome, problem : String?, output : String = ""

    TIMEOUT = 10.seconds
    WIDTH   = 5

    def initialize(@binary : String, @timeout : Time::Span = TIMEOUT, @jobs : Int32 = Math.max(System.cpu_count.to_i, 1))
    end

    # Runs `examples`, by their numbers, and prints a mark for each in order,
    # then the failures and a count. Returns the exit code, 1 when any fails.
    def run(examples : Array({Int32, Specs::Example}), output : IO) : Int32
      started = Time.instant
      outcomes = outcomes(examples, output)
      output << "\n"
      failed = examples.zip(outcomes).select { |_, outcome| outcome.problem }
      failed.each_with_index(1) { |((_, example), outcome), i| describe(example, outcome, i, output) }
      output << "\nFinished in " << (Time.instant - started).total_seconds.round(2) << " seconds\n"
      pending = examples.count { |_, example| example.pending }
      output << examples.size << (examples.size == 1 ? " example, " : " examples, ") << failed.size << (failed.size == 1 ? " failure" : " failures")
      output << ", " << pending << " pending" if pending > 0
      output << "\n"
      unless failed.empty?
        output << "\nTo run one again:\n"
        failed.each { |(_, example), _| output << "sparkle spec " << example.file << ':' << example.line << " # " << example.name << '\n' }
      end
      failed.empty? ? 0 : 1
    end

    private def outcomes(examples : Array({Int32, Specs::Example}), output : IO) : Array(Outcome)
      waiting = Channel(Int32).new(examples.size)
      examples.each_index { |i| waiting.send(i) }
      waiting.close
      finished = Channel({Int32, Outcome}).new
      Math.min(@jobs, examples.size).times do
        spawn do
          while i = waiting.receive?
            number, example = examples[i]
            finished.send({i, example.pending ? Outcome.new(nil) : attempt(number, example)})
          end
        end
      end
      outcomes = Array(Outcome?).new(examples.size, nil)
      shown = 0
      examples.size.times do
        i, outcome = finished.receive
        outcomes[i] = outcome
        while shown < outcomes.size && (ready = outcomes[shown])
          output << (examples[shown][1].pending ? '*' : ready.problem ? 'F' : '.')
          output.flush
          shown += 1
        end
      end
      outcomes.compact
    end

    private def attempt(number : Int32, example : Specs::Example) : Outcome
      stdout, stderr = IO::Memory.new, IO::Memory.new
      process = Process.new(@binary, [number.to_s], output: stdout, error: stderr)
      ended = Channel(Process::Status).new(1)
      spawn { ended.send(process.wait) }
      select
      when status = ended.receive
        judge(example, status, stdout.to_s, stderr.to_s)
      when timeout(@timeout)
        process.terminate(graceful: false)
        ended.receive
        Outcome.new("still running after #{@timeout.total_seconds.format(decimal_places: 1, only_significant: true)} seconds", stdout.to_s + stderr.to_s)
      end
    end

    private def judge(example : Specs::Example, status : Process::Status, stdout : String, stderr : String) : Outcome
      told = stderr.lines
      done = !told.delete(Specs::DONE).nil?
      code = status.exit_code?
      if text = example.stops
        wanted = "expected the program to stop#{" with \"#{text}\"" unless text.empty?}"
        return Outcome.new("#{wanted}, but it did not stop", stdout + told.join('\n')) if code == 0
        return Outcome.new(nil) if code && told.any?(&.includes?(text))
        return Outcome.new("#{wanted}, but it stopped with:\n#{told.pop? || ending(status)}", stdout + told.join('\n'))
      end
      if code == 0
        return Outcome.new(nil) if done || !example.done
        return Outcome.new("it ended before `done <~ ready` was posted", stdout + told.join('\n'))
      end
      Outcome.new(told.pop? || ending(status), stdout + told.join('\n'))
    end

    private def ending(status : Process::Status) : String
      (code = status.exit_code?) ? "the program exited with #{code}" : "the program crashed (#{status.exit_signal?})"
    end

    private def describe(example : Specs::Example, outcome : Outcome, number : Int32, output : IO) : Nil
      output << "\n  " << number << ") " << example.name << '\n'
      indent(outcome.problem || "", output)
      return if outcome.output.blank?
      output << '\n'
      output << " " * WIDTH << "It printed:\n"
      indent(outcome.output.rstrip, output, WIDTH + 2)
    end

    private def indent(text : String, output : IO, width : Int32 = WIDTH) : Nil
      text.each_line { |line| output << " " * width << line << '\n' }
    end
  end
end
