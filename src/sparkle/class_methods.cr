require "./ast"
require "./contracts"
require "./rules"

module Sparkle
  # Class methods, `def self.name`, which Pony lacks. `split` moves those of
  # a type `Foo` into a primitive of their own, `SpkSelfFoo`, with `Foo`'s
  # type parameters; `point` makes `Foo.name(…)` call it. In a primitive,
  # whose methods are called on the type already, one becomes an ordinary
  # method. `def self.new` is the constructor and stays where it is.
  module ClassMethods
    # Each type's class methods: the name of the primitive that holds each.
    alias Table = Hash(String, Hash(String, String))

    # `first` with the class methods of `second` that it lacks.
    def self.merge(first : Table, second : Table) : Table
      first.merge(second) { |_, mine, other| other.merge(mine) }
    end

    # Moves the class methods of `program`'s types, and adds them to `table`,
    # that of the files before it in the package. `holders` counts the
    # primitives made for each type name in the whole build.
    def self.split(program : Program, table : Table = Table.new, holders : Hash(String, Int32) = Hash(String, Int32).new(0)) : Table
      items = [] of Node
      program.items.each do |item|
        items << item
        next unless item.is_a?(TypeDecl)
        moved, kept = item.methods.partition { |method| method.self_recv && method.name != "new" }
        next if moved.empty?
        moved.each { |method| detach(method, item) }
        if item.kind == "primitive"
          item.methods.each { |method| method.self_recv = false if method.name != "new" }
          next
        end
        item.methods = kept
        holders[item.name] += 1
        holder = Rules.class_method_holder(item.name, holders[item.name])
        known = (table[item.name] ||= {} of String => String)
        moved.each do |method|
          raise ParseError.new("another file defines `#{item.name}.#{method.name}`", method.line, method.col) if known.has_key?(method.name)
        end
        moved.each { |method| known[method.name] = holder }
        items << TypeDecl.new(item.line, item.col, "primitive", nil, holder, item.tparams, [] of TypeNode, [] of Field, moved)
      end
      program.items.replace(items)
      table
    end

    # Points each call of a class method in `table` at the primitive that
    # holds it.
    def self.point(program : Program, table : Table) : Nil
      return if table.empty?
      program.items.each do |item|
        next unless item.is_a?(TypeDecl)
        own = item.includes.empty? ? (table[item.name]?.try(&.keys.to_set) || Set(String).new) - item.methods.map(&.name) : Set(String).new
        each_root(item) { |e| rewrite(e) { |node| aim(node, table, item.name, own) } }
      end
    end

    private def self.aim(e : Expr, table : Table, owner : String, own : Set(String)) : Expr
      return e unless e.is_a?(Call)
      recv = e.recv
      if recv.nil? && !e.post && own.includes?(e.name)
        raise ParseError.new("`#{e.name}` is a class method: call it on the type, `#{owner}.#{e.name}(…)`", e.name_line, e.name_col)
      end
      if recv.is_a?(TypeRef) && (type = recv.type).is_a?(NamedType) && (holder = table[type.name]?.try(&.[e.name]?))
        e.recv = TypeRef.new(recv.line, recv.col, NamedType.new(type.line, type.col, holder, type.args))
      end
      e
    end

    # Checks the class method `m` of `owner`, and makes its names mean what
    # they mean in `owner`: `new` its constructor, and a constant its own.
    private def self.detach(m : Method, owner : TypeDecl) : Nil
      raise ParseError.new("a class method, `def self.#{m.name}`, takes no capability: it has no object", m.line, m.col) if m.cap
      raise ParseError.new("`self.#{m.name}` needs `def` and a body: a class method cannot be a message handler or abstract", m.line, m.col) if m.kind != "def" || m.body.nil?
      m.self_recv = false
      constants = owner.constants.map(&.name).to_set
      each_root(m) do |root|
        rewrite(root) do |e|
          case e
          when IVarRef
            raise ParseError.new("`def self.#{m.name}` is a class method, and has no object to hold `@#{e.name}`: only `def self.new` sets fields. Make an object with `new(…)` and return it", e.line, e.col)
          when FieldRead
            raise ParseError.new("a class method is outside the object, and cannot read its private `@#{e.name}`: read it through a method, as `getter #{e.name}` gives", e.line, e.col) if owner.fields.any? { |field| field.name == e.name }
            e
          when Ident then e.name == "new" ? construct(e, owner, [] of Expr, [] of NamedArg) : e
          when Call
            own = e.recv.nil? || e.recv.is_a?(SelfRef)
            own && e.name == "new" ? construct(e, owner, e.args, e.named) : e
          when TypeRef
            type = e.type
            type.is_a?(NamedType) && constants.includes?(type.name) ? EnumRef.new(e.line, e.col, owner.name, type.name) : e
          else e
          end
        end
      end
    end

    private def self.construct(at : Expr, owner : TypeDecl, args : Array(Expr), named : Array(NamedArg)) : Expr
      own = owner.tparams.map { |param| NamedType.new(at.line, at.col, param.name).as(TypeNode) }
      type = TypeRef.new(at.line, at.col, NamedType.new(at.line, at.col, owner.name, own))
      Call.new(at.line, at.col, type, "new", args, named, nil, true, at.line, at.col)
    end

    # Replaces each expression at the top of `decl` with the block's result.
    private def self.each_root(decl : TypeDecl, &block : Expr -> Expr) : Nil
      decl.maintains.each { |clause| clause.cond = block.call(clause.cond) }
      decl.fields.each { |field| field.init = field.init.try { |init| block.call(init) } }
      decl.methods.each { |method| each_root(method, &block) }
    end

    private def self.each_root(m : Method, &block : Expr -> Expr) : Nil
      (m.expects + m.guarantees).each { |clause| clause.cond = block.call(clause.cond) }
      m.params.each { |param| param.default = param.default.try { |default| block.call(default) } }
      m.body.try(&.map! { |e| block.call(e) })
    end

    # `e` with it and each expression inside it, the clauses of loops and
    # blocks included, replaced by the block's result, innermost first.
    private def self.rewrite(e : Expr, &block : Expr -> Expr) : Expr
      Walk.map_children(e) { |child| rewrite(child, &block) }
      clauses = case e
                when While, Sequence, Lambda then e.maintains
                when Checkpoint              then e.clauses
                when Call                    then e.block.try(&.maintains)
                end
      clauses.try &.each { |clause| clause.cond = rewrite(clause.cond, &block) }
      block.call(e)
    end
  end
end
