require "file_utils"
require "./spec_helper"
require "../src/hunt/hunter"

private SPARKLE = File.join(ROOT, "bin", "sparkle")

private def hunting(sparkle : String, seed : Int32) : Sparkle::Hunt::Hunter::Result
  dir = File.tempname("hunt")
  Sparkle::Hunt::Hunter.new(sparkle, dir, runs: 60).hunt(seed)
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Sparkle::Hunt do
  it "writes the same program for a seed each time" do
    Sparkle::Hunt::Writer.new(7).write.should eq Sparkle::Hunt::Writer.new(7).write
  end

  {408, 700}.each do |seed|
    it "finds no false proof in the program of seed #{seed}" do
      result = hunting(SPARKLE, seed)
      result.found.should be_empty
      result.proved.should be > 0
      result.runs.should eq 60
    end
  end

  it "finds the false proofs of a prover that calls every counterexample proved" do
    liar = File.tempname("sparkle")
    File.write(liar, "#!/bin/sh\n'#{SPARKLE}' \"$@\" | sed 's/: counterexample.*/: proved/'\n")
    File.chmod(liar, 0o755)
    hunting(liar, 700).found.join('\n').should contain "proved; run with"
  ensure
    File.delete?(liar) if liar
  end
end
