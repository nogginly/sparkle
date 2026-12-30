require "./spec_helper"

include Sparkle

private def contracted(source : String, all : Bool = true) : Program
  program = Parser.parse(source)
  Contracts.support(program) if Contracts.apply(program, "main.spk", all: all)
  program
end

# Pins how clauses lower: `sparkle`, its contracts applied, lowers to the
# Pony `members` of one type, with the support declarations around them.
private def contract_rule(sparkle : String, pony : String, all : Bool = true) : Nil
  program = contracted(sparkle, all)
  full = program.items.any?(ContractSupport) ? SUPPORT_USES + pony + SUPPORT : pony
  lowers_as(program, sparkle, full, primed: Rules.primed_params([program]))
end

private def contract_error(source : String) : String
  contracted(source)
  raise "expected an error"
rescue e : ParseError
  "#{e.line}:#{e.col}: #{e.message}"
end

describe Contracts do
  describe "parsing" do
    it "reads clauses with their text and position" do
      source = <<-SPK
        class Account
          maintains @balance >= 0 # never negative

          @balance : Int64 = 0

          def ref withdraw(amount : Int64) : Int64
            expects amount > 0, amount <= @balance
            guarantees @balance == old(@balance) - amount,
              result == amount

            @balance -= amount
            amount
          end
        end
        SPK
      decl = Parser.parse(source).items[0].as(TypeDecl)
      decl.maintains.map { |clause| {clause.kind, clause.text, clause.line, clause.col} }.should eq [{"maintains", "@balance >= 0", 2, 13}]
      decl.methods.map(&.name).should eq ["new", "withdraw"]
      m = decl.methods[1]
      m.expects.map { |clause| {clause.text, clause.line, clause.col} }.should eq [{"amount > 0", 7, 13}, {"amount <= @balance", 7, 25}]
      m.guarantees.map { |clause| {clause.text, clause.line, clause.col} }.should eq [{"@balance == old(@balance) - amount", 8, 16}, {"result == amount", 9, 7}]
      m.guarantees[0].cond.as(Binary).left.should be_a IVarRef
      m.guarantees[0].cond.as(Binary).right.as(Binary).left.should be_a Old
      m.guarantees[1].cond.as(Binary).left.should be_a ResultRef
      m.body.try(&.size).should eq 2
    end

    it "leaves comments out of a clause's text" do
      source = "class A\n  maintains @a > 1 && # why\n    # more\n    @b < 3# tight\nend\n"
      Parser.parse(source).items[0].as(TypeDecl).maintains.map(&.text).should eq ["@a > 1 && @b < 3"]
    end

    it "reads old and result as names outside guarantees" do
      m = Parser.parse("class C\n  def f(old : U8) : U8\n    result = old\n    result\n  end\nend\n").items[0].as(TypeDecl).methods[0]
      m.body.try(&.first.as(Assign).value).should be_a Ident
    end

    it "rejects clauses out of place" do
      bad = {
        "class C\n  def f\n    x = 1\n    expects x > 0\n  end\nend\n"                                                                    => "4:5: `expects` must open a `def` or an `on`, before its body",
        "class C\n  def f\n    guarantees true\n    expects true\n  end\nend\n"                                                           => "4:5: `expects` must come before `guarantees`",
        "class C\n  @a : U8 = 0\n  maintains @a == 0\nend\n"                                                                              => "3:3: `maintains` must come before the fields and methods of class C",
        "class C\n  def f(x : U8)\n    expects old(x) > 0\n  end\nend\n"                                                                  => "3:13: `old` is only allowed in `guarantees` and `modifies`",
        "class C\n  maintains result\nend\n"                                                                                              => "2:13: `result` is only allowed in `guarantees` and `modifies`",
        "class C\n  def f\n    maintains true\n  end\nend\n"                                                                              => "3:5: `maintains` must open a type, before its fields and methods, or stand at the top level of a loop's or block's body",
        "class C\n  def f(a : Array(U8))\n    a.each do |x|\n      maintains x > 0\n    end\n  end\nend\n"                                => "4:17: a block's `maintains` cannot name its parameter `x`: it is checked before and after each run; to name it, write the `maintains` after the run's statements",
        "class C\n  def f(x : U8)\n    while true\n      maintains (x = 1) > 0\n    end\n  end\nend\n"                                    => "4:20: a contract cannot assign",
        "class C\n  def f(x : U8)\n    while true\n      maintains old(x) > 0\n    end\n  end\nend\n"                                     => "4:17: `old` is only allowed in `guarantees` and `modifies`",
        "class C\n  def f(x : U8)\n    expects x > 0 x\n  end\nend\n"                                                                     => "3:19: unexpected 'x'",
        "class C\n  def f(x : U8)\n    expects(x > 0, \"positive\")\n  end\nend\n"                                                        => "3:12: a clause is not a call: write `expects cond, cond`, without parentheses or a message; each condition is reported with its own text",
        "class C\n  def f(n : U8)\n    n.times do |i|\n      if i > 0\n        maintains i < n\n      end\n    end\n  end\nend\n"         => "5:9: `maintains` must open a type, before its fields and methods, or stand at the top level of a loop's or block's body",
        "class C\n  def f(n : U8)\n    n.times do |i|\n      next if i == 1\n      maintains i < n\n    end\n  end\nend\n"                => "4:7: `next` before a `maintains` skips its check: move the `maintains` above the `next`, or test the condition in an `if`",
        "class C\n  def f(n : U8)\n    while true\n      maintains n > 0\n      n\n      maintains n > 1\n    end\n  end\nend\n"          => "6:7: a body has one group of `maintains` lines: at its top, or after statements, not both",
        "class C\n  def f(n : U8)\n    while true\n      n\n      maintains n > 0\n      n\n      maintains n > 1\n    end\n  end\nend\n" => "7:7: a body has one group of `maintains` lines: at its top, or after statements, not both",
      }
      bad.each do |source, message|
        expect_raises(ParseError) { Parser.parse(source) }.try { |e| "#{e.line}:#{e.col}: #{e.message}" }.should eq message
      end
    end
  end

  describe "lowering" do
    it "wraps a method: checks around the renamed body" do
      contract_rule <<-SPK, <<-PONY
        class C
          @n : Int32 = 0

          def ref bump(by : Int32) : Int32
            expects by > 0
            guarantees result == old(@n) + by
            @n += by
            @n
          end
        end
        SPK
        class C
          var _n: I32 = 0

          new create() =>
            None

          fun ref bump(by: I32): I32 =>
            var spk_view: C box = this
            var spk_arg_by: box->I32 = by
            if not (spk_arg_by > 0) then _SpkContract.fail("main.spk:5:13: contract failed in C.bump: expects by > 0") end
            var spk_old_1 = spk_view._n
            _SpkContract.keep(spk_old_1)
            var spk_result = _spk_bump(by)
            var spk_result_view: box->I32 = spk_result
            if not (spk_result_view == (spk_old_1 + spk_arg_by)) then _SpkContract.fail("main.spk:6:16: contract failed in C.bump: guarantees result == old(@n) + by") end
            consume spk_result

          fun ref _spk_bump(by: I32): I32 =>
            _n = _n + by
            _n
        PONY
    end

    it "reads self, fields and calls on self through the box view" do
      contract_rule <<-SPK, <<-PONY
        class C(A : val)
          @items : Array(A) = [] of A

          def size : USize
            @items.size
          end

          def ref push(x : iso String)
            expects size < 3, self.size == @items.size
            @items.size
          end
        end
        SPK
        class C[A: Any val]
          var _items: Array[A] = Array[A].create()

          new create() =>
            None

          fun size(): USize =>
            _items.size

          fun ref push(x: String iso) =>
            var spk_view: C[A] box = this
            if not (spk_view.size() < 3) then _SpkContract.fail("main.spk:9:13: contract failed in C.push: expects size < 3") end
            if not (spk_view.size == spk_view._items.size) then _SpkContract.fail("main.spk:9:23: contract failed in C.push: expects self.size == @items.size") end
            _spk_push(consume x)

          fun ref _spk_push(x: String iso) =>
            _items.size
        PONY
    end

    it "checks a constructor before and after its body, and maintains after" do
      contract_rule <<-SPK, <<-PONY
        class C
          maintains @n >= 0

          @n : Int32

          def self.new(n : Int32)
            expects n > 0
            guarantees @n == n
            @n = n
          end

          def get : Int32
            @n
          end
        end
        SPK
        class C
          var _n: I32

          new create(n: I32) =>
            var spk_arg_n: box->I32 = n
            if not (spk_arg_n > 0) then _SpkContract.fail("main.spk:7:13: contract failed in C.new: expects n > 0") end
            _n = n
            var spk_view: C box = this
            if not (spk_view._n == spk_arg_n) then _SpkContract.fail("main.spk:8:16: contract failed in C.new: guarantees @n == n") end
            _spk_maintains("C.new")

          fun get(): I32 =>
            _n

          fun box _spk_maintains(spk_after: String) =>
            if not (_n >= 0) then _SpkContract.fail("main.spk:2:13: contract failed after " + spk_after.string() + ": maintains @n >= 0") end
        PONY
    end

    it "checks maintains after the default constructor of a type that has none" do
      contract_rule <<-SPK, <<-PONY
        class C
          maintains @n >= 1

          @n : Int32 = 0
        end
        SPK
        class C
          var _n: I32 = 0

          new create() =>
            _spk_maintains("C.new")

          fun box _spk_maintains(spk_after: String) =>
            if not (_n >= 1) then _SpkContract.fail("main.spk:2:13: contract failed after " + spk_after.string() + ": maintains @n >= 1") end
        PONY
    end

    it "checks a loop's maintains before each test of its condition" do
      contract_rule <<-SPK, <<-PONY
        class C
          @n : Int32 = 0

          def ref fill(k : Int32)
            until @n >= k
              maintains @n >= 0
              @n += 1
            end
            loop do
              maintains @n <= k
              break
            end
          end
        end
        SPK
        class C
          var _n: I32 = 0

          new create() => None

          fun ref fill(k: I32) =>
            while
              if not (_n >= 0) then _SpkContract.fail("main.spk:6:17: contract failed in C.fill: maintains @n >= 0") end
              (not (_n >= k))
            do
              _n = _n + 1
            end
            while
              if not (_n <= k) then _SpkContract.fail("main.spk:10:17: contract failed in C.fill: maintains @n <= k") end
              (true)
            do
              break
            end
        PONY
    end

    it "checks a block's maintains at the start and end of each run, and before its own next" do
      contract_rule <<-SPK, <<-PONY
        class C
          @n : Int32 = 0
          @items : Array(Int32) = [] of Int32

          def ref fill
            @items.each do |x|
              maintains @n >= 0
              next if x == 0
              @n += 1
            end
          end
        end
        SPK
        class C
          var _n: I32 = 0
          var _items: Array[I32] = Array[I32].create()

          new create() => None

          fun ref fill() =>
            for x in _items.values() do
              if not (_n >= 0) then _SpkContract.fail("main.spk:7:17: contract failed in C.fill: maintains @n >= 0") end
              if x == 0 then
                if not (_n >= 0) then _SpkContract.fail("main.spk:7:17: contract failed in C.fill: maintains @n >= 0") end
                continue
              end
              _n = _n + 1
              if not (_n >= 0) then _SpkContract.fail("main.spk:7:17: contract failed in C.fill: maintains @n >= 0") end
            end
        PONY
    end

    it "checks a checkpoint where it stands, naming the block's parameter, after a next in a nested block" do
      contract_rule <<-SPK, <<-PONY
        class C
          @n : U8 = 0
          @items : Array(U8) = [] of U8

          def ref fill(xs : Array(U8))
            xs.each do |x|
              @items.each do |y|
                next if y == 0
              end
              @n += 1
              maintains @n > x
              next if x == 2
            end
          end
        end
        SPK
        class C
          var _n: U8 = 0
          var _items: Array[U8] = Array[U8].create()

          new create() => None

          fun ref fill(xs: Array[U8]) =>
            for x in xs.values() do
              for y in _items.values() do
                if y == 0 then
                  continue
                end
              end
              _n = _n + 1
              if not (_n > x) then _SpkContract.fail("main.spk:11:17: contract failed in C.fill: maintains @n > x") end
              if x == 2 then
                continue
              end
            end
        PONY
    end

    it "checks maintains after public ref methods and message handlers only" do
      contract_rule <<-SPK, <<-PONY
        actor A
          maintains @n < 3

          @n : Int32 = 0

          on bump(by : Int32)
            expects by > 0
            @n += by
          end

          def ref _helper
            @n = 9
          end

          def peek : Int32
            @n
          end
        end
        SPK
        actor A
          var _n: I32 = 0

          new create() =>
            _spk_maintains("A.new")

          be bump(by: I32) =>
            var spk_view: A box = this
            var spk_arg_by: box->I32 = by
            if not (spk_arg_by > 0) then _SpkContract.fail("main.spk:7:13: contract failed in A.bump: expects by > 0") end
            _spk_bump(by)
            _spk_maintains("A.bump")

          fun ref _spk_bump(by: I32) =>
            _n = _n + by

          fun ref _helper() =>
            _n = 9

          fun peek(): I32 =>
            _n

          fun box _spk_maintains(spk_after: String) =>
            if not (_n < 3) then _SpkContract.fail("main.spk:2:13: contract failed after " + spk_after.string() + ": maintains @n < 3") end
        PONY
    end

    it "keeps only expects when not all clauses are kept" do
      contract_rule <<-SPK, <<-PONY, all: false
        class C
          maintains @n >= 0

          @n : Int32 = 0

          def ref set(n : Int32)
            guarantees @n == n
            @n = n
          end
        end
        SPK
        class C
          var _n: I32 = 0

          new create() =>
            None

          fun ref set(n: I32) =>
            _n = n
        PONY
    end

    it "wraps a partial method and calls its body as partial" do
      contract_rule <<-SPK, <<-PONY
        class C
          @items : Array(U8) = [] of U8

          def ref pop! : U8
            expects @items.size > 0
            @items.pop!
          end
        end
        SPK
        class C
          var _items: Array[U8] = Array[U8].create()

          new create() =>
            None

          fun ref pop(): U8 ? =>
            var spk_view: C box = this
            if not (spk_view._items.size > 0) then _SpkContract.fail("main.spk:5:13: contract failed in C.pop!: expects @items.size > 0") end
            var spk_result = _spk_pop()?
            consume spk_result

          fun ref _spk_pop(): U8 ? =>
            _items.pop()?
        PONY
    end

    it "checks maintains when a method raises, before the error goes on" do
      contract_rule(<<-SPK, <<-PONY)
        class C
          maintains @n < 9

          @n : U8 = 0

          def ref set!(n : U8) : U8
            @n = n
            raise if n == 3
            n
          end
        end
        SPK
        class C
          var _n: U8 = 0

          new create() =>
            _spk_maintains("C.new")

          fun ref set(n: U8): U8 ? =>
            var spk_result =
              try
                _spk_set(n)?
              else
                _spk_maintains("C.set!")
                error
              end
            _spk_maintains("C.set!")
            consume spk_result

          fun ref _spk_set(n: U8): U8 ? =>
            _n = n
            if n == 3 then
              error
            end
            n

          fun box _spk_maintains(spk_after: String) =>
            if not (_n < 9) then _SpkContract.fail("main.spk:2:13: contract failed after " + spk_after.string() + ": maintains @n < 9") end
        PONY
    end

    it "calls the type's own methods on the read-only view" do
      source = "class C\n  @n : I32 = 0\n\n  def ok(n : I32) : Bool\n    n > 0\n  end\n\n  def ref f(n : I32) : I32\n    expects ok(n)\n    guarantees ok(@n), self.ok(result)\n    @n = n\n  end\nend\n"
      calls = [] of String
      contracted(source).items.select(TypeDecl).flat_map(&.methods).flat_map { |method| method.body || [] of Expr }.each do |stmt|
        Walk.find(stmt) do |e|
          calls << "#{e.recv.as?(Ident).try(&.name)}.#{e.name}" if e.is_a?(Call) && e.name == "ok"
          false
        end
      end
      calls.should eq ["spk_view.ok", "spk_view.ok", "spk_view.ok"]
    end
  end

  describe "errors" do
    it "rejects clauses it cannot check yet, or that cannot hold" do
      contract_error("class C\n  def each\n    expects true\n    yield 1\n  end\nend\n").should eq "3:13: clauses on a yielding method are not supported yet"
      contract_error("interface T\n  abstract def tag f\n    expects true\nend\n").should eq "3:13: clauses on a `tag` method are not supported yet"
      contract_error("interface tag T\n  abstract on f(n : U8)\n    guarantees n > 1\nend\n").should eq "3:16: a message handler cannot have `guarantees`: no caller sees its end"
      contract_error("interface T\n  abstract def f\n    guarantees result\nend\n").should eq "3:16: `result` in a method that returns nothing"
      contract_error("class C\n  def tag f\n    expects true\n  end\nend\n").should eq "3:13: clauses on a `tag` method are not supported yet"
      contract_error("actor A\n  on go(x : U8)\n    guarantees x == 1\n  end\nend\n").should eq "3:16: a message handler cannot have `guarantees`: no caller sees its end"
      contract_error("class C\n  def ref f(x : U8)\n    guarantees result == 1\n  end\nend\n").should eq "3:16: `result` in a method that returns nothing"
      contract_error("primitive P\n  maintains true\nend\n").should eq "2:13: `maintains` is not supported in a primitive yet"
      contract_error("class C\n  @n : U8 = 0\n  def self.new(n : U8)\n    expects @n == 0\n  end\nend\n").should eq "4:13: a constructor's `expects` can only read its arguments"
      contract_error("class C\n  @n : U8 = 0\n  def self.new(n : U8)\n    guarantees @n == old(@n)\n  end\nend\n").should eq "4:16: `old` cannot be used in a constructor's `guarantees`"
      contract_error("class C\n  @n : U8 = 0\n  def self.new(n : U8)\n    guarantees @n == n\n    return\n  end\nend\n").should eq "5:5: `return` in a constructor with contracts is not supported yet"
    end
  end
end
