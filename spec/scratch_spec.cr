require "file_utils"
require "./spec_helper"

describe Sparkle::Scratch do
  it "gives each command a directory of its own, and removes it" do
    in_empty_directory do
      dirs = Sparkle::Scratch.open("run") do |first|
        Dir.mkdir_p(first)
        Sparkle::Scratch.open("run") { |second| {first, second} }
      end
      dirs[0].should_not eq dirs[1]
      dirs.map(&.matches?(%r{\A\.sparkle/run/[0-9a-f]{12}\z})).should eq({true, true})
      Dir.children(".sparkle/run").should be_empty
    end
  end

  it "removes one that a stopped command left a day ago, and nothing else" do
    in_empty_directory do
      old, recent, other = "0123456789ab", "ba9876543210", "notes"
      {old, recent, other}.each { |name| Dir.mkdir_p(".sparkle/run/#{name}") }
      {old, other}.each { |name| File.touch(".sparkle/run/#{name}", Time.utc - 2.days) }
      Sparkle::Scratch.open("run") { }
      Dir.children(".sparkle/run").sort!.should eq [recent, other]
    end
  end
end

private def in_empty_directory(& : -> Nil) : Nil
  dir = File.tempname("scratch")
  Dir.mkdir_p(dir)
  Dir.cd(dir) { yield }
ensure
  FileUtils.rm_rf(dir) if dir
end
