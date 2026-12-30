require "./spec_helper"

include Sparkle

private HASH_PONYC = Driver.find_ponyc(exe_path: File.join(ROOT, "bin", "sparkle"), cwd: ROOT)

private def main_source(body : String, extra : String = "") : String
  extra + "actor Main\n  def self.new(env : Env)\n" + body.lines(chomp: false).map { |line| "    #{line}" }.join + "  end\nend\n"
end

# Checks `body` as the statements of `Main.new`, after `extra` declarations.
private def check_main(body : String, extra : String = "") : {Int32, String}
  dir = File.tempname("hash")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), main_source(body, extra))
  err = IO::Memory.new
  {Driver.check(dir, err), err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

# Builds and runs `body` as the statements of `Main.new`.
private def run_main(body : String, extra : String = "") : {Int32, String}
  dir = File.tempname("hash")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "main.spk"), main_source(body, extra))
  err = IO::Memory.new
  code, binary = Driver.build(dir, File.join(dir, "bin"), err)
  return {code, err.to_s} unless code == 0
  stdout = IO::Memory.new
  status = Process.run(binary || raise("no binary"), output: stdout, error: err)
  {status.exit_code, status.success? ? stdout.to_s : err.to_s}
ensure
  FileUtils.rm_rf(dir) if dir
end

describe "Hash" do
  if HASH_PONYC.nil?
    pending "builds hashes (ponyc not found)"
  else
    it "rejects an empty literal without its types" do
      code, text = check_main("h = {}\n")
      code.should eq 1
      text.should contain "an empty hash literal needs 'of K => V'"
    end

    it "types a literal from its entries" do
      code, output = run_main("h = {1 => \"a\"}\nif s = h[1]?\n  env.out <~ print(s + \"b\")\nend\n")
      code.should eq(0), output
      output.should eq "ab\n"
    end

    it "types a literal whose values are a local and a literal" do
      code, output = run_main("n : Int64 = 5\nh = {\"a\" => n, \"b\" => 6_i64}\nenv.out <~ print(\"\#{h.size} \#{h[\"b\"]?}\")\n")
      code.should eq(0), output
      output.should eq "2 6\n"
    end

    it "gives the value for h[k]! and fails into rescue for a missing key" do
      code, output = run_main(<<-'SPK')
        h = {"a" => 1}
        begin
          env.out <~ print("#{h["a"]!}")
          env.out <~ print("#{h["z"]!}")
        rescue
          env.out <~ print("missing")
        end
        SPK
      code.should eq(0), output
      output.should eq "1\nmissing\n"
    end

    it "rewords the error for a bare lookup that can fail" do
      code, text = check_main("h = {\"a\" => 1}\nx = h[\"x\"]\n")
      code.should eq 1
      text.should contain "this call can fail: mark it with `!` to handle the failure, as in `h[k]!`, `a[i]! = v` or `x.first!`; for a lookup, `h[k]?` gives nil instead"
    end

    it "gives nil when deleting a missing key" do
      code, output = run_main("h = {\"a\" => 1}\ng = h.delete(\"zz\")\nenv.out <~ print(\"\#{g.nil?} \#{h.size}\")\n")
      code.should eq(0), output
      output.should eq "true 1\n"
    end

    it "rejects entries into a hash" do
      code, output = run_main("r = {\"a\" => 1, \"b\" => 60}.reject { |k, v| v > 50 }\nenv.out <~ print(\"\#{r.size} \#{r.has_key?(\"a\")}\")\n")
      code.should eq(0), output
      output.should eq "1 true\n"
    end

    it "takes a yielded tuple apart for a block with several parameters" do
      extra = <<-SPK + "\n"
        class Pairs
          def self.new
          end

          def pairs
            yield({1, 2})
          end
        end
        SPK
      code, output = run_main("Pairs.new.pairs do |a, b|\n  env.out <~ print(\"\#{a} \#{b}\")\nend\n", extra)
      code.should eq(0), output
      output.should eq "1 2\n"
    end

    it "keeps a caller's local when a block names a parameter of the same name" do
      extra = <<-SPK + "\n"
        class Bag
          def self.new
          end

          def each_item
            yield 1
            yield 2
          end
        end
        SPK
      code, output = run_main("x : Int32 = 5\nBag.new.each_item do |x|\n  env.out <~ print(\"in \#{x}\")\nend\nenv.out <~ print(\"after \#{x}\")\n", extra)
      code.should eq(0), output
      output.should eq "in 1\nin 2\nafter 5\n"
    end

    it "runs the prelude's methods on fields, and on what a call gives" do
      extra = <<-SPK
        class Dog
          getter name : String
          def self.new(name : String)
            @name = name
          end
        end
        class Kennel
          @dogs : Array(Dog) = [Dog.new("rex"), Dog.new("ann")]
          @ages : Hash(String, USize) = {"rex" => 3, "ann" => 2} of String => USize
          @by : Hash(String, Dog) = {} of String => Dog
          def named(n : String) : String
            d = @dogs.find { |x| x.name == n }
            if d
              d.name
            else
              "none"
            end
          end
          def has?(n : String) : Bool
            @ages.has_key?(n) || @by.has_key?(n)
          end
          def age(n : String) : USize
            @ages.fetch(n, 0)
          end
          def names : Array(String)
            @ages.keys.sort
          end
          def total : USize
            @ages.values.sum
          end
          def big : Array(String)
            @dogs.select { |x| x.name.size > 1 }.map { |x| x.name }.sort_by { |w| w.size }.reverse
          end
          def oldest : USize
            @ages.values.max? || 0
          end
        end

        SPK
      body = <<-'SPK'
        k = Kennel.new
        env.out <~ print("#{k.named("ann")} #{k.named("zed")} #{k.has?("rex")} #{k.has?("zed")} #{k.age("rex")} #{k.age("q")} #{k.names.join(",")} #{k.total} #{k.oldest} #{k.big.join(",")}")
        env.out <~ print(k.names.map { |n| n.upper }.join("/"))

        SPK
      run_main(body, extra).should eq({0, "ann none true false 3 0 ann,rex 5 3 ann,rex\nANN/REX\n"})
    end

    it "runs a block method on a field of an outer block's parameter" do
      extra = "class Job\n  getter needs : Array(String) = [\"a\", \"b\"]\nend\n"
      run_main("jobs = [Job.new, Job.new]\nfound = 0\njobs.each do |j|\n  found += 1 if j.needs.any? { |n| n == \"b\" }\nend\nenv.out <~ print(\"\#{found}\")\n", extra).should eq({0, "2\n"})
    end

    it "orders and maps the keys by a block that looks each up" do
      run_main(<<-SPK).should eq({0, "a,b,c\n2,2,5\nb,c\n"})
        h = {"b" => 2, "a" => 2, "c" => 5} of String => Int32
        sorted = h.keys.sort.sort_by { |w| h[w]? || 0 }
        env.out <~ print(sorted.join(","))
        env.out <~ print(sorted.map { |w| h[w]? || 0 }.join(","))
        keys = h.keys
        env.out <~ print(keys.select { |w| w != "a" }.sort.join(","))

        SPK
    end

    it "looks up in a hash that a getter gives" do
      extra = "class Store\n  getter counts : Hash(String, Int32) = {\"a\" => 2} of String => Int32\nend\n"
      run_main(<<-'SPK', extra).should eq({0, "2 nil 7\n"})
        store = Store.new
        found = store.counts["a"]?
        other = store.counts["b"]! rescue 7
        env.out <~ print("#{found} #{store.counts["b"]?} #{other}")

        SPK
    end
  end
end
