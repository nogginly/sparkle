require "./spec_helper"

# Runs the block with a new empty directory.
private def in_dir(& : String ->) : Nil
  dir = File.tempname("openssl")
  Dir.mkdir_p(dir)
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

# Makes `versioned` in `dir`, and `unversioned` as a symlink to it.
private def install(dir : String, versioned : String, unversioned : String) : Nil
  File.write(File.join(dir, versioned), "")
  File.symlink(versioned, File.join(dir, unversioned))
end

describe Sparkle::OpenSSL do
  describe ".flag" do
    it "names the version of libssl.so through its symlink" do
      in_dir do |dir|
        install(dir, "libssl.so.3", "libssl.so")
        Sparkle::OpenSSL.flag([dir]).should eq "openssl_3.0.x"
      end
      in_dir do |dir|
        install(dir, "libssl.so.1.1", "libssl.so")
        Sparkle::OpenSSL.flag([dir]).should eq "openssl_1.1.x"
      end
      in_dir do |dir|
        install(dir, "libssl.so.4", "libssl.so")
        Sparkle::OpenSSL.flag([dir]).should eq "openssl_4.0.x"
      end
    end

    it "names the version of libssl.dylib through its symlink" do
      in_dir do |dir|
        install(dir, "libssl.3.dylib", "libssl.dylib")
        Sparkle::OpenSSL.flag([dir]).should eq "openssl_3.0.x"
      end
      in_dir do |dir|
        install(dir, "libssl.1.1.dylib", "libssl.dylib")
        Sparkle::OpenSSL.flag([dir]).should eq "openssl_1.1.x"
      end
    end

    it "raises, naming -D, for a version it does not know" do
      in_dir do |dir|
        install(dir, "libssl.so.53", "libssl.so")
        error = expect_raises(Sparkle::OpenSSL::Failure) { Sparkle::OpenSSL.flag([dir]) }
        error.message.to_s.should contain "-D libressl"
      end
    end

    it "raises when no libssl is found" do
      in_dir do |dir|
        expect_raises(Sparkle::OpenSSL::Failure, "no OpenSSL found") { Sparkle::OpenSSL.flag([dir]) }
      end
    end

    it "takes the first directory that holds one" do
      in_dir do |first|
        in_dir do |second|
          install(first, "libssl.so.1.1", "libssl.so")
          install(second, "libssl.so.3", "libssl.so")
          Sparkle::OpenSSL.flag([first, second]).should eq "openssl_1.1.x"
          Sparkle::OpenSSL.flag([File.join(first, "none"), second]).should eq "openssl_3.0.x"
        end
      end
    end
  end

  describe ".needed?" do
    it "is true for a program that requires net, or a package under it" do
      Sparkle::OpenSSL.needed?(["net"], [] of String).should be_true
      Sparkle::OpenSSL.needed?(["ssl/net"], [] of String).should be_true
    end

    it "is false for other packages" do
      Sparkle::OpenSSL.needed?(["collections"], [] of String).should be_false
    end

    it "is false when a flag is already given" do
      Sparkle::OpenSSL.needed?(["net"], ["openssl_3.0.x"]).should be_false
    end
  end
end
