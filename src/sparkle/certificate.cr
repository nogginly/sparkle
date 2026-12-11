require "json"
require "file_utils"
require "digest/sha256"
require "./drops"
require "./smt"

module Sparkle
  # What `build --certificate DIR` relied on, written so that others can
  # check it again (docs/drop-proved-design.md): a manifest of tools,
  # flags and hashes with an entry per dropped check, the `prove` report,
  # one SMT-LIB query per obligation behind a dropped check, and a digest
  # of the manifest that names the whole build.
  module Certificate
    SPARKLE = {{ system("git -C " + __DIR__ + " describe --always --dirty 2>/dev/null || echo unknown").stringify.strip }}

    # How a source from the Sparkle library is recorded: by its path in
    # the library, after this prefix.
    LIBRARY = "@library/"

    # The parts of a build a certificate records. `files` are the build's
    # sources, `package` the root package's directory, `library` the
    # Sparkle library's, if any, and `tools` the version of each tool.
    record Build, files : Array(String), package : String, library : String?, binary : String, flags : Array(String), tools : Hash(String, String)

    def self.sha256(bytes : String | Bytes) : String
      Digest::SHA256.hexdigest(bytes)
    end

    # Writes the certificate of `build` into `dir`, replacing its queries.
    def self.write(dir : String, build : Build, drops : Drops, report : String) : Nil
      Dir.mkdir_p(dir)
      FileUtils.rm_rf(File.join(dir, "queries"))
      Dir.mkdir_p(File.join(dir, "queries"))
      File.write(File.join(dir, "report.txt"), report)
      recorded = build.files.to_h { |file| {file, record(file, build)} }
      count = 0
      checks = drops.used.map { |name| {name, drops.relied(name)} }.sort_by! do |_, relied|
        o = relied.first.obligation
        {recorded[o.path]? || o.path, o.line, o.col}
      end
      manifest = JSON.build(indent: "  ") do |json|
        json.object do
          json.field("binary") { file_entry(json, File.basename(build.binary), File.read(build.binary)) }
          json.field("checks") do
            json.array do
              checks.each do |name, relied|
                o = relied.first.obligation
                json.object do
                  json.field "col", o.col
                  json.field "file", recorded[o.path]? || o.file
                  json.field "kinds", relied.map(&.obligation.what).uniq!.sort!
                  json.field "line", o.line
                  json.field "methods", relied.map(&.obligation.method).uniq!.sort!
                  json.field "name", relative(name, recorded)
                  json.field("queries") do
                    json.array do
                      relied.each do |each|
                        count += 1
                        path = "queries/#{count.to_s.rjust(4, '0')}.smt2"
                        text = Smt.script(each.query)
                        File.write(File.join(dir, path), text)
                        file_entry(json, path, text)
                      end
                    end
                  end
                end
              end
            end
          end
          json.field "flags", build.flags
          json.field("report") { file_entry(json, "report.txt", report) }
          json.field("sources") do
            json.array { recorded.to_a.sort_by(&.[1]).each { |file, path| file_entry(json, path, File.read(file)) } }
          end
          json.field("tools") { json.object { build.tools.to_a.sort.each { |tool, version| json.field tool, version } } }
        end
      end
      manifest += "\n"
      File.write(File.join(dir, "manifest.json"), manifest)
      File.write(File.join(dir, "digest"), sha256(manifest) + "\n")
    end

    private def self.file_entry(json : JSON::Builder, path : String, bytes : String) : Nil
      json.object do
        json.field "path", path
        json.field "sha256", sha256(bytes)
      end
    end

    # A source's path as the certificate records it: in the library, or
    # relative to the root package's directory.
    private def self.record(file : String, build : Build) : String
      full = File.expand_path(file)
      if (library = build.library) && full.starts_with?(File.expand_path(library) + "/")
        return LIBRARY + full[File.expand_path(library).size + 1..]
      end
      Path[full].relative_to(File.expand_path(build.package)).to_s
    end

    # A check's name with its sources' paths as recorded.
    private def self.relative(name : String, recorded : Hash(String, String)) : String
      recorded.keys.sort_by!(&.size).reverse_each.reduce(name) { |text, file| text.gsub(file, recorded[file]) }
    end

    # Checks the certificate in `dir` against the sources in `package`,
    # reading library sources from `library`; runs each query on `solver`,
    # and with `binary`, hashes it. Prints a line per step to `output`.
    # Returns 1 when any step fails.
    def self.verify(dir : String, package : String, library : String?, binary : String?, solver : String, output : IO) : Int32
      manifest_path = File.join(dir, "manifest.json")
      unless File.exists?(manifest_path)
        output.puts "manifest: no manifest.json in #{dir}"
        return 1
      end
      text = File.read(manifest_path)
      manifest = JSON.parse(text)
      proof = [
        step(output, "manifest") { manifest_problems(dir, text, manifest) },
        step(output, "sources") { source_problems(manifest, package, library) },
        step(output, "queries") { query_problems(dir, manifest, solver) },
      ].all?
      output.puts proof ? "proof: these sources carry the certificate's proof" : "proof: not shown"
      unless binary
        output.puts "binary: not checked (give --binary PATH)"
        return proof ? 0 : 1
      end
      built = step(output, "binary") do
        expected = manifest["binary"]["sha256"].as_s
        !File.exists?(binary) ? ["#{binary} not found"] : sha256(File.read(binary)) == expected ? [] of String : ["#{binary} is not the certified binary"]
      end
      proof && built ? 0 : 1
    rescue e : JSON::ParseException | KeyError | TypeCastError
      output.puts "manifest: unreadable (#{e.message})"
      1
    end

    # Prints `name: ok`, with a count, or each problem the block finds.
    private def self.step(output : IO, name : String, & : -> Array(String) | {Array(String), String}) : Bool
      found = yield
      problems, detail = found.is_a?(Tuple) ? found : {found, ""}
      if problems.empty?
        output.puts "#{name}: ok#{detail.empty? ? "" : ", #{detail}"}"
        true
      else
        problems.each { |problem| output.puts "#{name}: #{problem}" }
        false
      end
    end

    private def self.manifest_problems(dir : String, text : String, manifest : JSON::Any) : {Array(String), String}
      problems = [] of String
      digest = File.join(dir, "digest")
      actual = sha256(text)
      unless File.exists?(digest) && File.read(digest).strip == actual
        problems << "the digest does not match manifest.json"
      end
      entries = [manifest["report"]] + manifest["checks"].as_a.flat_map(&.["queries"].as_a)
      entries.each do |entry|
        path = File.join(dir, entry["path"].as_s)
        unless File.exists?(path) && sha256(File.read(path)) == entry["sha256"].as_s
          problems << "#{entry["path"].as_s} does not match its hash"
        end
      end
      {problems, "digest #{actual}"}
    end

    private def self.source_problems(manifest : JSON::Any, package : String, library : String?) : {Array(String), String}
      problems = [] of String
      sources = manifest["sources"].as_a
      sources.each do |entry|
        path = entry["path"].as_s
        file = if path.starts_with?(LIBRARY)
                 library ? File.join(library, path[LIBRARY.size..]) : nil
               else
                 File.join(package, path)
               end
        if file.nil? || !File.exists?(file)
          problems << "#{path} not found"
        elsif sha256(File.read(file)) != entry["sha256"].as_s
          problems << "#{path} differs"
        end
      end
      listed = sources.map(&.["path"].as_s).to_set
      Dir.glob(File.join(package, "*.spk")).each do |file|
        name = File.basename(file)
        problems << "#{name} is not in the certificate" unless listed.includes?(name)
      end
      {problems, "#{sources.size} files"}
    end

    private def self.query_problems(dir : String, manifest : JSON::Any, solver : String) : {Array(String), String}
      problems = [] of String
      paths = manifest["checks"].as_a.flat_map(&.["queries"].as_a.map(&.["path"].as_s))
      paths.each do |path|
        answer = solve(solver, File.join(dir, path))
        problems << "#{path}: #{answer}, not unsat" unless answer == "unsat"
      end
      {problems, "#{paths.size} unsat by #{File.basename(solver)}"}
    end

    # The solver's first line for the query in `file`.
    private def self.solve(solver : String, file : String) : String
      output = IO::Memory.new
      Process.run(solver, [file], output: output, error: Process::Redirect::Close)
      output.to_s.lines.first?.try(&.strip) || "no answer"
    rescue File::NotFoundError | IO::Error
      "#{solver} not found"
    end
  end
end
