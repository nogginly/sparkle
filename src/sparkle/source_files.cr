module Sparkle
  # The .spk files that a command such as `sparkle format` is given.
  module SourceFiles
    # The files that `paths` name or hold, in order, hidden ones and hidden
    # directories apart. Yields each path that does not exist.
    def self.find(paths : Array(String), & : String ->) : Array(String)
      paths.flat_map do |path|
        next under(path) if File.directory?(path)
        next [path] if File.file?(path)
        yield path
        [] of String
      end.uniq!
    end

    # The files that `directory` holds, at any depth.
    def self.under(directory : String) : Array(String)
      Dir.glob(File.join(directory, "**", "*.spk")).sort!.map { |file| directory == "." ? file.lchop("./") : file }
    end
  end
end
