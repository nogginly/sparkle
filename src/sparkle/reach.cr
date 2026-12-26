require "./ast"
require "./rules"
require "./smt"

module Sparkle
  # The mutable types a method can hold a reference to, read from the
  # declared types of its object's fields and of its parameters.
  class Reach
    SCALARS     = %w[Bool String None Nil Float32 Float64]
    COLLECTIONS = %w[Hash Set]

    # `named` maps each type's name to its declaration.
    def initialize(@programs : Array(Program), @named : Hash(String, TypeDecl))
      @enums = @programs.flat_map(&.items.select(EnumDecl).map(&.name)).to_set.as(Set(String))
    end

    # The names of the classes, and `Array(T)` for the arrays, that `m`,
    # called on a `decl`, can reach to change; nil when a type on the way
    # may hold anything, as an interface, a function or a library's type
    # may. When `m` does not mutate, its object leads to nothing it can
    # change, and only its parameters count.
    def types(decl : TypeDecl, m : Method, mutates : Bool = true) : Set(String)?
      return if Rules.inline_only?(decl)
      found = Set(String).new
      return if mutates && !visit(decl, found)
      m.params.all? { |param| see(param.type, found) } ? found : nil
    end

    # Whether nothing can be changed through a value of `type`, or it is an
    # array whose elements are plain.
    def harmless?(type : TypeNode?) : Bool
      found = Set(String).new
      return false unless see(type, found)
      found.empty? || (type.is_a?(NamedType) && !Reach.array(type.args[0]?).nil?)
    end

    # What a method of the `Hash` or `Set` `type` can reach to change, as
    # `types` says it; nil for any other type.
    def collection(type : TypeNode?) : Set(String)?
      return unless type.is_a?(NamedType) && COLLECTIONS.includes?(type.name)
      found = Set(String).new
      found if see(type, found)
    end

    # How `types` names an array of `element`; nil when its elements are
    # objects, or not known.
    def self.array(element : TypeNode?) : String?
      name = scalar(element) || return
      "Array(#{name})"
    end

    private def self.scalar(type : TypeNode?) : String?
      return unless type.is_a?(NamedType) && type.args.empty?
      Smt.integer(type) || (type.name if SCALARS.includes?(type.name))
    end

    private def visit(decl : TypeDecl, found : Set(String)) : Bool
      return true if decl.kind.in?("actor", "primitive")
      return false unless decl.kind.in?("class", "struct") && decl.tparams.empty?
      return true unless found.add?(decl.name)
      fields = @programs.flat_map(&.items.select(TypeDecl)).select { |each| each.name == decl.name }.flat_map(&.fields)
      fields.all? { |field| see(field.type, found) }
    end

    # Adds what a value of `type` can reach to change, which is nothing
    # when it is `val`; false when that is not known.
    private def see(type : TypeNode?, found : Set(String)) : Bool
      case type
      when UnionType, TupleType then type.types.all? { |each| see(each, found) }
      when NamedType            then named(type, found)
      else                           false
      end
    end

    private def named(type : NamedType, found : Set(String)) : Bool
      return true if type.cap == "val"
      decl = @named[type.name]?
      return visit(decl, found) if decl && !Rules.inline_only?(decl)
      return true if @enums.includes?(type.name) || !Smt.integer(type).nil? || SCALARS.includes?(type.name)
      if type.name == "Array"
        found << (Reach.array(type.args[0]?) || "Array")
      elsif !COLLECTIONS.includes?(type.name)
        return false
      end
      type.args.all? { |arg| see(arg, found) }
    end
  end
end
