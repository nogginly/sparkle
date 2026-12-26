require "./ast"
require "./inliner"
require "./renamer"

module Sparkle
  # Gives each type the clauses of the traits and interfaces it includes: a
  # method keeps the `guarantees` of the one it defines or defines again,
  # and takes its `expects` unless it states its own.
  class Inherited
    # The clauses that one method of a trait or an interface states or takes.
    private record Stated, params : Array(String), expects : Array(Clause), guarantees : Array(Clause)

    # Where each copied clause's nodes were written, by their positions in
    # the type that takes them, as `Inliner#origins` has it.
    getter origins = {} of {String, Int32, Int32} => Inliner::Origin

    @stated = {} of {String, String} => Stated
    @column = Inliner::SYNTHETIC_COLUMN

    # Gives the types of `programs`, the files `files` of one package, the
    # clauses they take. Packages come before those that require them.
    # Yields the index of each file before changing it.
    def apply(files : Array(String), programs : Array(Program), & : Int32 -> Nil) : Nil
      decls = {} of String => {TypeDecl, Int32}
      programs.each_with_index do |program, i|
        program.items.each { |item| decls[item.name] = {item, i} if item.is_a?(TypeDecl) && !Rules.inline_only?(item) }
      end
      done = Set(String).new
      decls.each_key { |name| take(name, decls, files, done) { |i| yield i } }
    end

    private def take(name : String, decls : Hash(String, {TypeDecl, Int32}), files : Array(String), done : Set(String), & : Int32 -> Nil) : Nil
      order(name, decls, done).each do |each|
        decl, i = decls[each]
        yield i
        decl.methods.each { |method| inherit(decl, method, files[i]) unless method.self_recv }
        next unless decl.kind.in?("trait", "interface")
        @stated.reject! { |(owner, _), _| owner == each }
        includes(decl).each { |parent| pass_on(parent, each) }
        decl.methods.each { |method| state(decl, method, files[i]) unless method.self_recv }
      end
    end

    # `name` and the types of this package it includes that are not `done`,
    # each after the ones it includes.
    private def order(name : String, decls : Hash(String, {TypeDecl, Int32}), done : Set(String)) : Array(String)
      found = decls[name]?
      return [] of String unless found && done.add?(name)
      includes(found[0]).flat_map { |parent| order(parent, decls, done) } << name
    end

    private def includes(decl : TypeDecl) : Array(String)
      decl.includes.compact_map { |type| type.name if type.is_a?(NamedType) }
    end

    # What `parent` states of a method that `name` does not define holds
    # for the types that include `name`.
    private def pass_on(parent : String, name : String) : Nil
      @stated.keys.each do |(owner, method)|
        @stated[{name, method}] ||= @stated[{owner, method}] if owner == parent
      end
    end

    private def state(decl : TypeDecl, m : Method, file : String) : Nil
      return if m.expects.empty? && m.guarantees.empty?
      label = "#{decl.name}.#{m.name}"
      sourced = ->(clause : Clause) { Clause.new(clause.line, clause.col, clause.kind, clause.cond.clone, clause.text, clause.source || Source.new(file, clause.line, clause.col, label)) }
      @stated[{decl.name, m.name}] = Stated.new(m.params.map(&.name), m.expects.map(&sourced), m.guarantees.map(&sourced))
    end

    private def inherit(decl : TypeDecl, m : Method, file : String) : Nil
      own = m.expects.present?
      includes(decl).each do |parent|
        stated = @stated[{parent, m.name}]? || next
        next unless stated.params.size == m.params.size
        m.expects.concat(copies(stated.expects, stated, m, file)) if !own && m.expects.empty?
        known = m.guarantees.compact_map(&.source)
        m.guarantees.concat(copies(stated.guarantees.reject { |clause| known.includes?(clause.source) }, stated, m, file))
      end
    end

    # `clauses` for the method `m`, whose parameters may have other names.
    # Their positions are after `m`'s parameters, as ponyc wants a local's
    # use after its declaration, and distinct, as an inlined method's are.
    private def copies(clauses : Array(Clause), stated : Stated, m : Method, file : String) : Array(Clause)
      names = m.params.map(&.name)
      line = (m.params.map(&.line) << m.name_line).max
      clauses.map do |clause|
        source = clause.source || raise "a stated clause has a source"
        cond = rename(clause.cond.clone, stated.params, names, source, m)
        move(cond, source, m, file, line)
        @column += 1
        @origins[{file, line, @column}] = Inliner::Origin.new(source.file, source.line, source.col, file, m.name_line, m.name_col, taken: true)
        Clause.new(line, @column, clause.kind, cond, clause.text, source)
      end
    end

    private def rename(cond : Expr, from : Array(String), to : Array(String), source : Source, m : Method) : Expr
      return cond if from == to
      clash = nil
      Walk.find(cond) do |e|
        clash ||= e.name if e.is_a?(Ident) && to.includes?(e.name) && !from.includes?(e.name)
        false
      end
      raise ParseError.new("the parameter `#{clash}` has the name of a method that a clause of `#{source.owner}` calls: give it another name", m.name_line, m.name_col) if clash
      from.each_with_index { |name, i| cond = Renamer.new(name, "spk_taken_#{i}", until_assigned: false).expr(cond) }
      to.each_with_index { |name, i| cond = Renamer.new("spk_taken_#{i}", name, until_assigned: false).expr(cond) }
      cond
    end

    private def move(cond : Expr, source : Source, m : Method, file : String, line : Int32) : Nil
      Walk.find(cond) do |e|
        place(e, source, m, file, line)
        if e.is_a?(Call)
          e.name_line, e.name_col = place_at(e.name_line, e.name_col, source, m, file, line)
          e.block.try { |block| place(block, source, m, file, line); block.params.each { |param| place(param, source, m, file, line) } }
        end
        false
      end
    end

    private def place(e : Node, source : Source, m : Method, file : String, line : Int32) : Nil
      e.line, e.col = place_at(e.line, e.col, source, m, file, line)
    end

    private def place_at(at_line : Int32, at_col : Int32, source : Source, m : Method, file : String, line : Int32) : {Int32, Int32}
      @column += 1
      @origins[{file, line, @column}] = Inliner::Origin.new(source.file, at_line, at_col, file, m.name_line, m.name_col, taken: true)
      {line, @column}
    end
  end
end
