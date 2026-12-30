require "./spec_helper"
require "json"
require "../src/sparkle/lexer"

private EDITOR = File.join(ROOT, "editors", "vscode")

# Keywords that Crystal's grammar, which the extension builds on, colours.
private CRYSTALS = %w[
  module def end if elsif else unless while until do case when in then begin rescue ensure
  return break next self nil true false require alias include of enum yield abstract raise
]

# Words the parser knows only to say what to write instead.
private REJECTED = %w[be use]

# A line for each word the extension colours itself.
private SAMPLES = {
  "class"       => "class Cup",
  "actor"       => "actor Main",
  "struct"      => "struct Point",
  "primitive"   => "primitive Red",
  "trait"       => "trait Shape",
  "interface"   => "interface tag Sink",
  "on"          => "  on call(n : USize)",
  "consume"     => %(print("got \#{consume data}")),
  "recover"     => "row = recover iso do",
  "is"          => "a is b",
  "isnt"        => "a isnt b",
  "expects"     => "expects n > 0",
  "guarantees"  => "guarantees result > 0",
  "maintains"   => "maintains @n > 0",
  "modifies"    => "modifies @slots[old(@tail)]",
  "unreachable" => "x rescue unreachable",
  "trusted"     => "trusted def ref roll : USize",
  "old"         => "guarantees @n == old(@n)",
  "pending"     => %(  pending "later"),
  "<~"          => "env.out <~ print(1)",
}

private def grammar : JSON::Any
  JSON.parse(File.read(File.join(EDITOR, "syntaxes", "sparkle-injection.tmLanguage.json")))
end

# The words of `line` that a rule in use gives a scope of Sparkle's.
private def coloured(line : String) : Array(String)
  rules = grammar["repository"]
  grammar["patterns"].as_a.flat_map do |pattern|
    rule = rules[pattern["include"].as_s.lchop('#')]
    names = rule["captures"]?.try(&.as_h) || {"0" => rule}
    line.scan(Regex.new(rule["match"].as_s)).flat_map do |match|
      names.compact_map { |group, scope| match[group.to_i]? if scope["name"].as_s.ends_with?(".sparkle") }
    end
  end
end

describe "the editor extension" do
  it "knows every keyword" do
    missing = Sparkle::Lexer::KEYWORDS.to_a - CRYSTALS - REJECTED - SAMPLES.keys
    missing.should be_empty, "colour #{missing.join(", ")} in editors/vscode, and add a sample here"
  end

  SAMPLES.each do |word, line|
    it "colours #{word}" do
      coloured(line).should contain word
    end
  end

  Sparkle::CAPABILITIES.each do |cap|
    it "colours #{cap} as a capability, not as a name" do
      ["def #{cap} go", "x : #{cap} Cup", "class Box(A : #{cap})", "recover #{cap} do"].each do |line|
        coloured(line).should contain cap
      end
      coloured("#{cap} = 1").should_not contain cap
    end
  end

  it "leaves a contextual word alone where it is a name" do
    coloured("trusted = old + pending").should be_empty
    coloured("@is = this_is").should be_empty
  end

  it "reaches the code inside a string" do
    grammar["injectionSelector"].as_s.split(',').map(&.strip).should contain "L:source.sparkle meta.embedded.line.crystal -comment"
  end

  it "indents after each line that opens a body" do
    rules = JSON.parse(File.read(File.join(EDITOR, "language-configuration.json")))["indentationRules"]
    opens = Regex.new(rules["increaseIndentPattern"].as_s)
    ["trusted def ref roll : USize", "def go", "on call", "interface tag Sink", "3.times do |i|"].each(&.should(match(opens)))
    ["trusted = 1", "a isnt b"].each(&.should_not(match(opens)))
  end
end
