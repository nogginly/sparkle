# Developing Sparkle

How to build, test and change this shard. For how it works, see [DESIGN.md](DESIGN.md).

## Dependencies

1. Make sure you have the Crystal toolchain installed, version 1.19 or later (`ameba` 1.7 needs it).
   - via `brew install crystal` for macOS and Linux (if you are so inclined)
   - or directly [install Crystal](https://crystal-lang.org/install/) from the website
2. `make` and `curl`. On Linux, also `lld` (for example `apt-get install lld`): the Pony compiler's own objects in `libponyc-standalone.a` are LLVM bitcode, which GNU `ld` cannot read.
3. The Pony compiler, `ponyc`. `make ponyc` fetches it; see below. It is needed to build Sparkle, not only to test it: `bin/sparkle` links its `libponyc-standalone.a`, and the shim compiles against the headers in the `vendor/ponyc` submodule.
4. `z3`, only for `sparkle prove`, `--prove` and their specs; `ssh-keygen` (OpenSSH), only for certificate signing and its specs (`apt-get install z3`, `brew install z3` or `pip install z3-solver`). Those specs are pending without it.
5. Only to build `ponyc` from source: Clang, CMake 3.25 or later, Python 3, and the zlib and OpenSSL development headers.

Sparkle has no runtime shard dependencies. Its one development dependency is the linter, `ameba`.

## Build

### Dependency check

Run the following to install shards and build `ameba` the first time, or when dependencies change.

```sh
make ameba
```

### First time

```sh
git submodule update --init
```

```sh
make ponyc
```

```sh
make build
```

`make ponyc` downloads the prebuilt Pony release matching `vendor/ponyc/VERSION` into `.tools/ponyc`. It supports macOS and Linux, on Apple silicon/arm64 and x86-64.

Host  | Note
------|--------------------------------------------------------------------------------------------------------------------------------
macOS | Needs Xcode or its Command Line Tools (`xcode-select --install`), new enough to read the Pony release's LLVM bitcode: Xcode 26 for Pony 0.78.2. An older one fails to link `bin/sparkle` with "Invalid bitcode version"
Linux | Pony publishes builds per distribution. Set `PONYC_DISTRO` (for example `ubuntu24.04`) if yours is not detected or has no build
Linux with Homebrew's Crystal | `bin/sparkle` needs Crystal's garbage collector, `libgc.so.1`, which Homebrew keeps in its own prefix. Without it, `bin/sparkle` stops with "error while loading shared libraries: libgc.so.1". Add `export LD_LIBRARY_PATH="$(brew --prefix)/lib:$LD_LIBRARY_PATH"` to your shell's profile

On any other host, use `make ponyc-source`.

### Actions

Command                          | Description
---------------------------------|------------------------------------------------------
`make build`                     | Build the translator into `bin/sparkle`
`make test`                      | Build the translator, as some specs run `bin/sparkle`, then run all specs, each file in its own process (one process for the whole suite runs out of memory); `make test SPECS=spec/lexer_spec.cr` runs one
`crystal spec --order random`    | Run the specs in random order
`UPDATE_GOLDEN=1 crystal spec spec/e2e_spec.cr` | Rewrite every example's `expected.ast` (the lowered tree)
`make lint`                      | Lint all source code (`bin/ameba src spec`)
`make certify`                   | Certify and verify each Savina benchmark and `examples/contracts` into `.certify/`, as CI does (about 5 minutes)
`make ameba`                     | Install shards and build `bin/ameba`, unless `shards check` passes and `bin/ameba` exists
`crystal tool format`            | Format all source code
`make ponyc`                     | Install the prebuilt `ponyc` into `.tools/`
`make ponyc-source`              | Build `ponyc` from the submodule (about an hour) and install it in `.tools/ponyc`
`make ponyc-source-install`      | Install an already built `ponyc` from the submodule in `.tools/ponyc`
`make install [PREFIX=DIR]`      | Install `sparkle` with the Pony library it builds against into one directory, `~/.local/sparkle` by default; see below
`make uninstall [PREFIX=DIR]`    | Remove that directory
`make clean`                     | Remove `bin/sparkle` and `.sparkle/`; keeps `bin/ameba`
`make distclean`                 | As `clean`, and remove all of `bin/` and `.tools/` too
`bin/sparkle translate PATH`     | Print the lowered tree of a program, `PATH` being its first file or the directory of its `main.spk`, in ponyc's AST notation
`bin/sparkle check PATH`         | Type-check a program without generating code; `--wrapping` lists the operations that wrap
`bin/sparkle run PATH [-- args]` | Compile, unoptimised, and run a program; `--release` optimises, and `--prove` drops the checks proved to hold, with `build` too
`bin/sparkle caps PATH...`       | Count capability annotations per file
`bin/sparkle spec [PATH]`        | Run a project's examples, `spec/**/*_spec.spk`; `-e TEXT`, `FILE:LINE`, `--timeout SECONDS`
`bin/sparkle format [PATH]`      | Lay out `.spk` files in one way; `--check` only names those that would change
`bin/sparkle lint [PATH]`        | Name what is probably a mistake in `.spk` files: unused names, the same thing twice, examples that test nothing
`bin/sparkle prove PATH`         | Spike: prove that a program's checks cannot fail; needs `z3`; `--strict` also fails when a method states no contract or changes a field that no clause names, or a clause says nothing
`bin/sparkle verify-cert FILE`   | Re-check a certificate that `build --certificate FILE` wrote
`bin/sparkle sign-cert FILE KEY` | Add a signature to a certificate

### Install

`make install` builds `bin/sparkle` and puts everything it needs in one directory, so it runs without this checkout:

```
~/.local/sparkle/
├── bin/sparkle           the compiler
├── lib/pony/             Pony's packages/ and lib/<arch>/ (runtime), from .tools/ponyc
├── share/sparkle/stdlib/ the Sparkle library, once the repository has one
├── share/sparkle/skills/ the language skill and reference, for coding agents
├── share/sparkle/editors/vscode/ syntax highlighting; install says how to load it
└── .sparkle-install      marker, with the Sparkle and Pony versions
```

Add `~/.local/sparkle/bin` to `PATH`. To teach a coding agent the language, point it at `share/sparkle/skills/sparkle`; for Claude Code, `ln -s ~/.local/sparkle/share/sparkle/skills/sparkle ~/.claude/skills/sparkle`. `make install` again replaces the directory whole, and `make uninstall` deletes it; both pass `PREFIX=DIR` for another location. `script/install.sh` does the work: it builds the new copy beside the old one and swaps it in, and it refuses a `PREFIX` that exists without the marker, so it never deletes a directory it did not make. An installed `sparkle` uses its own `lib/pony` unless `SPARKLE_PONYC` names another Pony.

## Where things are

Path             | Holds
-----------------|-----------------------------------------------------------------
`src/sparkle/`   | The translator, one file per layer
`spec/`          | Test specs, mirroring `src/sparkle/*`
`spec/fixtures/` | Programs that must fail to compile, for the diagnostics specs
`examples/`      | Runnable programs, each with its golden tree and expected output
`docs/`          | The translation rules, and the `libponyc` spike's findings
`src/hunt/`      | The hunt for false proofs: random programs, proved and then run
`spike/`         | Experiments that settled a question, each with its findings in `docs/` or a README
`skills/sparkle/` | The language skill and reference, for users and coding agents
`editors/vscode/` | Syntax highlighting for VS Code and VSCodium ([README](editors/vscode/README.md))
`vendor/ponyc/`  | Pony, as a git submodule pinned to a release tag
`.tools/`        | The downloaded `ponyc` (not committed)
`lib/`           | Installed shards, which is only `ameba` (not committed)
`script/`        | `install.sh`, behind `make install` and `make uninstall`
`.sparkle/`      | Built binaries (not committed)

## Using `ops`

> Not required unless you are so inclined.

The `ops` tool provides an alternative way to define task recipes. It can be installed in one of the following ways:
  - as a gem via `gem install ops_team` or
  - as a tool via `brew tap nickthecook/crops && brew install ops`

The following `ops` actions wrap calls to `make` when the `Makefile` offers an action. CI workflow will have access to `make` and toolchains so they are the priority to maintain. Using `ops` is a convenience.

Command                | Description
-----------------------|-----------------------------------------------------------------------
`ops up`               | Gets everything setup, including shards, `ponyc`, submodule init, etc.
`ops lint`             | Run `ameba` on the source code
`ops build` or `b`     | Runs `make build`
`ops test`             | Runs `ops lint` first, then `make test`
`ops clean`            | Clears Crystal build caches and runs `make clean`
`ops run CRYSTAL_FILE` | Helper to run individual Crystal programs from source
`ops sparkle`          | Runs `bin/sparkle` assuming it's been built.

## Testing

### How the specs are arranged

```mermaid
flowchart TD
    U["Unit specs<br/>lexer, parser, rules, lowerer, pony_type,<br/>diagnostics, cap_stats, driver"] --> E["End-to-end specs<br/>build each example, run it,<br/>compare with expected.out,<br/>compare its tree with expected.ast"]
    E --> F["Failing fixtures<br/>spec/fixtures/*: errors land on the right Sparkle line"]
```

Tier       | File                   | Needs a Pony installation
-----------|------------------------|--------------------------
Unit       | `spec/<layer>_spec.cr` | Only `rules`, `lowerer` and `driver`
End-to-end | `spec/e2e_spec.cr`     | Yes
Docs       | `spec/docs_spec.cr`    | Yes

The unit tier proves the translator produces the Pony we expect. The `rules` and `lowerer` specs write the expected Pony by hand and compare the lowered tree with ponyc's parse of it, so they need the compiler. The end-to-end tier proves that the examples compile and run, and holds the goldens. Each example has `expected.ast`, the lowered tree that the build compiles (what `sparkle translate` prints), and `expected.out`, the output of its run.

### Things that will bite you

- **Nothing builds before `make ponyc`.** `bin/sparkle` and the spec binary link the compiler from `.tools/ponyc`; without it the build stops and says so. End-to-end specs are still skipped, not failed, if no Pony installation is found at run time, and a run that reports pending specs has not checked that the generated Pony compiles.
- **`bin/sparkle` is about 160 MB and takes about 10 seconds to link**, because it holds the Pony compiler with LLVM.
- **`UPDATE_GOLDEN=1` accepts whatever the lowerer builds.** Read the diff of every `expected.ast` before committing it.
- **`expected.out` is maintained by hand.** Nothing regenerates it.
- **Actors run concurrently.** An example whose output order depends on message timing will fail now and then. Have one actor do all the printing, as `examples/ring` does.
- **`make ponyc-source` downloads Google Benchmark and GoogleTest from `github.com`.** On a restricted network that step fails, and the build with it.
- **The submodule's LLVM checkout is about 2.6 GB.** It is only fetched by `make ponyc-source`, never by `make ponyc`.

### The hunt for false proofs

A false counterexample is a nuisance; a false proof is a lie. `make hunt` looks for the second kind, with the running program as the referee:

```mermaid
flowchart LR
  W[Write a random program<br/>from a seed] --> P[Prove it]
  P --> Q{{Every clause proved?}}
  Q -- no --> D[Drop those that are not] --> P
  Q -- yes --> R[Build it with every check on,<br/>run it 200 times]
  R --> S{{Does a check that is proved stop it?}}
  S -- yes --> F[A false proof]
  S -- no --> N[Next seed]
  style F stroke:#c33,stroke-width:3px
```

- `make hunt SEED=500 COUNT=40` tries 40 programs from seed 500, at a few seconds each, as it does not ask z3 for the smallest counterexample (`SPARKLE_SMALLEST_MS=0`). Without `SEED`, the clock gives one. Each find is printed with the arguments that show it, and its program stays in `.hunt/SEED/main.spk`.
- `not in the report` means that a check stopped the program and `prove` never mentioned it.
- `src/hunt/writer.cr` writes the programs, `src/hunt/hunter.cr` judges them. **When the prover learns a type or a method, teach the writer to use it**: the hunt says nothing of what it never writes.
- `spec/hunt_spec.cr` hunts in two seeds, and checks that a prover which lies is caught.
- It compares proofs with runs, so it cannot find a mistake that both share, nor a clause that says less than its author meant.
- **How far to trust it.** A hunt that finds nothing is only as good as what it would have found, so six mistakes were planted in the prover, one at a time, and hunted from seed 7000, where the real prover has no false proof:

  | Planted mistake | Programs that show it |
  |---|---|
  | What a branch assumes stays true after it | 34 of 41 |
  | A loop's `break` is forgotten after the loop | 6 of 41 |
  | An `Int32`'s largest value is off by one | 4 of 41 |
  | An array changed in a loop keeps its size | 3 of 70 |
  | A call leaves one field as it was | 2 of 70 |
  | An object changed in a loop keeps its fields | 0 of 70 |

  A mistake about one rare combination needs hundreds of programs, or a spec that names it.

### Fixtures

Each directory under `spec/fixtures/` holds a `main.spk` that `ponyc` must reject. The end-to-end spec asserts on the rewritten error: the Sparkle file and line, the source excerpt, and types printed in Sparkle syntax.

Fixture          | Proves
-----------------|-------------------------------------------------------
`undefined_name` | An error is reported at the Sparkle line and column
`iso_mismatch`   | Capability and type errors print types the Sparkle way

## Working on the code

A change to the language usually touches the layers in order. Follow the same path.

```mermaid
flowchart LR
    R["1. Add the rule to<br/>docs/step1-spec.md"] --> P["2. Lexer or parser<br/>+ unit spec"]
    P --> E["3. Lowerer<br/>+ unit spec"]
    E --> X["4. Use it in an example"]
    X --> D["5. Document it in<br/>skills/sparkle/reference/"]
    D --> G["6. Regenerate goldens,<br/>read the diff"]
    G --> T["7. make test<br/>with ponyc installed"]
    T --> L["8. make lint,<br/>sparkle lint,<br/>crystal tool format,<br/>sparkle format"]
```

1. Write the rule in [docs/step1-spec.md](docs/step1-spec.md) first: Sparkle on the left, Pony on the right.
2. Teach the lexer or parser the syntax, with a spec.
3. Teach the lowerer the translation, with a spec in `spec/rules_spec.cr`: the Sparkle, and the Pony it must lower to.
4. Use the feature in an example under `examples/`, or add a new one with `main.spk`, `expected.ast` and `expected.out`.
5. Describe it for users on its page in `skills/sparkle/reference/`, with a small example (see below). A new keyword also goes in `editors/vscode/syntaxes/sparkle-injection.tmLanguage.json`; `spec/editor_spec.cr` fails until it does.
6. Run `UPDATE_GOLDEN=1 crystal spec spec/e2e_spec.cr` and read the golden diff.
7. Run `make test` with `ponyc` installed, so the end-to-end tier runs.
8. Run `make lint`, `bin/sparkle lint`, `crystal tool format` and `bin/sparkle format`. Format before you regenerate the goldens if an example's lines move: they hold positions.

### Language docs

`skills/sparkle/` is a skill for coding agents and the user reference at once: `SKILL.md` is a one-screen overview with an index, and `reference/` has a page per feature. `spec/docs_spec.cr` compiles every `crystal` block in it, and in the learning questions under `learn/`:

- A block with `actor Main` is a whole program; one that starts with a declaration gets an empty `Main`; anything else runs as statements in `Main.new`, with `env` in scope.
- A `text` block right after a `crystal` block is the program's exact output: the program is built and run, which costs a few seconds. The files and commands on `projects.md` are written out and run as one project. A block with a `describe` is run with `sparkle spec`, and its report must contain each line of the `text`. Without one, it is only checked with `sparkle check`.
- A `prove` block anywhere below a `crystal` block, before the next one, lists lines that the program's `--prove` report, or what the build said, must contain.
- A `console` block below a `crystal` block is a terminal session, run in a new directory `app` holding the program as `main.spk`, with `bin/` first on the `PATH` (so run `make build` first): `$ ` lines are commands, `> ` lines continue them, and every other line must appear in their output. Keep the commands portable between Linux and macOS.
- A `crystal` block must be laid out as `sparkle format` does it: `spec/formatter_spec.cr` checks each one that parses. `bin/sparkle format -` formats what you paste.
- A whole program in the skill must be clean under `sparkle lint`: `spec/linter_spec.cr` checks each one. Those of `learn/` need not be.
- So a `crystal` block must compile. Show code that fails in prose, or as a compiler message in a `text` block that does not follow a `crystal` block.

To see what a snippet becomes, use `bin/sparkle translate PATH`, which prints the lowered tree that `build` compiles. To read it as Pony, write the Pony you expect by hand and run `ponyc --pass=parse --astmodule` on it; the two trees should match. Do this when `ponyc` reports an error you do not understand.

Keep `vendor/ponyc` unmodified during step 1. To move to a newer Pony, check out the new release tag in the submodule, then run `make ponyc` and `make test`.

### Continuous integration

`.github/workflows/ci.yml` runs on every pull request and on every push to `main`, on Linux (`ubuntu-24.04`, x86-64) and macOS (`macos-26`, arm64, whose default Xcode 26 can read the Pony release's bitcode; `macos-15`'s newest Xcode cannot). It installs the prebuilt `ponyc` (cached per `vendor/ponyc/VERSION`) and builds `ameba` (cached with `lib/` per Crystal version and `shard.lock`), then runs the build, the specs, `make lint`, `sparkle lint`, `crystal tool format --check` and `sparkle format --check`. It fails if any spec is pending, so the end-to-end tier always runs. A `certify` job on Linux runs `make certify` and keeps `.certify/` as the `certificates` artifact; on a push to `main`, an `attest` job, one per program, signs each binary's certificate with `actions/attest` (Sigstore, keyless, with the workflow's `id-token` and `attestations` permissions).

### Keeping the documents current

Document                                 | Update it when
-----------------------------------------|------------------------------------------------------
[README.md](README.md)                   | What Sparkle is, why it exists, or its status changes
[DESIGN.md](DESIGN.md)                   | A layer, a decision or the "Not built" list changes
[docs/step1-spec.md](docs/step1-spec.md) | A translation rule or a known gap changes
[docs/spike-libponyc.md](docs/spike-libponyc.md) | A spike finding is confirmed or overturned
DEVELOPMENT.md                           | The way to build, test or lint changes
[skills/sparkle/](skills/sparkle)         | A language feature, its syntax or a limit changes, from the user's side
[learn/](learn)                           | A change makes a question's answer wrong; or a new idea is worth a question
[editors/vscode/](editors/vscode)        | A keyword is added, or a word's meaning depends on a new position
[HANDOFF.md](HANDOFF.md)                 | A piece of work ends: rewrite it, do not append
[.claude/](.claude)                      | The way work is delegated, or a review yields a lesson for `implementer.md`

## Contributions

By invitation only for the time being.
