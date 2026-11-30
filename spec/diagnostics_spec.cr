require "./spec_helper"

include Sparkle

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
end
