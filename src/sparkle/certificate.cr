require "json"
require "base64"
require "file_utils"
require "digest/sha256"
require "./drops"
require "./smt"

module Sparkle
  # What `build --certificate FILE` relied on, written so that others can
  # check it again (docs/drop-proved-design.md): an in-toto statement in a
  # DSSE envelope, whose subject is the binary and whose predicate holds
  # the tools, flags and sources' hashes, the `prove` report, and the
  # SMT-LIB queries behind each dropped check.
  module Certificate
    SPARKLE = {{ system("git -C " + __DIR__ + " describe --always --dirty 2>/dev/null || echo unknown").stringify.strip }}

    # The namespace of a certificate's SSH signature, so that it cannot be
    # taken for a signature made for another purpose.
    NAMESPACE = "sparkle-cert"

    # The version of the ponyc that is linked in.
    PONYC = {{ read_file("#{__DIR__}/../../vendor/ponyc/VERSION").strip }}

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

    # The DSSE payload type of an in-toto statement.
    PAYLOAD_TYPE = "application/vnd.in-toto+json"

    STATEMENT_TYPE = "https://in-toto.io/Statement/v1"

    # What a Sparkle certificate's predicate holds: the checks a build
    # dropped and what each relied on.
    PREDICATE_TYPE = "https://github.com/nogginly/sparkle/certificate/v1"

    # A DSSE signature: `sig` is the unarmoured SSH signature in base64,
    # `keyid` the key's fingerprint.
    record Signature, keyid : String, sig : String

    # A certificate as read: the statement's bytes, as signed, and its
    # signatures. `sigstore` says it came from a Sigstore bundle, as GitHub
    # attestations are, whose signatures `gh attestation verify` checks.
    record Envelope, payload : String, signatures : Array(Signature), sigstore : Bool = false

    # What the sources give when they are proved again: the droppable
    # checks, each with its queries' hashes, and the `trusted` methods.
    record Derived, checks : Hash(String, Array(String)), trusted : Array(String)

    # Raised when a certificate is not an envelope holding a Sparkle
    # statement.
    class Unreadable < Exception
    end

    # Raised when the files that a step needs cannot be written.
    class Unwritable < Exception
    end

    # Writes the certificate of `build` to `file`: its statement in an
    # envelope with no signatures.
    def self.write(file : String, build : Build, drops : Drops, report : String, trusted : Array(String) = [] of String) : Nil
      dir = File.dirname(file)
      Dir.mkdir_p(dir) unless dir.empty?
      File.write(file, envelope(Envelope.new(statement(build, drops, report, trusted), [] of Signature)))
    end

    # The in-toto statement of `build`, its keys sorted: the binary as
    # subject, and the dropped checks with their queries, the report, the
    # sources' hashes, the flags, the tools and, if there are any, the
    # `trusted` methods with their clauses as predicate.
    def self.statement(build : Build, drops : Drops, report : String, trusted : Array(String) = [] of String) : String
      recorded = build.files.to_h { |file| {file, record(file, build.package, build.library)} }
      checks = drops.used.map { |name| {name, drops.relied(name)} }.sort_by! do |_, relied|
        o = relied.first.obligation
        {recorded[o.path]? || o.path, o.line, o.col}
      end
      JSON.build(indent: "  ") do |json|
        json.object do
          json.field "_type", STATEMENT_TYPE
          json.field("predicate") do
            json.object do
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
                      json.field "queries", relied.map { |each| Smt.script(each.query) }
                    end
                  end
                end
              end
              json.field "flags", build.flags
              json.field "report", report
              json.field("sources") do
                json.array { recorded.to_a.sort_by(&.[1]).each { |file, path| file_entry(json, path, File.read(file)) } }
              end
              json.field("tools") { json.object { build.tools.to_a.sort.each { |tool, version| json.field tool, version } } }
              json.field("trusted") { json.array { trusted.each { |each| json.string each } } } unless trusted.empty?
            end
          end
          json.field "predicateType", PREDICATE_TYPE
          json.field("subject") do
            json.array do
              json.object do
                json.field("digest") { json.object { json.field "sha256", sha256(File.read(build.binary)) } }
                json.field "name", File.basename(build.binary)
              end
            end
          end
        end
      end + "\n"
    end

    # The envelope's JSON, keys sorted.
    def self.envelope(e : Envelope) : String
      JSON.build(indent: "  ") do |json|
        json.object do
          json.field "payload", Base64.strict_encode(e.payload)
          json.field "payloadType", PAYLOAD_TYPE
          json.field("signatures") do
            json.array do
              e.signatures.each do |signature|
                json.object do
                  json.field "keyid", signature.keyid
                  json.field "sig", signature.sig
                end
              end
            end
          end
        end
      end + "\n"
    end

    # Reads the certificate in `file`: a DSSE envelope, a Sigstore bundle
    # holding one, or JSON Lines of bundles, as `gh attestation download`
    # writes, of which the first whose statement is a Sparkle certificate.
    # Raises `Unreadable` when there is no envelope of an in-toto statement.
    def self.read(file : String) : Envelope
      raise Unreadable.new("#{file} not found") unless File.file?(file)
      text = File.read(file)
      documents = begin
        [JSON.parse(text)]
      rescue JSON::ParseException
        text.lines.reject(&.blank?).map { |line| JSON.parse(line) }
      end
      envelopes = documents.map { |document| envelope_in(document["bundle"]? || document) }
      envelopes.find { |e| sparkle?(e.payload) } || envelopes.first? || raise Unreadable.new("#{file} is empty")
    rescue e : JSON::ParseException | KeyError | TypeCastError | Base64::Error
      raise Unreadable.new(e.message)
    end

    private def self.envelope_in(document : JSON::Any) : Envelope
      json = document["dsseEnvelope"]? || document
      raise Unreadable.new("payload type is not #{PAYLOAD_TYPE}") unless json["payloadType"]?.try(&.as_s?) == PAYLOAD_TYPE
      payload = String.new(Base64.decode(json["payload"].as_s))
      signatures = (json["signatures"]?.try(&.as_a?) || [] of JSON::Any).map do |each|
        Signature.new(each["keyid"]?.try(&.as_s?) || "", each["sig"].as_s)
      end
      Envelope.new(payload, signatures, !document["dsseEnvelope"]?.nil?)
    end

    private def self.sparkle?(payload : String) : Bool
      JSON.parse(payload)["predicateType"]?.try(&.as_s?) == PREDICATE_TYPE
    rescue JSON::ParseException
      false
    end

    # DSSE's pre-authentication encoding of `payload`: the bytes a
    # signature covers.
    def self.pae(payload : String) : String
      "DSSEv1 #{PAYLOAD_TYPE.bytesize} #{PAYLOAD_TYPE} #{payload.bytesize} #{payload}"
    end

    private def self.file_entry(json : JSON::Builder, path : String, bytes : String) : Nil
      json.object do
        json.field "path", path
        json.field "sha256", sha256(bytes)
      end
    end

    # A source's path as the certificate records it: in the library, or
    # relative to the root package's directory.
    def self.record(file : String, package : String, library : String?) : String
      full = File.expand_path(file)
      if library && full.starts_with?(File.expand_path(library) + "/")
        return LIBRARY + full[File.expand_path(library).size + 1..]
      end
      Path[full].relative_to(File.expand_path(package)).to_s
    end

    # A check's name with its sources' paths as recorded.
    private def self.relative(name : String, recorded : Hash(String, String)) : String
      recorded.keys.sort_by!(&.size).reverse_each.reduce(name) { |text, file| text.gsub(file, recorded[file]) }
    end

    # The hashes of the queries each droppable name in `names` relies on,
    # by the name as a certificate records it: what `verify` compares with
    # the statement when it derives the proof again.
    def self.derived(names : Hash(String, Array(Drops::Relied)), files : Array(String), package : String, library : String?, trusted : Array(String)) : Derived
      recorded = files.to_h { |file| {file, record(file, package, library)} }
      Derived.new(names.to_h { |name, relied| {relative(name, recorded), relied.map { |each| sha256(Smt.script(each.query)) }} }, trusted)
    end

    # Adds to the certificate in `file` a signature by the SSH private
    # key `key`. Returns the problem when it cannot.
    def self.sign(file : String, key : String) : String?
      e = read(file)
      return "cannot sign: #{file} is a Sigstore bundle" if e.sigstore
      scratch do |dir|
        pae_file = File.join(dir, "pae")
        File.write(pae_file, pae(e.payload))
        error = IO::Memory.new
        status = Process.run("ssh-keygen", ["-Y", "sign", "-n", NAMESPACE, "-f", key, pae_file], output: Process::Redirect::Close, error: error)
        return "ssh-keygen could not sign: #{error.to_s.strip}" unless status.success?
        armoured = File.read("#{pae_file}.sig").lines.reject(&.starts_with?("-----")).join.gsub(/\s/, "")
        signature = Signature.new(fingerprint(key), Base64.strict_encode(Base64.decode(armoured)))
        File.write(file, envelope(Envelope.new(e.payload, e.signatures + [signature])))
        nil
      end
    rescue e : Unreadable | Unwritable
      "cannot sign: #{e.message}"
    rescue File::NotFoundError | IO::Error
      "ssh-keygen not found"
    end

    # The SSH fingerprint of `key`, or empty when ssh-keygen cannot tell.
    private def self.fingerprint(key : String) : String
      output = IO::Memory.new
      Process.run("ssh-keygen", ["-l", "-f", key], output: output, error: Process::Redirect::Close)
      output.to_s.split[1]? || ""
    end

    # Runs the block with a new temporary directory, removed after.
    private def self.scratch(& : String -> T) : T forall T
      dir = File.join(Dir.tempdir, "sparkle-cert-#{Process.pid}-#{Random::Secure.hex(6)}")
      begin
        Dir.mkdir_p(dir)
      rescue File::Error
        raise Unwritable.new("no files can be written in #{Dir.tempdir}: set TMPDIR to a directory where they can")
      end
      begin
        yield dir
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    # Checks the certificate in `file` against the sources in `package`,
    # reading library sources from `library`, and that it lists all of
    # `files`, the program's files or why they cannot be read; runs each query on `solver`;
    # when the certificate is from this `sparkle`, calls `derive` for the
    # hashes of the queries its prover finds in the sources (see
    # `derived`), or the reason it could not. With `signers`, an SSH
    # allowed-signers file, checks the signatures; with `binary`, hashes
    # it. Prints a line per step to `output`. Returns 1 when any step
    # fails.
    def self.verify(file : String, package : String, library : String?, binary : String?, solver : String, output : IO, signers : String? = nil, derive : Proc(Derived | String)? = nil, files : Proc(Array(String) | String)? = nil) : Int32
      e = read(file)
      statement = JSON.parse(e.payload)
      raise Unreadable.new("not an in-toto statement") unless statement["_type"]?.try(&.as_s?) == STATEMENT_TYPE
      raise Unreadable.new("not a Sparkle certificate") unless statement["predicateType"]?.try(&.as_s?) == PREDICATE_TYPE
      predicate = statement["predicate"]
      output.puts "statement: ok, digest #{sha256(e.payload)}"
      trusted = predicate["trusted"]?.try(&.as_a.map(&.as_s)) || [] of String
      trusted.each { |each| output.puts "trusted: #{each}" }
      proof = [
        step(output, "sources") { source_problems(predicate, package, library, files) },
        step(output, "queries") { query_problems(predicate, solver) },
      ].all?
      from = predicate["tools"]["sparkle"].as_s
      derived = if derive && from == SPARKLE
                  step(output, "derived") { derive_problems(predicate, trusted, derive.call) }
                else
                  output.puts "derived: not checked (certificate from sparkle #{from}, this is #{SPARKLE})"
                  nil
                end
      proof &&= derived != false
      output.puts case
      when !proof  then "proof: not shown"
      when derived then "proof: these sources carry the certificate's proof"
      else              "proof: the queries are unsat and the sources match; not derived"
      end
      signed = signature(output, e, signers)
      unless binary
        output.puts "binary: not checked (give --binary PATH)"
        return proof && signed ? 0 : 1
      end
      built = step(output, "binary") do
        expected = statement["subject"][0]["digest"]["sha256"].as_s
        !File.exists?(binary) ? ["#{binary} not found"] : sha256(File.read(binary)) == expected ? [] of String : ["#{binary} is not the certified binary"]
      end
      proof && signed && built ? 0 : 1
    rescue e : Unwritable
      output.puts "stopped: #{e.message}"
      1
    rescue e : Unreadable | JSON::ParseException | KeyError | TypeCastError | IndexError
      output.puts "statement: unreadable (#{e.message})"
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

    private def self.source_problems(predicate : JSON::Any, package : String, library : String?, files : Proc(Array(String) | String)?) : {Array(String), String}
      problems = [] of String
      sources = predicate["sources"].as_a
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
      case found = files.try(&.call)
      when String then problems << found if problems.empty?
      when Array
        found.each do |file|
          name = record(file, package, library)
          problems << "#{name} is not in the certificate" unless listed.includes?(name)
        end
      end
      {problems, "#{sources.size} files"}
    end

    private def self.derive_problems(predicate : JSON::Any, trusted : Array(String), derived : Derived | String) : {Array(String), String}
      return {[derived], ""} if derived.is_a?(String)
      found = derived.checks
      checks = predicate["checks"].as_a
      problems = checks.compact_map do |check|
        name = check["name"].as_s
        hashes = found[name]?
        next "#{name} is not proved droppable in these sources" unless hashes
        "#{name} has other queries in these sources" unless hashes == check["queries"].as_a.map { |query| sha256(query.as_s) }
      end
      problems << "the sources trust other methods: #{derived.trusted.empty? ? "none" : derived.trusted.join("; ")}" unless derived.trusted == trusted
      count = checks.sum(&.["queries"].size)
      {problems, "#{count} #{count == 1 ? "query matches" : "queries match"} sparkle #{SPARKLE}"}
    end

    # Checks the signatures of `e` against the allowed signers in
    # `signers`, and prints who signed. Returns whether the step passed.
    private def self.signature(output : IO, e : Envelope, signers : String?) : Bool
      if e.sigstore
        output.puts signers ? "signature: in a Sigstore bundle, which --signers cannot check" : "signature: in a Sigstore bundle; check it with gh attestation verify"
        return signers.nil?
      end
      if e.signatures.empty?
        output.puts signers ? "signature: none, though --signers was given" : "signature: none"
        return signers.nil?
      end
      unless signers
        output.puts "signature: #{e.signatures.size} not checked (give --signers FILE)"
        return true
      end
      scratch do |dir|
        pae_file = File.join(dir, "pae")
        File.write(pae_file, pae(e.payload))
        found = false
        e.signatures.each_with_index do |each, i|
          sig = File.join(dir, "#{i}.sig")
          File.write(sig, armour(each.sig))
          principals = IO::Memory.new
          Process.run("ssh-keygen", ["-Y", "find-principals", "-s", sig, "-f", signers], output: principals, error: Process::Redirect::Close)
          principal = principals.to_s.lines.first?.try(&.strip) || next
          found = true
          status = File.open(pae_file) do |input|
            Process.run("ssh-keygen", ["-Y", "verify", "-f", signers, "-I", principal, "-n", NAMESPACE, "-s", sig], input: input, output: Process::Redirect::Close, error: Process::Redirect::Close)
          end
          if status.success?
            output.puts "signature: ok, by #{principal}"
            return true
          end
        end
        output.puts found ? "signature: does not match the statement" : "signature: not by anyone in #{signers}"
        false
      end
    rescue File::NotFoundError | IO::Error
      output.puts "signature: ssh-keygen not found"
      false
    end

    # An SSH signature in base64, armoured as ssh-keygen reads it.
    private def self.armour(sig : String) : String
      "-----BEGIN SSH SIGNATURE-----\n#{sig.scan(/.{1,70}/).join('\n', &.[0])}\n-----END SSH SIGNATURE-----\n"
    end

    private def self.query_problems(predicate : JSON::Any, solver : String) : {Array(String), String}
      problems = [] of String
      count = 0
      scratch do |dir|
        predicate["checks"].as_a.each do |check|
          check["queries"].as_a.each_with_index do |query, i|
            count += 1
            path = File.join(dir, "#{count}.smt2")
            File.write(path, query.as_s)
            answer = solve(solver, path)
            problems << "#{check["name"].as_s}, query #{i + 1}: #{answer}, not unsat" unless answer == "unsat"
          end
        end
      end
      {problems, "#{count} unsat by #{File.basename(solver)}"}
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
