module Sparkle
  # Chooses the build flag that Pony's `net` package needs, `openssl_3.0.x`
  # and the like, from the OpenSSL the linker will find: the first
  # unversioned `libssl.so` or `libssl.dylib` in the directories it searches,
  # followed to the versioned file it names.
  module OpenSSL
    FLAGS = {"openssl_1.1.x", "openssl_3.0.x", "openssl_4.0.x", "libressl"}

    # Pony packages that need the flag.
    PACKAGES = {"net", "ssl", "crypto"}

    VERSIONS = {
      /libssl\.so\.1\.1\z|libssl\.1\.1\.dylib\z/ => "openssl_1.1.x",
      /libssl\.so\.3\z|libssl\.3\.dylib\z/       => "openssl_3.0.x",
      /libssl\.so\.4\z|libssl\.4\.dylib\z/       => "openssl_4.0.x",
    }

    class Failure < Exception
    end

    # Whether a program that requires `uses` needs a flag that `defines`
    # does not already give.
    def self.needed?(uses : Enumerable(String), defines : Array(String)) : Bool
      uses.any? { |use| PACKAGES.includes?(use.split('/').first) } && defines.none? { |flag| FLAGS.includes?(flag) }
    end

    # The flag for the OpenSSL found in `dirs`; raises `Failure`, saying which
    # flag to pass instead, when none is found or its version is not known.
    def self.flag(dirs : Array(String) = search_dirs) : String
      dirs.each do |dir|
        {"libssl.so", "libssl.dylib"}.each do |name|
          path = File.join(dir, name)
          next unless File.exists?(path)
          real = File.realpath(path)
          VERSIONS.each { |pattern, flag| return flag if real.matches?(pattern) }
          raise Failure.new("#{path} is #{File.basename(real)}, an OpenSSL version Sparkle does not know; pass its flag with -D, as -D libressl")
        end
      end
      raise Failure.new("no OpenSSL found for the net package; install OpenSSL's development files, or pass its version with -D, as -D openssl_3.0.x")
    end

    # The directories the linker searches, in its order: those in
    # `PONYPATH`, ponyc's own, then the system's.
    def self.search_dirs : Array(String)
      ponypath = (ENV["PONYPATH"]? || "").split(Process::PATH_DELIMITER).reject(&.empty?)
      arch = {% if flag?(:aarch64) %}"aarch64"{% else %}"x86_64"{% end %}
      ponypath + ["/usr/local/lib", "/opt/local/lib", "/opt/homebrew/lib",
                  "/usr/lib/#{arch}-linux-gnu", "/lib/#{arch}-linux-gnu", "/usr/lib64", "/lib64", "/usr/lib", "/lib"]
    end
  end
end
