require "./ast"
require "./inliner"

module Sparkle
  # The names that `alias` gives to types.
  module Aliases
    # Replaces each name in `programs` that an `alias` gives by its type. A
    # name that two aliases give to different types stays, as does one that
    # stands for itself and one that is also a type parameter's.
    def self.unfold(programs : Array(Program)) : Nil
      types = {} of String => TypeNode
      unclear = Set(String).new
      programs.each &.items.each do |item|
        if item.is_a?(TypeDecl)
          item.tparams.each { |tparam| unclear << tparam.name }
          item.methods.each { |method| unclear.concat(method.forall) }
        end
        next unless item.is_a?(AliasDecl)
        other = types[item.name]?
        unclear << item.name if other && !other.alike?(item.type)
        types[item.name] = item.type
      end
      unclear.each { |name| types.delete(name) }
      types.size.times { types.transform_values! { |type| Types.substitute(type, types) } }
      types.reject! { |_, type| mentions?(type, types) }
      return if types.empty?
      programs.each &.items.each &.change_types(->(type : TypeNode) { Types.substitute(type, types) })
    end

    private def self.mentions?(type : Node, types : Hash(String, TypeNode)) : Bool
      return true if type.is_a?(NamedType) && types.has_key?(type.name)
      found = false
      type.each_node do |child|
        found = true if mentions?(child, types)
        nil
      end
      found
    end
  end
end
