require "./compiler"

module Sparkle::Ponyc
  # One compiler instance kept for many type checks. The standard library
  # packages a check uses are loaded and checked once; each later check
  # loads only the package built by its block, as a package of its own,
  # which is removed again afterwards. Call `close` when done.
  class Session
    @opt : LibPonyc::PassOpt
    @program : LibPonyc::Ast
    @round = 0

    # Starts ponyc with the Pony installation at `home`, and loads `builtin`.
    def initialize(home : String)
      @opt = Ponyc.options("", "check", home)
      raise "ponyc failed to start" unless LibPonyc.spk_ponyc_init(@opt)
      LibPonyc.spk_opt_set_limit(@opt, LibPonyc.spk_pass_expr)
      root = LibPonyc.stringtab(LibPonyc.spk_opt_strtab(@opt), "spk_session")
      LibPonyc.module_add_magic_src(root, "", @opt)
      @program = LibPonyc.program_load(root, @opt)
      raise "ponyc failed to load builtin" if @program.null?
    end

    # Type-checks the packages built by the block, up to the expression
    # pass; returns each error's file, line, column and message.
    def check(& : Packages -> Nil) : Array({String, Int32, Int32, String})
      check(Set({String, Int32, Int32}).new) { |packages| yield packages }.errors
    end

    # As `check`, and also the printed type of the receiver of each call
    # whose method name is at one of `receivers` (file, line, column), such
    # as `Bag ref` or `Box[String val] ref`, the positions of the calls
    # that reach a message handler (Pony's behaviour), the printed type
    # of each local whose name starts with `spk_probe_`, and the type of each
    # negated integer literal that is unsigned, by position.
    #
    # `expressions` are positions whose node's printed type is reported in
    # `Report#expressions`: the first node at each, outermost first.
    def check(receivers : Set({String, Int32, Int32}), expressions : Set({String, Int32, Int32}) = Set({String, Int32, Int32}).new, & : Packages -> Nil) : Report
      report = Report.new
      round(LibPonyc.spk_pass_expr, ->(package : LibPonyc::Ast) { inspect_calls(package, receivers, expressions, report) }) { |packages| yield packages }
      report.errors.concat(Ponyc.errors(@opt))
      report
    end

    # What one type check found; see `check`.
    class Report
      getter errors = [] of {String, Int32, Int32, String}
      getter types = {} of {String, Int32, Int32} => String
      getter handled = Set({String, Int32, Int32}).new
      getter probes = {} of String => String
      getter negated = {} of {String, Int32, Int32} => String
      getter expressions = {} of {String, Int32, Int32} => String
    end

    # Runs every pass but code generation on the packages built by the block;
    # returns whether it passed and ponyc's error text. Call it last: it
    # takes the loaded packages through the later passes too.
    def verify(& : Packages -> Nil) : {Bool, String}
      ok = round(LibPonyc.spk_pass_finaliser) { |packages| yield packages }
      text = LibPonyc.spk_errors_text(@opt)
      errors = text.null? ? "" : String.new(text)
      LibC.free(text.as(Void*)) unless text.null?
      {ok && errors.empty?, errors}
    end

    # Loads a new root package, lets the block build it and add the packages
    # it requires, runs the passes up to `limit` over the program, lets
    # `inspect` read each of those packages, and removes them again.
    # After the expression pass a call is `(call (funref receiver name) ...)`,
    # or `(call (beref receiver name) ...)` for a message handler. A
    # generic method's is `(funref (funref receiver name) typeargs)`.
    private def inspect_calls(ast : LibPonyc::Ast, receivers : Set({String, Int32, Int32}), expressions : Set({String, Int32, Int32}), report : Report) : Nil
      types = report.types
      handled = report.handled
      child = LibPonyc.ast_child(ast)
      until child.null?
        id = LibPonyc.ast_id(child)
        if id == Tk::VAR.value || id == Tk::LET.value
          name = String.new(LibPonyc.ast_name(LibPonyc.ast_child(child)))
          type = LibPonyc.ast_type(child)
          report.probes[name] = printed(type) if name.starts_with?("spk_probe_") && !type.null?
        end
        unless expressions.empty?
          file = LibPonyc.spk_ast_file(child)
          at = {file.null? ? "" : String.new(file), LibPonyc.ast_line(child).to_i32, LibPonyc.ast_pos(child).to_i32}
          if expressions.includes?(at) && !report.expressions.has_key?(at)
            type = LibPonyc.ast_type(child)
            report.expressions[at] = printed(type) unless type.null?
          end
        end
        if id == Tk::CALL.value
          file = LibPonyc.spk_ast_file(child)
          at = {file.null? ? "" : String.new(file), LibPonyc.ast_line(child).to_i32, LibPonyc.ast_pos(child).to_i32}
          callee = LibPonyc.ast_child(child)
          handled << at if !callee.null? && LibPonyc.ast_id(callee) == Tk::BEREF.value
          unsigned_negation(callee).try { |unsigned| report.negated[at] = unsigned }
          if receivers.includes?(at) && !types.has_key?(at)
            receiver = receiver(callee)
            type = receiver.null? ? receiver : LibPonyc.ast_type(receiver)
            types[at] = printed(type) unless type.null?
          end
        end
        inspect_calls(child, receivers, expressions, report)
        child = LibPonyc.ast_sibling(child)
      end
    end

    # The receiver in `callee`, null when it has none.
    private def receiver(callee : LibPonyc::Ast) : LibPonyc::Ast
      found = callee.null? ? callee : LibPonyc.ast_child(callee)
      return found if found.null? || LibPonyc.ast_id(found) != Tk::FUNREF.value
      args = LibPonyc.ast_sibling(found)
      !args.null? && LibPonyc.ast_id(args) == Tk::TYPEARGS.value ? LibPonyc.ast_child(found) : found
    end

    # `type` as ponyc prints it, an alias by what it stands for:
    # `HashMap[…]` for a `Map[…]`.
    private def printed(type : LibPonyc::Ast) : String
      case LibPonyc.ast_id(type)
      when Tk::ARROW.value
        left = LibPonyc.ast_child(type)
        "#{printed(left)}->#{printed(LibPonyc.ast_sibling(left))}"
      when Tk::TYPEALIASREF.value
        unfolded = LibPonyc.typealias_unfold(type)
        return String.new(LibPonyc.ast_print_type(type, LibPonyc.spk_opt_strtab(@opt))) if unfolded.null?
        text = printed(unfolded)
        LibPonyc.ast_free_unattached(unfolded)
        text
      else String.new(LibPonyc.ast_print_type(type, LibPonyc.spk_opt_strtab(@opt)))
      end
    end

    # The type of the integer literal that `callee` negates, `U8` in `-1`,
    # when it is unsigned.
    private def unsigned_negation(callee : LibPonyc::Ast) : String?
      return if callee.null? || LibPonyc.ast_id(callee) != Tk::FUNREF.value
      literal = LibPonyc.ast_child(callee)
      return if literal.null? || LibPonyc.ast_id(literal) != Tk::INT.value
      name = LibPonyc.ast_sibling(literal)
      type = LibPonyc.ast_type(literal)
      return if type.null? || String.new(LibPonyc.ast_name(name)) != "neg"
      printed(type)[/\AU(?:\d+|Size|Long)\b/]?
    end

    private def round(limit : LibC::Int, inspect : (LibPonyc::Ast -> Nil)? = nil, & : Packages -> Nil) : Bool
      @round += 1
      path = LibPonyc.stringtab(LibPonyc.spk_opt_strtab(@opt), "spk_round_#{@round}")
      LibPonyc.module_add_magic_src(path, "", @opt)
      LibPonyc.spk_errors_reset(@opt)
      package = LibPonyc.spk_module_load_parsed(@program, path, @opt)
      raise "ponyc failed to load a package" if package.null?
      packages = Packages.new(@opt, @program, Tree.new(@opt, LibPonyc.ast_child(package)), "spk_round_#{@round}_")
      begin
        yield packages
        LibPonyc.spk_opt_set_limit(@opt, limit)
        passed = LibPonyc.spk_program_passes(@program, @opt)
        inspect.try { |read| ([package] + packages.added).each { |each| read.call(each) } }
        passed
      ensure
        packages.added.each { |added| LibPonyc.ast_remove(added) }
        LibPonyc.ast_remove(package)
      end
    end

    def close : Nil
      LibPonyc.ast_free(@program) unless @program.null?
      LibPonyc.ponyc_shutdown(@opt)
      LibPonyc.spk_opt_free(@opt)
    end
  end
end
