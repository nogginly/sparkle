require "file_utils"
require "random/secure"

module Sparkle
  # Directories under `.sparkle/` that one command builds in and removes.
  module Scratch
    # How old a directory left by a command that was stopped is when the
    # next command removes it.
    STALE = 1.day

    # Yields the path of a directory of kind `name` that no other command
    # uses, and removes the directory afterwards.
    def self.open(name : String, & : String -> T) : T forall T
      parent = File.join(".sparkle", name)
      sweep(parent)
      dir = File.join(parent, Random::Secure.hex(6))
      begin
        yield dir
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    private def self.sweep(parent : String) : Nil
      return unless Dir.exists?(parent)
      Dir.each_child(parent) do |name|
        path = File.join(parent, name)
        info = File.info?(path, follow_symlinks: false)
        FileUtils.rm_rf(path) if info && name.matches?(/\A[0-9a-f]{12}\z/) && Time.utc - info.modification_time > STALE
      end
    end
  end
end
