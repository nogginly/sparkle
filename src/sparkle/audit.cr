require "./ast"
require "./contracts"

module Sparkle
  # Lists the operations in a program that wrap instead of stopping:
  # `&+ &- &*`, their assignments, and Pony's conversions such as `x.u8`.
  module Audit
    # A wrapping operation at `file:line:col`; `op` is `&*`, `&+=` or `.u8`.
    record Wrapping, file : String, line : Int32, col : Int32, op : String

    OPERATORS   = %w[&+ &- &*]
    CONVERSIONS = %w[i8 i16 i32 i64 i128 u8 u16 u32 u64 u128 isize usize ilong ulong]

    # The wrapping operations in `program`, read from `file`, once each and
    # sorted by position.
    def self.wrapping(file : String, program : Program) : Array(Wrapping)
      found = Set(Wrapping).new
      name = File.basename(file)
      roots(program).each { |root| collect(root, name, found) }
      found.to_a.sort_by { |op| {op.line, op.col, op.op} }
    end

    # Adds the wrapping operations in `e`, and in the `maintains` of its
    # loops and blocks, which `Walk` does not visit.
    private def self.collect(e : Expr, name : String, found : Set(Wrapping)) : Nil
      Walk.find(e) do |node|
        if op = wrap(node)
          found << Wrapping.new(name, node.line, node.col, op)
        end
        clauses = case node
                  when While, Sequence, Lambda then node.maintains
                  when Checkpoint              then node.clauses
                  when Call                    then node.block.try(&.maintains)
                  end
        clauses.try &.each { |clause| collect(clause.cond, name, found) }
        false
      end
    end

    # The operator a node applies when it wraps, else nil. The step of a loop
    # that checks a `modifies` clause is not the program's.
    private def self.wrap(e : Expr) : String?
      case e
      when Binary   then e.op if OPERATORS.includes?(e.op)
      when OpAssign then "#{e.op}=" if OPERATORS.includes?(e.op) && !e.target.as?(Ident).try(&.name.starts_with?(Lexer::RESERVED_PREFIX))
      when Call
        ".#{e.name}" if e.recv && e.args.empty? && e.named.empty? && !e.block && CONVERSIONS.includes?(e.name)
      end
    end

    # Every expression a program holds at its top: method bodies, clauses,
    # field defaults, constants and parameter defaults.
    private def self.roots(program : Program) : Array(Expr)
      roots = [] of Expr
      program.items.each do |item|
        next unless item.is_a?(TypeDecl)
        item.maintains.each { |clause| roots << clause.cond }
        item.fields.each { |field| field.init.try { |init| roots << init } }
        item.constants.each { |constant| roots << constant.value }
        item.methods.each do |method|
          (method.expects + method.guarantees).reject(&.source).each { |clause| roots << clause.cond }
          method.params.each { |param| param.default.try { |default| roots << default } }
          method.body.try { |body| roots.concat(body) }
        end
      end
      roots
    end
  end
end
