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
  it "moves a location in inlined code to the yielding method's line" do
    origins = {
      {"main.spk", 9, 100004} => Inliner::Origin.new("main.spk", 3, 5, "main.spk", 9, 11),
    }
    sources = {"main.spk" => "class Bag\n  def each_item\n    @items.each do |x|\n"}
    text = "main.spk:9:100004: can't find declaration of 'y3_x'\n    bag.each_item do |v|\n    " + " " * 100_000 + "^\n"
    out = Diagnostics.rewrite(text, origins: origins, sources: sources)
    out.should eq "main.spk:3:5: can't find declaration of 'x'\n    @items.each do |x|\n    ^\n    in the copy inlined at main.spk:9:11\n"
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
    Diagnostics.rewrite(range).should contain "`times` and ranges count in `USize`: convert first, as in `n.usize.times`"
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

  it "leaves output without locations unchanged" do
    Diagnostics.rewrite("Building builtin -> /x\n").should eq "Building builtin -> /x\n"
  end

  it "names enum members in messages" do
    names = {"ColourRed" => "Colour::Red"}
    Diagnostics.rewrite("main.spk:1:1: argument type is ColourRed val\n", names).should contain "val Colour::Red"
    Diagnostics.rewrite("main.spk:1:1: argument type is ColourRedder val\n", names).should contain "ColourRedder"
  end

  it "prints a method name is_x as x?" do
    Diagnostics.rewrite("Error:\nmain.spk:4:7: couldn't find 'is_empty' in 'Foo'\n").should contain "couldn't find 'empty?' in 'Foo'"
    Diagnostics.rewrite("Error:\nmain.spk:4:7: can't find 'island' or 'this_is_x'\n").should contain "'island' or 'this_is_x'"
  end

  it "names the def of a method that changes its object" do
    text = "Error:\nmain.spk:8:3: you are trying to change state in a box function; this would be possible in a ref function\n  def add_one\n  ^\n"
    Diagnostics.rewrite(text).should contain "main.spk:8:3: this method changes the object, so it must be declared `def ref add_one`"
  end

  it "adds the viewpoint type to an accessor returning a ref field" do
    text = "Error:\nmain.spk:8:27: function body isn't the result type\n  def following : Node? = @following\n  ^\n    Info:\n    main.spk:8:19: function return type: ref Node?\n      def following : Node? = @following\n      ^\n    main.spk:2:16: box Node is not a subtype of ref Node: box is not a subcap of ref\n      @following : Node?\n      ^\n"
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

    it "says a box method that writes a field must be declared def ref" do
      code, text = check_source("class Counter\n  @n : Int64 = 0\n\n  def add_one\n    @n += 1\n  end\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n")
      code.should eq 1
      text.should contain "DIR/main.spk:5:5: this writes a field, so the method must be declared `def ref`"
    end

    it "suggests this-> for an accessor returning a ref field" do
      source = "class Node\n  @following : Node?\n\n  def self.new\n    @following = nil\n  end\n\n  def following : Node? = @following\nend\n\nactor Main\n  def self.new(env : Env)\n  end\nend\n"
      code, text = check_source(source)
      code.should eq 1
      text.should contain "DIR/main.spk:8:19: function return type: ref Node?"
      text.should contain "a `def` without `ref` sees its fields as `box`, read-only: to return one, give the caller the same access as it has to the object, `def following : this->Node?`"
    end
  end
end
