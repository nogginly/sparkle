require "./ast"
require "./contracts"

module Sparkle
  # Renames a local in the expressions given to `expr`, in order. A block or
  # lambda whose parameter has the same name hides it. With `until_assigned`,
  # only the reads before the local's first assignment are renamed, and a
  # loop, block or lambda that assigns it is left as it is, since it may run
  # again after the assignment; otherwise every read and write is renamed.
  class Renamer
    @stopped = false

    def initialize(@from : String, @to : String, @until_assigned : Bool = true)
    end

    def expr(e : Expr) : Expr
      return e if @stopped
      case e
      when Ident
        return e.name == @from ? Ident.new(e.line, e.col, @to) : e
      when Assign, OpAssign
        e.value = expr(e.value)
        target = e.target
        if @until_assigned && target.is_a?(Ident) && target.name == @from
          @stopped = true
        else
          e.target = expr(target)
        end
        return e
      when While
        return stop(e) if @until_assigned && assigns?(e)
      when Lambda
        return e if e.params.any? { |param| param.name == @from }
        return stop(e) if @until_assigned && assigns?(e)
      when Call
        return e if call_with_block(e)
      end
      Walk.map_children(e) { |child| expr(child) }
      e
    end

    # Renames around a call's block that hides the local or assigns it, and
    # returns whether it did; the block itself is left as it is.
    private def call_with_block(e : Call) : Bool
      block = e.block || return false
      hidden = block.params.any? { |param| param.name == @from }
      return false unless hidden || (@until_assigned && assigns?(block))
      e.recv = e.recv.try { |recv| expr(recv) }
      e.args = e.args.map { |arg| expr(arg) }
      e.named.each { |arg| arg.value = expr(arg.value) }
      @stopped = true unless hidden
      true
    end

    private def stop(e : Expr) : Expr
      @stopped = true
      e
    end

    private def assigns?(e : Expr) : Bool
      !Walk.find(e) do |x|
        target = x.is_a?(Assign) ? x.target : (x.is_a?(OpAssign) ? x.target : nil)
        target.is_a?(Ident) && target.name == @from
      end.nil?
    end
  end
end
