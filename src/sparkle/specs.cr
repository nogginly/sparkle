require "./contracts"

module Sparkle
  # Turns the examples of spec files into a program that runs the one whose
  # number it is given (spec, *Specs*). Each file's `it`s become the methods
  # of a class, and `should` a test that stops the program with a message.
  class Specs
    # An `it`: its full name, where it is written, whether it waits for
    # `done`, the text it must stop the program with, and whether it is
    # `pending`.
    record Example, name : String, file : String, line : Int32, last : Int32, done : Bool, stops : String?, pending : Bool

    MATCHERS = {"eq" => 1, "be_nil" => 0, "be_true" => 0, "be_false" => 0, "be_close" => 2}
    DONE     = "sparkle spec: done"
    HOLDER   = "SpkSpec"
    SUPPORT  = "SpkSpecs"

    getter examples = [] of Example

    @file = ""
    @fresh = 0
    # Whether the program has a `Done` of its own.
    @own_done = false
    @bodies = [] of {Int32, String}

    # Takes the examples out of `program`, parsed from `file`, and drops its
    # `actor Main`.
    def take(program : Program, file : String) : Nil
      @file = file
      methods = [] of Method
      groups = [] of Node
      program.items.each do |item|
        case item
        when SpecGroup, SpecCase then groups << item
        when TypeDecl
          @own_done = true if item.name == "Done"
          rewrite(item)
        end
      end
      holder = "#{HOLDER}#{@examples.size}"
      groups.each { |item| collect(item, [] of String, holder, methods) }
      program.items.reject! { |item| groups.includes?(item) || (item.is_a?(TypeDecl) && item.name == "Main") }
      return if methods.empty?
      at = {methods[0].line, methods[0].col}
      program.items << TypeDecl.new(*at, "class", nil, holder, [] of TypeParam, [] of TypeNode, [] of Field, methods)
    end

    # The program's `Main`, which runs the example its argument numbers, and
    # the actor `Done` that an example's `|done|` is.
    def main : String
      String.build do |io|
        io << "primitive #{SUPPORT}\n  def self.may_raise!(now : Bool)\n    raise if now\n  end\nend\n"
        unless @own_done
          io << "actor Done\n  @env : Env\n  def self.new(env : Env)\n    @env = env\n  end\n  on ready\n    @env.err <~ print(\"#{DONE}\")\n  end\nend\n"
        end
        io << "actor Main\n  def self.new(env : Env)\n    n = env.args[1]! rescue \"\"\n"
        @bodies.each { |number, holder| io << "    #{holder}.new.example_#{number}(env#{", Done.new(env)" if @examples[number].done}) if n == \"#{number}\"\n" }
        io << "  end\nend\n"
      end
    end

    private def collect(item : Node, names : Array(String), holder : String, methods : Array(Method)) : Nil
      case item
      when SpecGroup then item.items.each { |each| collect(each, names + [item.name], holder, methods) }
      when SpecCase  then methods << example(item, (names + [item.name]).join(' '), holder)
      end
    end

    private def example(item : SpecCase, name : String, holder : String) : Method
      at = {item.line, item.col}
      body = item.body
      stops = nil
      if (last = body.last?) && (call = own_call(last, "expect_stop")) && (block = call.block)
        stops = stop_text(call)
        body = body[0...-1] + block.body
      end
      params = [Param.new(*at, "env", NamedType.new(*at, "Env"), nil)]
      item.done.try { |done| params << Param.new(*at, done, NamedType.new(*at, "Done"), nil) }
      body = [may_raise(at)] + body.map { |stmt| rewritten(stmt) }
      attempt = Begin.new(*at, body, [fail(at, "it raised, and nothing rescued it")] of Expr, nil)
      @bodies << {@examples.size, holder} unless item.pending
      number = @examples.size
      @examples << Example.new(name, @file, item.line, item.last, !item.done.nil?, stops, item.pending)
      Method.new(*at, "def", "ref", false, "example_#{number}", params, nil, [(item.pending ? NilLit.new(*at) : attempt).as(Expr)], *at)
    end

    private def stop_text(call : Call) : String
      arg = call.args.first?
      return "" if arg.nil?
      parts = arg.is_a?(StrLit) ? arg.parts : nil
      return parts.join if parts && call.args.size == 1 && parts.all?(String)
      raise ParseError.new("`expect_stop` takes the text of the message, as in `expect_stop(\"expects n > 0\") { … }`", call.line, call.col)
    end

    private def own_call(e : Expr, name : String) : Call?
      e if e.is_a?(Call) && e.name == name && e.recv.nil? && e.block
    end

    private def rewrite(decl : TypeDecl) : Nil
      decl.methods.each { |method| method.body = method.body.try(&.map { |stmt| rewritten(stmt) }) }
    end

    private def rewritten(e : Expr) : Expr
      Walk.map_children(e) { |child| rewritten(child) }
      return expectation(e) if e.is_a?(Expectation)
      if own_call(e, "expect_stop")
        raise ParseError.new("`expect_stop` ends its example, as the program has stopped: make it the last statement of the `it`", e.line, e.col)
      end
      (call = own_call(e, "expect_raises")) ? raises(call) : e
    end

    # `expect_raises { … }`: the block, and a failure when it reaches its end.
    private def raises(call : Call) : Expr
      at = {call.line, call.col}
      unless call.args.empty?
        raise ParseError.new("`expect_raises` takes no type or message: `raise` carries no value in Sparkle", *at)
      end
      raised = fresh("raised")
      body = [may_raise(at)] + call.block.as(Lambda).body + [set(at, raised, BoolLit.new(*at, false))]
      Sequence.new(*at, [
        set(at, raised, BoolLit.new(*at, true)),
        Begin.new(*at, body, [NilLit.new(*at)] of Expr, nil),
        If.new(*at, Ident.new(*at, raised), [fail(at, "expected the block to raise")] of Expr, nil, true),
      ] of Expr)
    end

    # The subject bound once, tested, and the message when the test fails.
    private def expectation(e : Expectation) : Expr
      at = {e.line, e.col}
      count = MATCHERS[e.matcher]? || raise ParseError.new("no matcher is named `#{e.matcher}`: Sparkle has #{MATCHERS.keys.map { |name| "`#{name}`" }.join(", ")}", *at)
      raise ParseError.new("`#{e.matcher}` takes #{count == 0 ? "no arguments" : "#{count} argument#{"s" if count > 1}, in parentheses"}", *at) unless e.args.size == count
      got = fresh("got")
      steps = [set(at, got, e.subject)] of Expr
      shown = [] of String | Expr
      args = e.args.map_with_index do |arg, i|
        shown << " within " if i > 0
        if constant?(arg) && !e.texts[i].empty?
          shown << e.texts[i]
          next arg
        end
        name = fresh("want")
        steps << set(at, name, arg)
        shown << Inspect.new(*at, Ident.new(*at, name))
        Ident.new(*at, name).as(Expr)
      end
      message = ["expected "] of String | Expr
      message << "anything but " if e.negate
      message.concat(shown.empty? ? [e.matcher.lchop("be_")] of String | Expr : shown)
      message << ", got " << Inspect.new(*at, Ident.new(*at, got)) unless e.negate && e.matcher != "be_close"
      steps << If.new(*at, test(e.matcher, at, Ident.new(*at, got), args), [fail(at, message)] of Expr, nil, !e.negate)
      Sequence.new(*at, steps)
    end

    private def test(matcher : String, at : {Int32, Int32}, got : Expr, args : Array(Expr)) : Expr
      case matcher
      when "be_nil"   then Binary.new(*at, "==", got, NilLit.new(*at))
      when "be_true"  then Binary.new(*at, "==", got, BoolLit.new(*at, true))
      when "be_false" then Binary.new(*at, "==", got, BoolLit.new(*at, false))
      when "be_close"
        away = Call.new(*at, Paren.new(*at, Binary.new(*at, "-", got, args[0])), "abs", [] of Expr, [] of NamedArg, nil, true, *at)
        Binary.new(*at, "<=", away, args[1])
      else Binary.new(*at, "==", got, args[0])
      end
    end

    # Whether `e` is written out of literals, so its source shows its value.
    private def constant?(e : Expr) : Bool
      Walk.find(e) do |each|
        !each.is_a?(IntLit | FloatLit | StrLit | CharLit | BoolLit | NilLit | ArrayLit | TupleLit | HashLit | Unary | Binary | Paren)
      end.nil?
    end

    private def set(at : {Int32, Int32}, name : String, value : Expr) : Expr
      Assign.new(*at, Ident.new(*at, name), value, nil)
    end

    private def fail(at : {Int32, Int32}, message : String) : Expr
      fail(at, [message] of String | Expr)
    end

    # The call that prints `message` after its position, and stops.
    private def fail(at : {Int32, Int32}, message : Array(String | Expr)) : Expr
      text = StrLit.new(*at, ["#{@file}:#{at[0]}:#{at[1]}: "] of String | Expr + message)
      call(at, Contracts::SUPPORT, "fail", text)
    end

    # A call that may raise, as far as ponyc knows, so that the statements
    # beside it can be rescued whether or not one of them can.
    private def may_raise(at : {Int32, Int32}) : Expr
      call(at, SUPPORT, "may_raise!", BoolLit.new(*at, false))
    end

    private def call(at : {Int32, Int32}, type : String, name : String, arg : Expr) : Expr
      Call.new(*at, TypeRef.new(*at, NamedType.new(*at, type)), name, [arg] of Expr, [] of NamedArg, nil, true, *at)
    end

    private def fresh(what : String) : String
      @fresh += 1
      "spk_#{what}#{@fresh}"
    end
  end
end
