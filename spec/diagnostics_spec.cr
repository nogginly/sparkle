require "./spec_helper"

include Sparkle

private DIAGNOSTICS_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

# Checks the program `source`, returning the exit code and the errors.
private def check_source(source : String) : {Int32, String}
  dir = File.tempname("diagnostics")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), source)
  err = IO::Memory.new
  {Driver.check(dir, err), err.to_s.gsub(dir, "DIR")}
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Diagnostics do
  if DIAGNOSTICS_PONYC
    it "says how to fix a block with two parameters given a value that is not a tuple" do
      code, text = check_source("primitive One\n  def each_one(xs : Array(Int32))\n    xs.each do |x|\n      yield x\n    end\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n    One.each_one([1]) do |a, b|\n      env.out <~ print(\"\#{a}\")\n    end\n  end\nend\n")
      code.should eq 1
      text.should contain "main.spk:11:5: couldn't find '_1' in 'Int32'"
      text.should contain "the block names 2 parameters, which take a tuple apart, and is given an `Int32`: name one parameter, or yield a tuple"
    end

    it "says that a parameter cannot be assigned" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    env.out <~ print(\"\#{f(1)}\")\n  end\n\n  def f(n : Int32) : Int32\n    n += 1\n    n\n  end\nend\n")
      code.should eq 1
      text.should contain "main.spk:7:5: `n` is a parameter, which keeps its value: assign a local of another name, as in `next_n = n`"
    end

    it "holds text with a value in it as `val`" do
      check_source(<<-'SPK').should eq({0, ""})
        class Name
          def self.new(text : String)
          end
        end

        actor Main
          def self.new(env : Env)
            n = 3
            line = "a #{n}"
            Name.new(line)
            either = n > 2 ? "a #{n}" : "b"
            Name.new(either)
            lines = ["a #{n}"]
            lines << line
            unique : iso String = "a #{n}"
            unique.append("b")
            env.out <~ print(consume unique)
          end
        end
        SPK
    end

    it "says what to write for a lookup in a clause that can fail" do
      code, text = check_source("class C\n  @xs : Array(Int32) = [1]\n\n  def ref first : Int32\n    guarantees result == old(@xs[0]!)\n    1\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n    C.new.first\n  end\nend\n")
      code.should eq 1
      text.should contain "a clause cannot use a call that can fail: in place of `xs[i]!` write `xs[i]?`, which is `nil` where there is no such element"
      text.should contain "main.spk:5:30"
      text.should_not contain "its name must end in"
    end

    it "gives the numbers of an array that `recover` ends in their default type" do
      check_source("actor Main\n  def self.new(env : Env)\n    xs = recover iso do\n      [3, 1]\n    end\n    ys = recover val do\n      [[1, 2.5], [3]]\n    end\n    zs : iso Array(UInt8) = recover iso do\n      [1]\n    end\n    n : Int32 = ys.size.to_i32 + (xs[0]? || 0)\n    f(recover val do\n      [1, 2]\n    end)\n  end\n\n  def f(xs : val Array(Int64))\n  end\nend\n").should eq({0, ""})
    end

    it "takes each set of capabilities as a constraint" do
      %w[send share read alias any].each do |set|
        check_source("class P(T : #{set})\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n").should eq({0, ""})
      end
    end

    it "says that a block's parameter needs no type" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    [1].each { |x : Int32| env.out <~ print(\"\#{x}\") }\n  end\nend\n")
      code.should eq 1
      text.should contain "main.spk:3:19: a block's parameter takes its type from the method it is given to: write `|x|`"
    end

    it "says how to convert a number, once, and leaves out what only follows" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    n : USize = 8\n    range : USize = 80_u64 / n.to_u64\n    from = n.to_u64 * range\n    env.out <~ print(from.string)\n  end\nend\n")
      code.should eq 1
      text.should contain "`UInt64` and `USize` do not mix: convert the value, as in `n.to_usize`, which checks that it fits, or give both the same type"
      text.should contain "`USize` and `UInt64` do not mix"
      text.should_not contain "cannot infer type"
    end

    it "says to check an optional tuple before reading its parts" do
      code, text = check_source("class A\n  def f : {Int64, Int64}?\n    nil\n  end\nend\nactor Main\n  def self.new(env : Env)\n    pair = A.new.f\n    env.out <~ print(\"\#{pair[0]}\")\n  end\nend\n")
      code.should eq 1
      text.should contain "main.spk:9:25: a tuple has only its parts, `t[0]`, `t[1]` and so on; if it may also be `nil`, check it first, as in `if t`"
    end

    it "lists the ways out for a method that can fail" do
      code, text = check_source("class A\n  def f(xs : Array(Int32)) : Int32\n    xs[0]!\n  end\nend\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
      code.should eq 1
      text.should contain "this method can fail, so its name must end in `!`; or handle the failure with `rescue`, or, where a contract rules it out, with `rescue unreachable`"
    end

    it "says what a break value must be, at the break or at a literal value" do
      keep = "primitive Keep\n  def upto(xs : Array(Int32)) : Array(Int32)\n    ys = Array(Int32).new\n    xs.each do |x|\n      yield x\n      ys << x\n    end\n    ys\n  end\nend\n\n"
      {"0" => "main.spk:15:13: could not infer literal type", "x" => "main.spk:15:7: right side must be a subtype of left side"}.each do |value, error|
        code, text = check_source(keep + "actor Main\n  def self.new(env : Env)\n    ys = Keep.upto([1, -2]) do |x|\n      break #{value} if x < 0\n    end\n    env.out <~ print(\"\#{ys.size}\")\n  end\nend\n")
        code.should eq 1
        text.should contain error
        text.should contain "`break` gives `upto` its value, which must be its return type, `Array(Int32)`, or nothing"
      end
    end
  else
    pending "says how to fix a block with two parameters given a value that is not a tuple (ponyc not found)"
  end

  it "moves a location in inlined code to the yielding method's line" do
    origins = {
      {"main.spk", 9, 100004} => Inliner::Origin.new("main.spk", 3, 5, "main.spk", 9, 11),
    }
    sources = {"main.spk" => "class Bag\n  def each_item\n    @items.each do |x|\n"}
    text = "main.spk:9:100004: can't find declaration of 'y3_x'\n    bag.each_item do |v|\n    " + " " * 100_000 + "^\n"
    out = Diagnostics.rewrite(text, origins: origins, sources: sources)
    out.should eq "main.spk:3:5: can't find declaration of 'x'\n    @items.each do |x|\n    ^\n    in the copy inlined at main.spk:9:11\n"
  end

  it "quotes the line of a local whose type is unknown" do
    text = "Error:\nmain.spk:2:7: cannot infer type of x\n\n    W.new(x)\n          ^\n"
    Diagnostics.rewrite(text).should eq text.sub("\n\n", "\n")
  end

  it "keeps a location and its excerpt, re-printing the message" do
    text = <<-TXT
      Error:
      main.spk:4:20: argument type is Array[String val] ref
          env.@out.print(missing)
                         ^

      TXT
    Diagnostics.rewrite(text).should eq text.sub("Array[String val] ref", "ref Array(val String)")
  end

  it "rewords the exhaustive case error, and adds the fix for times on a non-USize" do
    exhaustive = Diagnostics.rewrite("Error:\nmain.spk:3:5: match marked \\exhaustive\\ is not exhaustive\n")
    exhaustive.should contain "this `case` has `in` branches, so they must cover every case"
    range = "Error:\nmain.spk:4:5: argument not assignable to parameter\n    n.times do |i|\n    ^\n    Info:\n    /pony/packages/collections/range.pony:70:21: parameter type requires val^ USize\n      new till(from: A, to: A, step: A = 1) =>\n                        ^\n"
    Diagnostics.rewrite(range).should contain "`times` and ranges count in `USize`: convert first, as in `n.to_usize.times`"
  end

  it "rewrites Info frames and types in messages" do
    text = "Error:\nmain.spk:4:5: bad Array[String val] ref\n    Info:\n    main.spk:4:5: note\n"
    got = Diagnostics.rewrite(text)
    got.should contain "bad ref Array(val String)"
    got.should contain "    main.spk:4:5: note"
  end

  it "maps primed names in messages back" do
    text = "Error:\nmain.spk:4:5: can't reuse name 'payload''\n"
    Diagnostics.rewrite(text).should contain "can't reuse name 'payload'\n"
  end

  it "keeps excerpts that look like Pony types" do
    text = "Error:\nmain.spk:2:3: can't use Array[String val] ref\n    x : Array[String val] ref\n    ^\n"
    Diagnostics.rewrite(text).should eq text.sub("can't use Array[String val] ref", "can't use ref Array(val String)")
  end

  it "rewords the error for a handler that does not handle a failure" do
    text = "Error:\na behaviour must handle any potential error\n    Info:\n    main.spk:6:9: an error can be raised here\n"
    Diagnostics.rewrite(text).should contain "a message handler must handle any possible error: wrap the call in `begin … rescue`, or use a form that gives nil, such as `x[i]?`"
  end

  it "says a missing x? may be Pony's x, called without ?" do
    text = "Error:\nmain.spk:3:31: couldn't find 'is_contains' in 'String'\n    s.contains?(\"b\")\n      ^\n"
    Diagnostics.rewrite(text).should contain "`contains?` calls Pony's `is_contains`; if the method is Pony's `contains`, call it without `?`, as in `s.contains(…)`"
  end

  it "rewords the error for an actor's constructor that does not handle a failure" do
    text = "Error:\nan actor constructor must handle any potential error\n    Info:\n    main.spk:3:9: an error can be raised here\n"
    Diagnostics.rewrite(text).should contain "an actor's constructor must handle any possible error: wrap the call in `begin … rescue`, or use a form that gives nil, such as `x[i]?`"
  end

  it "names the iso idiom when a recover reads a ref field" do
    text = "Error:\nmain.spk:10:7: can't access non-sendable field of non-sendable object inside of a recover expression\n      @items.clone\n      ^\n"
    got = Diagnostics.rewrite(text)
    got.should contain "main.spk:10:7: inside `recover`, this object's `ref` field cannot be read."
    got.should contain "`list = recover iso do [] of Int64 end`"
    got.should contain "then send `consume list`"
  end

  it "notes consume when a recover's value is a local holding an iso" do
    text = "Error:\nmain.spk:4:9: can't recover to this capability\n    c = recover val do\n        ^\n    Info:\n    main.spk:4:9: expression type is Array[USize val] iso\n        c = recover val do\n            ^\n"
    got = Diagnostics.rewrite(text)
    note = "    the block's value is a local holding an `iso` value: end the block with `consume` and its name, as in `consume copy`"
    got.lines.index!(&.includes?("can't recover to this capability")).should be < got.lines.index!(&.starts_with?(note))
    Diagnostics.rewrite("Error:\nmain.spk:4:9: can't recover to this capability\n    c = recover val do\n        ^\n    Info:\n    main.spk:4:9: expression type is Array[USize val] ref\n").should_not contain "consume"
  end

  it "says to give a literal a type before a method is looked up on it" do
    text = "Error:\nmain.spk:3:5: Cannot look up member values on a literal\n    [{1, 2}, {3, 4}].each do |p|\n    ^\n"
    got = Diagnostics.rewrite(text)
    got.should contain "main.spk:3:5: this literal's type is not known when `each` is looked up: give it a type first, as in `xs = [1, 2] of Int64` or `n : Int64 = 1`, then call `xs.each`"
    Diagnostics.rewrite("main.spk:3:5: Cannot look up member size on a literal\n").should contain "when `size` is looked up"
  end

  it "rewrites a very long indented line without raising" do
    line = " " * 20_000 + "x\n"
    Diagnostics.rewrite(line).should eq line
    located = " " * 20_000 + "main.spk:3:4: argument type is Array[String val] ref\n"
    Diagnostics.rewrite(located).should contain "ref Array(val String)"
  end

  it "names the signature of a trait method that an include requires" do
    dir = File.tempname("pony-package")
    Dir.mkdir_p(dir)
    File.write(File.join(dir, "receiver.pony"), "trait tag Receiver[A: Any = None]\n  fun ref _on_data(data: Array[U8] iso, n: USize): Bool\n  fun ref _make(): Maker[A] ?\n")
    {"_on_data" => "def ref _on_data(data : iso Array(UInt8), n : USize) : Bool", "_make" => "def ref _make! : Maker"}.each do |name, signature|
      text = "Error:\nmain.spk:7:3: no body found for method '#{name}'\n  include Receiver\n  ^\n"
      Diagnostics.rewrite(text, pony_dirs: [dir]).should contain "    the type it includes requires it: write `#{signature}`\n"
    end
    Diagnostics.rewrite("Error:\nmain.spk:7:3: no body found for method '_on_data'\n  include Receiver\n  ^\n").should_not contain "requires it"
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "leaves output without locations unchanged" do
    Diagnostics.rewrite("Building builtin -> /x\n").should eq "Building builtin -> /x\n"
  end

  it "names enum members in messages" do
    names = {"ColourRed" => "Colour::Red"}
    Diagnostics.rewrite("main.spk:1:1: argument type is ColourRed val\n", names).should contain "val Colour::Red"
    Diagnostics.rewrite("main.spk:1:1: argument type is ColourRedder val\n", names).should contain "ColourRedder"
  end

  it "says where a `def self.x` is called, for `self.x` that the object lacks" do
    missing = "Error:\nmain.spk:3:10: can't find declaration of 'run'\n    self.run(env)\n         ^\n"
    Diagnostics.rewrite(missing).should contain "this object has no method `run`. One declared `def self.run` is called on its type, as in `App.run(…)`"
    Diagnostics.rewrite(missing.sub("self", "jobs")).should_not contain "def self.run"
  end

  it "prints a method name is_x as x?" do
    Diagnostics.rewrite("Error:\nmain.spk:4:7: can't find declaration of 'this''\n").should contain "main.spk:4:7: this object is `self`, as in Crystal, not `this`"
    Diagnostics.rewrite("Error:\nmain.spk:4:7: couldn't find 'is_empty' in 'Foo'\n").should contain "couldn't find 'empty?' in 'Foo'"
    Diagnostics.rewrite("Error:\nmain.spk:4:7: can't find 'island' or 'this_is_x'\n").should contain "'island' or 'this_is_x'"
  end

  it "names the def of a method that changes its object" do
    text = "Error:\nmain.spk:8:3: you are trying to change state in a box function; this would be possible in a ref function\n  def add_one\n  ^\n"
    Diagnostics.rewrite(text).should contain "main.spk:8:3: this method changes the object, so it must be declared `def ref add_one`"
  end

  it "adds the viewpoint type to an accessor returning a ref field" do
    text = "Error:\nmain.spk:9:5: function body isn't the result type\n    @following\n    ^\n    Info:\n    main.spk:8:19: function return type: ref Node?\n      def following : Node?\n      ^\n    main.spk:2:16: box Node is not a subtype of ref Node: box is not a subcap of ref\n      @following : Node?\n      ^\n"
    got = Diagnostics.rewrite(text)
    got.should contain "`def following : this->Node?`"
    got.lines.index!(&.includes?("function return type")).should be < got.lines.index!(&.includes?("this->Node?"))
  end

  if DIAGNOSTICS_PONYC.nil?
    pending "reports errors in Sparkle terms (ponyc not found)"
  else
    it "prints a method name is_x as x? in an error from ponyc" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    a = [1]\n    a.vacant?(3)\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:4:7: couldn't find 'vacant?' in 'Array'"
      text.should_not contain "is_empty"
    end

    it "reports a failing a[i] = v at its line, and how to mark it" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    a = [1, 2, 3]\n    a[0] = 5\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:4:5: this call can fail: mark it with `!` to handle the failure, as in `h[k]!`, `a[i]! = v` or `x.first!`"
    end

    it "reports a failing a[i] read at its line" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    a = [1, 2, 3]\n    x = a[0]\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:4:9: this call can fail"
    end

    it "says a method that changes its object must be declared def ref" do
      source = "class Counter\n  @n : Int64 = 0\n\n  def ref bump\n    @n += 1\n  end\n\n  def add_one\n    bump\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n    Counter.new.add_one\n  end\nend\n"
      code, text = check_source(source)
      code.should eq 1
      text.should contain "DIR/main.spk:8:3: this method changes the object, so it must be declared `def ref add_one`"
    end

    it "says once to constrain a type parameter that takes any type" do
      source = "class Stack(T)\n  @items : Array(T) = [] of T\n\n  def ref push(x : T)\n    @items.push(x)\n  end\n\n  def ref add(x : T)\n    @items.push(x)\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n    Stack(Int32).new.push(1)\n  end\nend\n"
      code, text = check_source(source)
      code.should eq 1
      text.scan("constrain it where the type declares it, as in `class Stack(T : val)`").size.should eq 1
    end

    it "says that a statement after a jump never runs" do
      {"return" => "return", "raise" => "raise", "unreachable" => "unreachable"}.each do |line, word|
        code, text = check_source("actor Main\n  def self.new(env : Env)\n  end\n\n  def f!\n    #{line}\n    g\n  end\nend\n")
        code.should eq 1
        text.should contain "main.spk:7:5: this can never run: `#{word}` on line 6 always leaves first"
      end
    end

    it "says where `unreachable` and a one-line `rescue` cannot go" do
      {
        "@x : Int32 = unreachable"                                                      => "`unreachable` belongs in a method's body",
        "def f(n : Int32 = unreachable)\n  end"                                         => "`unreachable` belongs in a method's body",
        "def f\n    expects unreachable\n  end"                                         => "a contract states what holds; `unreachable` belongs in a method's body",
        "def f\n    a, b = 1, 2 rescue 3\n  end"                                        => "`rescue` cannot follow a multiple assignment",
        "def f : Int32\n    1 rescue 3\n  end"                                          => "nothing before this `rescue` can fail",
        "def f(h : Hash(String, Int32), s : String)\n    h[s] = s.i32! rescue 0\n  end" => "main.spk:3:26: this `rescue` covers the whole assignment, so its value would be dropped: put the value in parentheses, as in `a[i] = (v rescue 0)`",
      }.each do |member, message|
        code, text = check_source("class A\n  #{member}\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
        code.should eq 1
        text.should contain message
      end
    end

    it "says what a class method cannot do" do
      {
        "def self.make\n    @x = 1\n  end"                   => "`def self.make` is a class method, and has no object to hold `@x`: only `def self.new` sets fields. Make an object with `new(…)` and return it",
        "def self.make(a : A) : Int32\n    a.@x\n  end"      => "a class method is outside the object, and cannot read its private `@x`: read it through a method, as `getter x` gives",
        "def self.make\n  end\n\n  def f\n    make()\n  end" => "`make` is a class method: call it on the type, `A.make(…)`",
        "def iso self.make\n  end"                           => "a class method, `def self.make`, takes no capability: it has no object",
        "on self.make\n  end"                                => "`self.make` needs `def` and a body: a class method cannot be a message handler or abstract",
      }.each do |method, message|
        code, text = check_source("actor A\n  @x : Int32 = 0\n\n  #{method}\nend\n")
        code.should eq 1
        text.should contain message
      end
    end

    it "names a class method's type in its errors" do
      code, text = check_source("class A\n  def self.make : Int32\n    1\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n    A.make(\"x\")\n  end\nend\n")
      code.should eq 1
      text.should_not contain "SpkSelf"
    end

    it "types a local set from an enum's member as the enum" do
      source = "enum State\n  Idle\n  Busy\nend\n\nactor Main\n  def self.new(env : Env)\n    state = State::Idle\n    state = State::Busy\n    pick = state == State::Busy ? State::Idle : State::Idle\n    pick = state\n    all = [State::Idle]\n    all << pick\n    env.out <~ print(\"\#{all.size}\")\n  end\nend\n"
      code, text = check_source(source)
      text.should eq ""
      code.should eq 0
    end

    it "says what an iso local can be called with" do
      source = "class Item\nend\n\nactor Main\n  def self.new(env : Env)\n    items = recover iso do [] of Item end\n    items << Item.new\n  end\nend\n"
      code, text = check_source(source)
      code.should eq 1
      text.should contain "    an `iso` value can be called only with arguments that can be sent (`val`, `iso` or `tag`), and read only through calls that give back such a value: build it from sendable values, or hold it as `ref` by giving the local a type, as in `xs : Array(Int64) = …`"
    end

    it "holds a call's fresh value in a local without a type as its type's own capability" do
      source = "actor Main\n  def self.new(env : Env)\n    words = \"a b\".split(\" \")\n    words << \"c\"\n    low = \"AB\".lower\n    counts = {} of String => Int64\n    counts[low] = words.size.to_i64\n    env.out <~ print(low + \"!\")\n  end\nend\n"
      code, text = check_source(source)
      text.should eq ""
      code.should eq 0
    end

    it "says a call cannot change a box or val receiver, and what to do instead" do
      source = "primitive Fill\n  def box_one(xs : box Array(Int32))\n    xs.push(1)\n  end\n\n  def val_one(xs : val Array(Int32))\n    xs.push(1)\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n"
      code, text = check_source(source)
      code.should eq 1
      text.should contain "    this call changes its receiver, which is `box` here: read-only, as is anything read through a `box`, such as a getter's result. To change it, hold the object as `ref`"
      text.should contain "    this call changes its receiver, which is `val` here, and a `val` never changes: change a copy, as in `copy = xs.clone`"
    end

    it "gives no receiver note where the method must be def ref" do
      code, text = check_source("class Bag\n  @items : Array(Int32) = [] of Int32\n\n  def add(x : Int32)\n    @items.push(x)\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
      code.should eq 1
      text.should contain "this method changes the object, so it must be declared `def ref add`"
      text.should_not contain "this call changes its receiver"
    end

    it "says a box method that writes a field must be declared def ref" do
      code, text = check_source("class Counter\n  @n : Int64 = 0\n\n  def add_one\n    @n += 1\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:5:5: this writes a field, so the method must be declared `def ref`"
    end

    it "rewords the error for a handler that does not handle a failure, with how to fix it" do
      code, text = check_source("actor Worker\n  def self.new\n  end\n\n  on run(xs : val Array(Int64))\n    x = xs[5]!\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
      code.should eq 1
      text.should contain "a message handler must handle any possible error: wrap the call in `begin … rescue`"
      text.should_not contain "behaviour"
    end

    it "names the iso idiom when recover reads a ref field" do
      code, text = check_source("class Holder\n  @items : Array(Int64)\n\n  def self.new\n    @items = [1_i64]\n  end\n\n  def ref build : val Array(Int64)\n    recover val do\n      @items.clone\n    end\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:10:7: inside `recover`, this object's `ref` field cannot be read."
      text.should contain "`list = recover iso do [] of Int64 end`"
    end

    it "says to end a recover with consume when its value is an iso local" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    b = recover val do [1, 2] of USize end\n    c = recover val do\n      copy : iso Array(USize) = b.clone\n      copy << 3\n      copy\n    end\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:4:9: can't recover to this capability"
      text.should contain "the block's value is a local holding an `iso` value: end the block with `consume` and its name, as in `consume copy`"
    end

    it "says to freeze an iso array before reading it, in one error" do
      code, text = check_source("actor S\n  on go(data : iso Array(UInt64), out : OutStream)\n    s = data.sort\n    out <~ print(\"\#{s[0]?}\")\n  end\n  on all(data : iso Array(UInt64), out : OutStream)\n    data.each { |x| out <~ print(\"\#{x}\") }\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:3:14: `sort` reads `data` through a second reference, and `iso` allows only one: freeze it first, as in `sealed : val Array(UInt64) = consume data`, then call `sealed.sort`"
      text.should contain ", or sort it where it is: `data.sort_in_place`"
      text.should contain "DIR/main.spk:7:10: `each` reads `data`"
      text.scan("Error:").size.should eq 2
    end

    it "names init for Crystal's filled array" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    a = Array(Int64).new(3, 0)\n  end\nend\n")
      code.should eq 1
      text.should contain "`new` makes an empty array. For `3` elements that are each `0`, write `Array(Int64).init(0, 3)`"
    end

    it "says to give a literal a type before calling each on it" do
      code, text = check_source("actor Main\n  def self.new(env : Env)\n    [{1, 2}, {3, 4}].each do |p|\n      env.out <~ print(\"\#{p}\")\n    end\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:3:5: this literal's type is not known when `each` is looked up: give it a type first, as in `xs = [1, 2] of Int64` or `n : Int64 = 1`, then call `xs.each`"
    end

    it "suggests this-> for the elements of a copied array field" do
      ["Array(N)", "this->Array(N)"].each do |type|
        code, text = check_source("class N\n  getter x : USize = 0\nend\n\nclass L\n  @ns : Array(N) = [] of N\n\n  def ns : #{type}\n    @ns.clone\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
        code.should eq 1
        text.should contain "and the elements of a copy as it sees those of the field: `def ns : Array(this->N)`"
        text.should_not contain "this->this->"
      end
    end

    it "says how to print a type that has no string" do
      code, text = check_source("class P\n  def to_s : String\n    \"P\"\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n    env.out <~ print(\"\#{P.new}\")\n  end\nend\n")
      code.should eq 1
      text.should contain "a `P` has no `string`, which prints it: give the type `def string : String`, as `def to_s` in Crystal"
    end

    it "accepts parameters named as Pony's reserved words" do
      code, text = check_source("class A\n  def f(box : USize, object : USize) : USize\n    match = box + object\n    match\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n    A.new.f(1, object: 2)\n  end\nend\n")
      text.should eq ""
      code.should eq 0
    end

    it "suggests this-> for an accessor returning a ref field" do
      source = "class Node\n  @following : Node?\n\n  def self.new\n    @following = nil\n  end\n\n  def following : Node?\n    @following\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n"
      code, text = check_source(source)
      code.should eq 1
      text.should contain "DIR/main.spk:8:19: function return type: ref Node?"
      text.should contain "a `def` without `ref` sees its fields as `box`, read-only: to return one, give the caller the same access as it has to the object, `def following : this->Node?`"
    end
  end
end
