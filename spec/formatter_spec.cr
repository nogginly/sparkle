require "file_utils"
require "./spec_helper"
require "../src/sparkle/format_files"

private SOURCES = Dir.glob("#{__DIR__}/../{examples,bench,stdlib}/**/*.spk").sort!

private def formats(source : String, expected : String) : Nil
  text = Sparkle::Formatter.format("#{source}\n")
  text.should eq "#{expected}\n"
  Sparkle::Formatter.format(text).should eq text
end

# Formats `body` inside a method of a class.
private def formats_body(body : String, expected : String) : Nil
  formats("class A\ndef f\n#{body}\nend\nend", "class A\n  def f\n#{expected.lines.map { |line| line.empty? ? line : "    #{line}" }.join('\n')}\n  end\nend")
end

# `source`, well formatted, without its indentation, and with more or less
# space where it means nothing.
private def scramble(source : String, random : Random) : String
  loose = [","] + %w[= == != + * / && || <~ => += -= < > <= >=]
  chars = source.chars
  tokens = Sparkle::Lexer.new(source).tokenize.reject { |token| token.kind.newline? || token.kind.eof? }
  at = 0
  previous = nil.as(Sparkle::Token?)
  text = String.build do |io|
    tokens.each do |token|
      gap = chars[at...token.start].join
      if at == 0 || gap.includes?('\n')
        gap = gap.lines(chomp: false).join(&.lstrip(' ')).gsub("\n") { "#{" " * random.rand(3)}\n" } + " " * random.rand(5)
      elsif gap == " " && previous
        after = previous.kind.op? && loose.includes?(previous.text) && !token.kind.op?
        before = token.kind.op? && loose.includes?(token.text) && (chars[at - 1].alphanumeric? || chars[at - 1] == ')')
        gap = " " * random.rand((after || before ? 0 : 1)..3)
      end
      io << gap << chars[token.start...token.stop].join
      at = token.stop
      previous = token
    end
    io << chars[at..].join
  end
  text
end

private def in_directory(files : Hash(String, String), & : String -> Nil) : Nil
  dir = File.join(Dir.tempdir, "sparkle-format-#{Process.pid}-#{Random.rand(1_000_000)}")
  files.each do |name, source|
    Dir.mkdir_p(File.dirname(File.join(dir, name)))
    File.write(File.join(dir, name), source)
  end
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Sparkle::Formatter do
  it "leaves the repository's own files as they are" do
    SOURCES.size.should be > 50
    SOURCES.each { |file| Sparkle::Formatter.format(File.read(file)).should eq File.read(file) }
  end

  it "finds the examples of the skill and of learn/ formatted" do
    found = 0
    Dir.glob("#{__DIR__}/../{skills,learn}/**/*.md").sort!.each do |file|
      File.read(file).scan(/^```crystal\n(.*?)^```/m) do |match|
        text = Sparkle::Formatter.format(match[1]) rescue next
        found += 1
        text.should eq match[1]
      end
    end
    found.should be > 100
  end

  it "gives a scrambled file back" do
    random = Random.new(1)
    changed = 0
    SOURCES.each do |file|
      source = File.read(file)
      3.times do
        scrambled = scramble(source, random)
        changed += 1 if scrambled != source
        Sparkle::Formatter.format(scrambled).should eq source
      end
    end
    changed.should be > SOURCES.size * 2
  end

  it "agrees with Crystal's formatter where the syntax is Crystal's" do
    source = <<-SPK
      class A
      LIMIT = 10
      LONGER_NAME = 2 # why
      # the value
      @x : Int32=0 # one
      @longer : Int32=1 # two
      def f( a : Int32,b : Int32 ) : Int32


      x=if a>b
      1
      # last
      else

      2
      end
      y = case a
      when 1 then 1.5
      when 100 then 2.0
      else 3.0
      end
      case a
      when 0 then g
      when 1,2 then h

      # tail
      when 3
      i
      end
      foo(1,
      2)
      foo(
      "a"+
      "b"+
      "c",
      z
      .y
      )
      foo.bar
      .baz{|z|z+1}
      .each do|v|
      v
      end
      h = {
      "a"=>1,
      "bcd"=>{1,-2},
      }
      if a>1&&
      b>2
      foo[0]=a==1 ? 1 : -a
      end
      begin
      z ; w
      rescue
      foo(a:1,b: !z)
      end
      return x if a==b
      end
      def g; end
      # about h
      abstract def h
      abstract def i
      end
      class B
      end
      SPK
    output = IO::Memory.new
    status = Process.run("crystal", {"tool", "format", "-"}, input: IO::Memory.new(source), output: output)
    status.success?.should be_true
    Sparkle::Formatter.format(source).should eq output.to_s
  end

  it "puts a clause under the method that owns it" do
    formats(<<-SPK, <<-TXT)
      interface tag Sink
      abstract on put( n:USize )
              # a bound
              expects n<=10,
      n>0
      abstract on stop
      end
      actor A
      include Sink
      on put(n : USize)
        expects n<=10
      while true

      maintains n>0
      end
      end
      end
      SPK
      interface tag Sink
        abstract on put(n : USize)
          # a bound
          expects n <= 10,
            n > 0
        abstract on stop
      end

      actor A
        include Sink

        on put(n : USize)
          expects n <= 10
          while true
            maintains n > 0
          end
        end
      end
      TXT
  end

  it "spaces what only Sparkle has" do
    formats(<<-SPK, <<-TXT)
      class A(T,U)
      @a : box Array(T)?|Nil=nil
      def f(x : iso B^,&block : T,U->Bool):this->A forall V
      a<~put(1,consume x)
      b=recover iso do
      [] of {A,B}
      end
      case x
      when y : A then 1
      when .red? then 2
      end
      end
      def []=(i : Int32,v : T)
      end
      def x=(v : T)
      end
      end
      SPK
      class A(T, U)
        @a : box Array(T)? | Nil = nil

        def f(x : iso B^, &block : T, U -> Bool) : this->A forall V
          a <~ put(1, consume x)
          b = recover iso do
            [] of {A, B}
          end
          case x
          when y : A then 1
          when .red? then 2
          end
        end

        def []=(i : Int32, v : T)
        end

        def x=(v : T)
        end
      end
      TXT
  end

  it "keeps a sign, a call's parenthesis and a nilable index apart from their neighbours" do
    formats_body("a = -1\nb=a-1\nc=a*-b\nd=!a?\nyield(1, 2)\nyield (1)\ne=xs[0]?||1\ng=(1...(n-1))\nreturn(1)", <<-TXT)
      a = -1
      b = a - 1
      c = a * -b
      d = !a?
      yield(1, 2)
      yield (1)
      e = xs[0]? || 1
      g = (1...(n - 1))
      return(1)
      TXT
  end

  it "keeps the inside of strings, and the lines of one that spans several" do
    text = Sparkle::Formatter.format("class A\ndef f\ns=\"a  \#{x+1}  \\\"b\"\nt=\"one\n   two\"   # note\nu=1\nend\nend\n")
    text.should eq "class A\n  def f\n    s = \"a  \#{x+1}  \\\"b\"\n    t = \"one\n   two\" # note\n    u = 1\n  end\nend\n"
  end

  it "formats comments alone, an empty file, and one without a last newline" do
    Sparkle::Formatter.format("").should eq ""
    Sparkle::Formatter.format("\n\n  # a\n\n\n\t# b  ").should eq "# a\n\n# b\n"
    Sparkle::Formatter.format("class A\r\nend").should eq "class A\nend\n"
  end

  it "aligns the lines of a `modifies`" do
    formats(<<-SPK, <<-SPK)
      class T
        def ref go
            guarantees @a==1
          modifies @a,@s[ i ],
          @t
          @a = 1
        end
      end
      SPK
      class T
        def ref go
          guarantees @a == 1
          modifies @a, @s[i],
            @t
          @a = 1
        end
      end
      SPK
  end

  it "sets a trusted method apart, as any method" do
    formats(<<-SPK, <<-SPK)
      class T
        @a : USize = 0
        trusted   def ref  go : USize
            guarantees result<6
          1
        end
        @b : USize = 1
      end
      SPK
      class T
        @a : USize = 0

        trusted def ref go : USize
          guarantees result < 6
          1
        end

        @b : USize = 1
      end
      SPK
  end
end

describe Sparkle::FormatFiles do
  it "formats the files of a directory, hidden ones apart, and names them" do
    in_directory({"src/a.spk" => "class  A\nend", "b.spk" => "class B\nend\n", ".sparkle/c.spk" => "class  C\nend"}) do |dir|
      output, err = IO::Memory.new, IO::Memory.new
      Sparkle::FormatFiles.new(true, output, err).run([dir]).should eq 1
      {output.to_s, err.to_s}.should eq({"", "sparkle: #{dir}/src/a.spk is not formatted\n"})
      File.read("#{dir}/src/a.spk").should eq "class  A\nend"
      Sparkle::FormatFiles.new(false, output, err).run([dir]).should eq 0
      output.to_s.should eq "Format #{dir}/src/a.spk\n"
      File.read("#{dir}/src/a.spk").should eq "class A\nend\n"
      File.read("#{dir}/.sparkle/c.spk").should eq "class  C\nend"
      Sparkle::FormatFiles.new(true, output, err).run([dir]).should eq 0
    end
  end

  it "leaves a file that does not parse, and formats the others" do
    in_directory({"a.spk" => "class {\n", "b.spk" => "class  B\nend\n"}) do |dir|
      output, err = IO::Memory.new, IO::Memory.new
      Sparkle::FormatFiles.new(false, output, err).run([dir, "#{dir}/none"]).should eq 1
      err.to_s.should eq "sparkle: #{dir}/none: no such file or directory\n#{dir}/a.spk:1:7: expected a type name but found '{'\nclass {\n      ^\n"
      File.read("#{dir}/a.spk").should eq "class {\n"
      File.read("#{dir}/b.spk").should eq "class B\nend\n"
    end
  end

  it "formats standard input" do
    output, err = IO::Memory.new, IO::Memory.new
    Sparkle::FormatFiles.new(false, output, err).filter(IO::Memory.new("class  A\nend")).should eq 0
    output.to_s.should eq "class A\nend\n"
    Sparkle::FormatFiles.new(false, output, err).filter(IO::Memory.new("class")).should eq 1
    err.to_s.should start_with "stdin:"
  end
end
