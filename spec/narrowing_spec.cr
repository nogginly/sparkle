require "./spec_helper"

include Sparkle

private NARROWING_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

# Checks `body` as the statements of `Main.new`, after `extra` declarations.
private def check_main(body : String, extra : String = "") : {Int32, String}
  dir = File.tempname("narrowing")
  Dir.mkdir_p(dir)
  source = extra + "actor Main\n  def self.new(env : Env)\n" + body.lines(chomp: false).map { |line| "    #{line}" }.join + "  end\nend\n"
  File.write(File.join(dir, "main.spk"), source)
  err = IO::Memory.new
  {Driver.check(dir, err), err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

# Builds and runs `body` as the statements of `Main.new`.
private def run_main(body : String, extra : String = "") : {Int32, String}
  dir = File.tempname("narrowing")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), extra + "actor Main\n  def self.new(env : Env)\n" + body.lines(chomp: false).map { |line| "    #{line}" }.join + "  end\nend\n")
  err = IO::Memory.new
  code, binary = Driver.build(dir, File.join(dir, "bin"), err)
  return {code, err.to_s} unless code == 0
  stdout = IO::Memory.new
  status = Process.run(binary || raise("no binary"), output: stdout, error: err)
  {status.exit_code, status.success? ? stdout.to_s : err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Narrowing do
  if NARROWING_PONYC.nil?
    pending "narrows optionals (ponyc not found)"
  else
    it "rejects a condition that is neither a Bool nor an optional" do
      code, text = check_main("n : Int64 = 1\nif n\n  env.out <~ print(\"x\")\nend\n")
      code.should eq 1
      text.should contain "a condition needs a `Bool` or an optional, and `n` is `Int64`"
    end

    it "gives a missing or nil element its default, in chains and with jumps" do
      code, text = run_main(<<-'SPK')
        xs = [1.5, 2.5]
        env.out <~ print("#{xs[0]? || 9.0} #{xs[5]? || 9.0} #{xs[5]? || xs[6]? || xs[1]? || 4.0} #{(xs[5]? || xs[1]?) || 4.0}")
        ns = [1, nil] of Int32?
        env.out <~ print("#{ns[0]? || 7} #{ns[1]? || 7} #{ns[2]? || 7}")
        h = {"a" => nil, "b" => 3} of String => Int32?
        k = {"a" => 1_i64}
        env.out <~ print("#{h["a"]? || 7} #{h["b"]? || 7} #{k["a"]? || 7} #{k["b"]? || 7}")
        ts = [{1, "x"}] of {Int32, String}
        env.out <~ print("#{ts[0]? || {0, "none"}} #{ts[1]? || {0, "none"}}")
        xs.size.times do |i|
          v = xs[i + 1]? || next
          env.out <~ print("v #{v}")
        end
        w = xs[7]? || return
        env.out <~ print("never #{w}")
        SPK
      code.should eq(0), text
      text.should eq "1.5 9.0 2.5 2.5\n1 7 7\n7 3 1 7\n{1, \"x\"} {0, \"none\"}\nv 2.5\n"
    end

    it "narrows after a guard with several tests" do
      code, text = run_main(<<-'SPK')
        xs = [1, 5] of UInt64
        n = 3
        lo = xs[0]?
        hi = xs[1]?
        q = xs[7]?
        return unless lo && hi && hi > lo
        env.out <~ print("#{hi - lo}")
        if lo.nil? || n > 5 || xs[1]?.nil?
          return
        end
        return unless (a = xs[0]?) && (b = xs[1]?)
        return unless c = xs[1]?
        env.out <~ print("#{b - a} #{c + lo}")
        if q.nil? || hi.nil?
          env.out <~ print("nil")
        else
          env.out <~ print("#{q + hi}")
        end
        return if !lo || q.nil?
        env.out <~ print("never #{q + 1}")
        SPK
      code.should eq(0), text
      text.should eq "4\n4 6\nnil\n"
    end

    it "gives a local assigned from a narrowed one its narrowed type" do
      code, text = run_main(<<-'SPK')
        xs = [0, 7] of Int64
        2.times do
          env.out <~ print("next")
          b = xs.pop?
          c = xs.first?
          if b
            top = b
            pair = {top, 1}
            if top == 0
              env.out <~ print("zero")
            else
              env.out <~ print("#{top} #{pair}")
            end
          end
          next unless c
          low = c
          env.out <~ print(low == 0 ? "last #{low}" : "more")
        end
        SPK
      code.should eq(0), text
      text.should eq "next\n7 {7, 1}\nlast 0\nnext\nzero\n"
    end

    it "gives the numbers of a mixed tuple their types" do
      code, text = run_main(<<-'SPK')
        x = "a"
        t = {x, 1}
        u = {x, 1 + 2, 2.5, {1, x}, -3}
        t = {x, 9}
        v : {String, UInt8} = {x, 7}
        env.out <~ print("#{t} #{u} #{v}")
        SPK
      code.should eq(0), text
      text.should eq "{\"a\", 9} {\"a\", 3, 2.5, {1, \"a\"}, -3} {\"a\", 7}\n"
    end

    it "narrows a local assigned inside a loop or a branch from what its condition reads" do
      code, text = run_main(<<-'SPK')
        xs = [5, 7]
        i : USize = 0
        while i < 2
          n = xs[i]?
          env.out <~ print("while #{n + 1}") if n
          i += 1
        end
        until i == 0
          i -= 1
          n = xs[i]?
          if n && n > 6
            env.out <~ print("until #{n}")
          end
        end
        unless i > 0 && i < 9
          m = xs[i]?
          if m
            env.out <~ print("unless #{m * 2}")
          end
        end
        if (i == 0 && xs.size > 1) || i == 5
          m = xs[i]?
          env.out <~ print("or #{m - 1}") if m
        end
        SPK
      code.should eq(0), text
      text.should eq "while 6\nwhile 8\nuntil 7\nunless 10\nor 4\n"
    end

    it "gives nil for a chain whose first part is nil, and tests it so" do
      code, text = run_main(<<-'SPK')
        xs = [5]
        a = xs[1]?
        b = xs[0]?
        c = xs[0]?
        x = a && b
        y = b && c
        env.out <~ print(x ? "bad" : "x")
        env.out <~ print("y #{y + 1}") if y
        env.out <~ print("unless") unless a && b
        env.out <~ print("bad") unless b && c
        env.out <~ print(!(a && b) ? "not" : "bad")
        env.out <~ print(!(b && c) ? "bad" : "both")
        if a && b || b && c
          env.out <~ print("or")
        end
        env.out <~ print("#{a && 5} #{b && 7} #{(a && b) || 9} #{b && c && a} #{b && b > 3} #{a && a > 3}")
        SPK
      code.should eq(0), text
      text.should eq "x\ny 6\nunless\nnot\nboth\nor\nnil 7 9 nil true false\n"
    end

    it "rejects a condition on a union that has Bool among other types" do
      code, text = run_main("u : (Bool | Int64)? = false\nif u\n  env.out <~ print(\"bad\")\nend\n")
      code.should_not eq(0)
      text.should contain "a condition on `(Bool | Int64)?` is ambiguous"
    end

    it "narrows in a case without a subject" do
      code, text = run_main(<<-'SPK')
        ["+", "7", "x"].each do |word|
          case
          when word == "+", word == "-"
            env.out <~ print("sign")
          when n = (word.i64! rescue nil)
            env.out <~ print("#{n + 1}")
          else env.out <~ print("unknown")
          end
        end
        k = 3
        env.out <~ print(case when k > 2 then "big" else "small" end)
        SPK
      code.should eq(0), text
      text.should eq "sign\n8\nunknown\nbig\n"
    end

    it "makes no optional for a default, when the elements are numbers that cannot be nil" do
      {"Int64" => false, "Int64?" => true, "String" => true}.each do |element, optional|
        dir = File.tempname("narrowing")
        Dir.mkdir_p(dir)
        begin
          File.write(File.join(dir, "main.spk"), "primitive P\n  def f(xs : Array(#{element}), d : #{element.rchop('?')}) : #{element.rchop('?')}\n    xs[0]? || d\n  end\nend\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
          err = IO::Memory.new
          _, tree = Driver.tree_text(dir, err)
          err.to_s.should eq ""
          (tree || "").includes?("(match").should eq optional
        ensure
          FileUtils.rm_rf(dir)
        end
      end
    end

    it "rejects a default where the element is a type parameter that may be an optional" do
      code, text = check_main("n = Cell(Int32?).new([nil]).first(8)\n", "class Cell(A)\n  @xs : Array(A)\n\n  def self.new(xs : Array(A))\n    @xs = xs\n  end\n\n  def ref first(d : A) : A\n    @xs[0]? || d\n  end\nend\n\n")
      code.should eq 1
      text.should contain "main.spk:9:5: `A` may itself be an optional, so a missing value cannot be told from a `nil` one here: use the form that fails, as in `a[i]! rescue d`"
    end

    it "rejects a Bool? condition as ambiguous" do
      code, text = check_main("n : Bool? = true\nif n\n  env.out <~ print(\"x\")\nend\n")
      code.should eq 1
      text.should contain "a `Bool?` condition is ambiguous: compare it, as in `x == true`"
    end

    it "does not narrow a field tested with if @v" do
      code, text = check_main("env.out <~ print(\"\#{Box.new.get}\")\n", <<-SPK + "\n")
        class Box
          @v : Int64? = 3

          def get : Int64
            if @v
              @v + 1
            else
              0
            end
          end
        end
        SPK
      code.should eq 1
      text.should contain "couldn't find 'add' in 'Nil'"
    end

    it "ends narrowing when the narrowed local is assigned" do
      code, text = check_main("x : Int64? = 3\nif x\n  x = 10\n  env.out <~ print(\"\#{x + 1}\")\nend\n")
      code.should eq 1
      text.should contain "couldn't find 'add' in 'Nil'"
    end

    it "says once that a value may be nil, and what to do" do
      code, text = check_main("x = [1][0]?\nif x >= 48\n  env.out <~ print(\"\#{x.abs}\")\nend\n")
      code.should eq 1
      text.should contain "this may be `nil`, which has no `>=`: check it first, as in `if v = xs[0]?`, or give a default, as in `(xs[0]? || 0)`"
      text.should contain "which has no `abs`"
      text.scan("couldn't find").size.should eq 2
    end

    it "shows a narrowed name as written in an error" do
      code, text = check_main("x : Int64? = 3\nif x\n  x.no_such_method\nend\n")
      code.should eq 1
      text.should contain "x"
      text.should_not contain "spk_n"
    end

    it "narrows the rest of the block after a guard clause in block form" do
      code, text = run_main("x : Int64? = 3\nif x.nil?\n  env.out <~ print(\"none\")\n  return\nend\nenv.out <~ print(\"\#{x + 1}\")\n")
      code.should eq(0), text
      text.should eq "4\n"
    end

    it "accepts try with an & method argument" do
      code, text = run_main("x : Int64? = -5\nenv.out <~ print(\"\#{x.try(&.abs)}\")\n")
      code.should eq(0), text
      text.should eq "5\n"
    end

    it "shifts and pops an array, giving nil when it is empty" do
      code, text = run_main("queue = [1, 2, 3]\nwhile job = queue.shift?\n  env.out <~ print(\"job \#{job}\")\nend\nempty = [] of Int64\nenv.out <~ print(\"\#{empty.pop?} \#{empty.shift?}\")\nmore = [4, 5]\nenv.out <~ print(\"\#{more.pop?} \#{more.size}\")\n")
      code.should eq(0), text
      text.should eq "job 1\njob 2\njob 3\nnil nil\n5 1\n"
    end

    it "narrows a while with && each turn, up to the assignment that advances it" do
      list = "class Node\n  @value : Int64\n  @following : Node?\n\n  def self.new(value : Int64, following : Node? = nil)\n    @value = value\n    @following = following\n  end\n\n  def value : Int64\n    @value\n  end\n  def following : this->Node?\n    @following\n  end\nend\n\n"
      body = "list = Node.new(1, Node.new(2, Node.new(7, Node.new(3))))\ncurrent : Node? = list\nwhile current && current.value < 4\n  env.out <~ print(\"at \#{current.value}\")\n  current = current.following\nend\nn : Int64? = 3\nwhile n && n > 0\n  env.out <~ print(\"n \#{n}\")\n  n = n > 1 ? n - 1 : nil\nend\n"
      code, text = run_main(body, list)
      code.should eq(0), text
      text.should eq "at 1\nat 2\nn 3\nn 2\nn 1\n"
    end

    it "reports a condition's type once a bare method call is settled, not as a function" do
      code, text = run_main("xs = [1, 2].map { |x| x * 2 }\nn = xs.size\nif n\n  env.out <~ print(\"x\")\nend\n")
      code.should_not eq(0)
      text.should contain "a condition needs a `Bool` or an optional, and `n` is `USize`"
      text.should contain "main.spk:5:"
    end

    it "gives x || d for any optional x, evaluated once, with a jump as d" do
      box = "class Box\n  @inner : Int64? = nil\n\n  def maybe : Int64?\n    nil\n  end\n\n  def ref take(queue : Array(Int64)) : Int64\n    job = queue.shift? || return -1\n    job\n  end\n\n  def inner_or(d : Int64) : Int64\n    @inner || d\n  end\nend\n\n"
      body = "queue = [1, 2] of Int64\na = queue.first? || 5\nb = Box.new.maybe || 6\nbox = Box.new\nc = box.take(queue)\nd = box.take([] of Int64)\nenv.out <~ print(\"\#{a} \#{b} \#{c} \#{d} \#{box.inner_or(9)} \#{queue.size}\")\n[3, 4].each do |x|\n  y = queue.shift? || next\n  env.out <~ print(\"\#{x} \#{y}\")\nend\n"
      code, text = run_main(body, box)
      code.should eq(0), text
      text.should eq "1 6 1 -1 9 1\n3 2\n"
    end

    it "narrows a leading v = expr term of an && chain in if, elsif and while, in order" do
      body = "queue = [5, 7, 1, 9] of Int64\nready = false\nif (v = queue.shift?) && (w = queue.shift?) && v < w\n  env.out <~ print(\"\#{v} < \#{w}\")\nend\nif ready\n  env.out <~ print(\"ready\")\nelsif (v = queue.shift?) && v > 6\n  env.out <~ print(\"big \#{v}\")\nelse\n  env.out <~ print(\"small\")\nend\nwhile (v = queue.shift?) && v > 6\n  env.out <~ print(\"took \#{v}\")\nend\nenv.out <~ print(\"left \#{queue.size}\")\n"
      code, text = run_main(body)
      code.should eq(0), text
      text.should eq "5 < 7\nsmall\ntook 9\nleft 0\n"
    end

    it "narrows unless with an && chain, in the condition and in its else branch" do
      body = "queue = [5, 7] of Int64\nx = queue.first?\nunless x && x > 6\n  env.out <~ print(\"small\")\nend\nunless (v = queue.shift?) && v > 4\n  env.out <~ print(\"not big\")\nelse\n  env.out <~ print(\"big \#{v + 1}\")\nend\n"
      code, text = run_main(body)
      code.should eq(0), text
      text.should eq "small\nbig 6\n"
    end

    it "rejects a v = expr term after another term when a later term reads v" do
      code, text = check_main("queue = [5] of Int64\nready = false\nif ready && (v = queue.shift?) && v > 0\n  env.out <~ print(\"x\")\nend\n")
      code.should eq 1
      text.should contain "main.spk:5:18: to narrow `v`, put `v = …` first in the `&&` chain"
    end

    it "waits for a yielding call to be copied before typing the local it is assigned to" do
      keep = "primitive Keep\n  def upto(xs : Array(Int32), stop : Int32) : Array(Int32)\n    ys = Array(Int32).new\n    xs.each do |x|\n      yield x\n      ys << x\n    end\n    ys\n  end\nend\n\n"
      body = "[0, -9].each do |stop|\n  ys = Keep.upto([1, 2, -3], stop) do |x|\n    break if x < stop\n  end\n  if ys\n    env.out <~ print(\"kept \#{ys.size}\")\n  else\n    env.out <~ print(\"stopped early\")\n  end\n  n = (ys || [] of Int32).size\n  env.out <~ print(\"\#{n}\")\nend\n"
      code, text = run_main(body, keep)
      code.should eq(0), text
      text.should eq "stopped early\n0\nkept 3\n3\n"
    end

    it "narrows an optional whose type is written as an alias" do
      run_main("n : Name = \"a\"\nif n\n  env.out <~ print(n + \"b\")\nend\n", "alias Name = String?\n").should eq({0, "ab\n"})
    end

    it "assigns in an && chain whose value is used, before the parts that read it" do
      extra = <<-SPK
        enum St
          Ready
          Done
        end
        class C
          @h : Hash(String, St) = {"a" => St::Ready, "b" => St::Done} of String => St
          @n : Hash(String, Int64) = {"a" => 5_i64} of String => Int64
          def ready?(k : String) : Bool
            (s = @h[k]?) && s == St::Ready
          end
          def both(k : String) : Bool
            ok = k != "z" && (s = @h[k]?) && (n = @n[k]?) && s == St::Ready && n > 4
            ok
          end
          def either(k : String) : Bool
            if ((s = @h[k]?) && s == St::Done) || k == "q"
              true
            else
              false
            end
          end
          def count : USize
            ["a", "b", "c"].count { |k| (s = @h[k]?) && s == St::Ready }
          end
          def value(k : String) : Int64?
            (n = @n[k]?) && n + 1
          end
        end

        SPK
      body = <<-'SPK'
        c = C.new
        env.out <~ print("#{c.ready?("a")} #{c.ready?("b")} #{c.ready?("c")}")
        env.out <~ print("#{c.both("a")} #{c.both("b")} #{c.both("z")}")
        env.out <~ print("#{c.either("a")} #{c.either("b")} #{c.either("q")}")
        env.out <~ print("#{c.count} #{c.value("a")} #{c.value("b")}")

        SPK
      run_main(body, extra).should eq({0, "true false false\ntrue false false\nfalse true true\n1 6 nil\n"})
    end

    it "tests what is not a local with unless and nil?" do
      extra = <<-SPK
        class C
          @x : Int64? = nil
          @t : {Int64?, Int64} = {4, 5}
          def f : Int32
            unless @x.nil?
              return 1
            end
            unless @t[0].nil?
              return 2
            end
            3
          end
        end

        SPK
      run_main("env.out <~ print(\"\#{C.new.f}\")\n", extra).should eq({0, "2\n"})
    end
  end

  it "gives a Bool for a test for nil that leads an ||" do
    run_main(<<-'SPK').should eq({0, "true false true false d x\n"})
      s = "ab"
      none : String? = nil
      some : String? = "x"
      off = false
      held = !s[1]?.nil? || off
      past = !(s[9]?.nil?) || off
      either = !none.nil? || !some.nil?
      twice = !!some.nil? || off
      env.out <~ print("#{held} #{past} #{either} #{twice} #{none || "d"} #{(some) || "d"}")
      SPK
  end

  it "tests each side of an || that decides a condition" do
    run_main(<<-'SPK').should eq({0, "x either|x and|x late|x until|x value|nil not|nil late|nil none\n"})
      names = ["x"]
      shown = [] of String
      2.times do |i|
        e = names[i]?
        off = i > 5
        shown << "#{e} either" if e || off
        shown << "#{e} and" if i == 0 && (off || e)
        shown << "#{e} not" if !(e || off)
        shown << "#{e} late" if off || i == 1 || names[i]?
        until e || off
          break
        end
        shown << (e || off ? "#{e} until" : "#{e} none")
        shown << "#{e} value" if (e || "z") == "x"
      end
      env.out <~ print("|".join(shown.values))
      SPK
  end

  it "keeps the assignment in (v = x) || d and in !(v = x)" do
    run_main(<<-'SPK').should eq({0, "b b z|nil z|a true|a in|nil out\n"})
      names = ["a", "b"]
      v : String? = nil
      w = (v = names[1]?) || "z"
      env.out <~ write("#{v} #{w} z|")
      w = (v = names[7]?) || "z"
      env.out <~ write("#{v} #{w}|")
      held = !!(v = names[0]?)
      env.out <~ write("#{v} #{held}|")
      if (v = names[0]?) || names.empty?
        env.out <~ write("#{v} in|")
      end
      unless (v = names[7]?) || names.empty?
        env.out <~ print("#{v} out")
      end
      SPK
  end

  it "keeps the assignment to a field in (@v = x) || d" do
    extra = "class C\n  @v : String? = nil\n\n  def ref f(s : String?) : String\n    w = (@v = s) || \"none\"\n    \"\#{w} \#{@v}\"\n  end\nend\n\n"
    run_main("c = C.new\nenv.out <~ print(\"\#{c.f(\"s\")} \#{c.f(nil)}\")\n", extra).should eq({0, "s s none nil\n"})
  end

  it "narrows after a comparison with nil, as after nil?" do
    extra = <<-'SPK'
      class Show
        def self.all(x : String?, n : Int64?, b : Bool?) : String
          shown = "#{x == nil || x.size > 2} #{nil != x && x.size > 2} #{b != nil && b == false}"
          unless n == nil
            shown = "#{shown} n#{n + 1}"
          end
          size = x == nil ? 0 : x.size.to_i32
          return "#{shown} #{size}" if x == nil || n == nil
          "#{shown} #{size} #{x.size.to_i64 + n}"
        end
      end


      SPK
    run_main("env.out <~ print(Show.all(\"abc\", 4, false) + \"|\" + Show.all(nil, 4, nil) + \"|\" + Show.all(\"a\", nil, true))\n", extra)
      .should eq({0, "true true true n5 3 7|true false false n5 0|false false false 1\n"})
  end

  it "drops a default that a narrowed local does not need" do
    extra = <<-'SPK'
      class Show
        def self.all(x : String?, n : Int64?) : String
          first = x.nil? || (x || "").size > 2
          return "#{first} none" unless n
          "#{first} #{(n || 0) + 1}"
        end
      end


      SPK
    run_main("env.out <~ print(Show.all(\"a\", 4) + \"|\" + Show.all(nil, nil))\n", extra).should eq({0, "false 5|true none\n"})
  end
end
