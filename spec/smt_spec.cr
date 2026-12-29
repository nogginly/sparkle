require "file_utils"
require "./spec_helper"

include Sparkle

private def z3_verdict(claim : String, declarations = [] of String, shown = [] of String) : Smt::Answer
  Smt.answer([Smt::Query.new(declarations, [] of String, claim, shown)]).first
end

private def z3_proves(claim : String) : Nil
  z3_verdict(claim).verdict.should eq :proved
end

# Runs the block with a `z3` first on the `PATH` that crashes the first
# `times` times it is asked, then hands over to the real one.
private def with_crashing_z3(times : Int32, &)
  real = Process.find_executable("z3").as(String)
  path = ENV["PATH"]
  dir = File.join(Dir.tempdir, "sparkle-z3-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "z3"), "#!/bin/sh\necho x >> #{dir}/runs\nif [ $(wc -l < #{dir}/runs) -le #{times} ]; then kill -SEGV $$; fi\nexec #{real} \"$@\"\n", perm: 0o755)
  ENV["PATH"] = "#{dir}#{Process::PATH_DELIMITER}#{path}"
  yield
ensure
  ENV["PATH"] = path
  FileUtils.rm_rf(dir) if dir
end

describe Smt do
  it "writes negative numbers as SMT-LIB terms" do
    Smt.number(BigInt.new(5)).should eq "5"
    Smt.number(BigInt.new(-5)).should eq "(- 5)"
  end

  it "bounds a term by the range of its type" do
    Smt.in_range("x", "U8").should eq "(and (<= 0 x) (<= x 255))"
    Smt.in_range("x", "I8").should eq "(and (<= (- 128) x) (<= x 127))"
    Smt.in_range("x", "ISize").should eq Smt.in_range("x", "I64")
    Smt.in_range("x", "USize").should eq Smt.in_range("x", "U64")
  end

  it "names the integer type of a Sparkle or Pony type node" do
    Smt.integer(NamedType.new(0, 0, "Int64")).should eq "I64"
    Smt.integer(NamedType.new(0, 0, "UInt8")).should eq "U8"
    Smt.integer(NamedType.new(0, 0, "USize")).should eq "USize"
    Smt.integer(NamedType.new(0, 0, "U8")).should eq "U8"
    Smt.integer(NamedType.new(0, 0, "I128")).should eq "I128"
  end

  it "gives nil for a type that is not an integer" do
    Smt.integer(nil).should be_nil
    Smt.integer(NamedType.new(0, 0, "String")).should be_nil
    Smt.integer(NamedType.new(0, 0, "Float64")).should be_nil
    Smt.integer(NamedType.new(0, 0, "Bool")).should be_nil
    Smt.integer(NamedType.new(0, 0, "Array", [NamedType.new(0, 0, "Int32")] of TypeNode)).should be_nil
  end

  describe "with z3" do
    before_each do
      pending!("z3 not found") unless Process.find_executable("z3")
    end

    it "asks again when z3 crashes, and says so when it always does" do
      with_crashing_z3(1) { z3_verdict("(= (+ 1 1) 2)").verdict.should eq :proved }
      with_crashing_z3(9) do
        expect_raises(Smt::Failure, /z3 stopped early \(SEGV\)/) { z3_verdict("(= (+ 1 1) 2)") }
      end
    end

    it "asks again when z3 crashes before it has read the query" do
      long = Array.new(5000) { |i| "(declare-const x#{i} Int)" }
      with_crashing_z3(1) { z3_verdict("(= (+ 1 1) 2)", long).verdict.should eq :proved }
      with_crashing_z3(9) do
        expect_raises(Smt::Failure, /z3 stopped early \(SEGV\)/) { z3_verdict("(= (+ 1 1) 2)", long) }
      end
    end

    it "proves a true claim" do
      z3_verdict("(= (+ 1 1) 2)").verdict.should eq :proved
    end

    it "gives a counterexample, with values, for a false claim" do
      answer = z3_verdict("(> x 0)", ["(declare-const x Int)"], ["x"])
      answer.verdict.should eq :counterexample
      answer.values.keys.should eq ["x"]
      answer.values["x"].to_i.should be <= 0
    end

    it "reads a negative value" do
      answer = z3_verdict("(> x (- 5))", ["(declare-const x Int)", "(assert (< x 0))"], ["x"])
      answer.verdict.should eq :counterexample
      answer.values["x"].to_i.should be <= -5
    end

    it "answers each of several queries" do
      queries = [
        Smt::Query.new([] of String, [] of String, "(= 1 1)", [] of String),
        Smt::Query.new([] of String, [] of String, "(= 1 2)", [] of String),
      ]
      Smt.answer(queries).map(&.verdict).should eq [:proved, :counterexample]
    end

    it "wraps as Pony does" do
      z3_proves("(= #{Smt.wrap("300", "U8")} 44)")
      z3_proves("(= #{Smt.wrap("256", "U8")} 0)")
      z3_proves("(= #{Smt.wrap("(- 1)", "U8")} 255)")
      z3_proves("(= #{Smt.wrap("128", "I8")} (- 128))")
      z3_proves("(= #{Smt.wrap("(- 129)", "I8")} 127)")
      z3_proves("(= #{Smt.wrap("100", "I8")} 100)")
    end

    it "divides toward zero as Pony does" do
      z3_proves("(= #{Smt.quotient("(- 7)", "2")} (- 3))")
      z3_proves("(= #{Smt.quotient("7", "(- 2)")} (- 3))")
      z3_proves("(= #{Smt.quotient("(- 7)", "(- 2)")} 3)")
      z3_proves("(= #{Smt.quotient("7", "2")} 3)")
    end

    it "takes the remainder with the sign of the dividend, as Pony does" do
      z3_proves("(= #{Smt.remainder("(- 7)", "3")} (- 1))")
      z3_proves("(= #{Smt.remainder("7", "(- 3)")} 1)")
      z3_proves("(= #{Smt.remainder("(- 7)", "(- 3)")} (- 1))")
      z3_proves("(= #{Smt.remainder("7", "3")} 1)")
    end
  end
end
