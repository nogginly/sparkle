require "./ast"
require "./smt"

module Sparkle
  # The methods a call may run, when its receiver's type has more than one:
  # a trait's or an interface's method, which other types define again, and
  # a trait's method that a type takes over by including it.
  class Dispatch
    # A method that may run, of the type `decl`; `through` names the trait or
    # interface that hides which type it is, if one does.
    record Target, decl : TypeDecl, method : Method, through : String?

    # `named` maps each type's name to its declaration.
    def initialize(@named : Hash(String, TypeDecl))
    end

    # The methods named `name` that a call on a value of `decl` may run,
    # without `decl`'s own.
    def targets(decl : TypeDecl, name : String) : Array(Target)
      unless open?(decl)
        return [] of Target if own(decl, name)
        found = method(decl, name)
        return found ? [Target.new(found[0], found[1], nil)] : [] of Target
      end
      @named.values.compact_map do |each|
        next if open?(each) || !conforms?(each, decl)
        found = method(each, name)
        Target.new(found[0], found[1], decl.name) if found && found[0] != decl
      end.uniq!(&.method.object_id)
    end

    # Whether a call of `decl`'s method `name` may run another type's.
    def overridden?(decl : TypeDecl, name : String) : Bool
      open?(decl) && !targets(decl, name).empty?
    end

    # Whether `decl` has a method `name`, its own or one it includes.
    def method?(decl : TypeDecl, name : String) : Bool
      !own(decl, name).nil? || !method(decl, name).nil?
    end

    private def open?(decl : TypeDecl) : Bool
      decl.kind.in?("trait", "interface")
    end

    private def own(decl : TypeDecl, name : String) : Method?
      decl.methods.find { |each| each.name == name && !each.self_recv }
    end

    # The method `name` of `decl`, or of a type that it includes.
    private def method(decl : TypeDecl, name : String) : {TypeDecl, Method}?
      if found = own(decl, name)
        return {decl, found}
      end
      ancestors(decl).each do |each|
        found = own(each, name)
        return {each, found} if found && found.body
      end
    end

    # The types that `decl` includes, and those that they include.
    private def ancestors(decl : TypeDecl, seen = [] of TypeDecl) : Array(TypeDecl)
      decl.includes.each do |type|
        each = type.is_a?(NamedType) ? @named[type.name]? : nil
        next if each.nil? || seen.includes?(each)
        seen << each
        ancestors(each, seen)
      end
      seen
    end

    # Whether a `decl` may be given where an `open` is wanted: it includes
    # it, or `open` is an interface and `decl` has all its methods.
    private def conforms?(decl : TypeDecl, open : TypeDecl) : Bool
      return true if ancestors(decl).includes?(open)
      return false unless open.kind == "interface"
      wanted = [open, *ancestors(open)].flat_map(&.methods).reject(&.self_recv)
      wanted.all? { |each| method(decl, each.name).try { |found| fits?(found[1], each) } }
    end

    # Whether `m` may stand for `wanted`: as many parameters, and no two of
    # them of different plain types.
    private def fits?(m : Method, wanted : Method) : Bool
      return false unless m.params.size == wanted.params.size
      m.params.zip(wanted.params).all? do |param, other|
        a, b = Smt.integer(param.type), Smt.integer(other.type)
        a.nil? || b.nil? || a == b
      end
    end
  end
end
