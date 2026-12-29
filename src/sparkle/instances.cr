require "./ast"
require "./rules"
require "./smt"

module Sparkle
  # What a type parameter may stand for, read from every type that the
  # programs write: type arguments are always written out.
  class Instances
    # `named` maps each type's name to its declaration.
    def initialize(@programs : Array(Program), @named : Hash(String, TypeDecl))
      @enums = Set(String).new
      @aliases = {} of String => TypeNode
      @programs.each &.items.each do |item|
        case item
        when EnumDecl  then @enums << item.name
        when AliasDecl then @aliases[item.name] = item.type
        end
      end
      @given = Hash({String, Int32}, Array({TypeNode, TypeDecl?})).new { |hash, key| hash[key] = [] of {TypeNode, TypeDecl?} }
      @programs.each &.items.each do |item|
        each_type(item) { |type| gives(type, item.as?(TypeDecl)) }
      end
    end

    # Whether `type`, written in `decl`, holds no nil, and each of its values
    # `is` itself, which a NaN is not. A float is not such a type, nor one
    # that may hold a float, as an interface or a type parameter may.
    def settled?(type : TypeNode?, decl : TypeDecl?, seen = Set({String, Int32}).new) : Bool
      return false unless type.is_a?(NamedType)
      if place = decl.try(&.tparams.index { |tparam| tparam.name == type.name })
        key = {decl.as(TypeDecl).name, place}
        return true unless seen.add?(key)
        return @given[key].all? { |given, within| settled?(given, within, seen) }
      end
      return settled?(@aliases[type.name], nil, seen) if @aliases.has_key?(type.name)
      return true if Smt.integer(type) || type.name.in?("Bool", "String", "Array", "Hash", "Set") || @enums.includes?(type.name)
      @named[type.name]?.try { |found| found.kind.in?("class", "struct", "actor", "primitive") && !Rules.inline_only?(found) } || false
    end

    private def gives(type : TypeNode, within : TypeDecl?) : Nil
      return unless type.is_a?(NamedType)
      type.args.each_with_index { |arg, i| @given[{type.name, i}] << {arg, within} }
    end

    private def each_type(node : Node, &visit : TypeNode -> Nil) : Nil
      visit.call(node) if node.is_a?(TypeNode)
      node.each_node { |child| each_type(child, &visit) }
    end
  end
end
