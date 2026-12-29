---
name: sparkle
description: Write, read, build and debug Sparkle (.spk) programs. Sparkle is Crystal's syntax on Pony's reference capabilities and actors, compiled by the `sparkle` command. Use when a task involves .spk files, the sparkle CLI, or Sparkle code.
---

# Sparkle

Sparkle reads like Crystal and behaves like Pony: Pony's types, reference capabilities, actors and standard library, with Crystal's `def … end`, blocks and string interpolation. A program is a `.spk` file with an `actor Main`, and the files it requires.

```crystal
actor Main
  def self.new(env : Env)
    name = "world"
    env.out <~ print("Hello, #{name}!")
  end
end
```

```text
Hello, world!
```

## Commands

`PATH` is the file the program starts in, or a directory whose `main.spk` that is.

| Command | Does |
|---|---|
| `sparkle check PATH` | Type-check a program, without generating code |
| `sparkle check --wrapping PATH` | As `check`, then list each operation that wraps (`&+`, `x.u8`, …) |
| `sparkle run PATH [-- args]` | Build a program, then run it |
| `sparkle spec [PATH]` | Run the tests in `spec/`, or in `PATH`; see [specs](reference/specs.md) |
| `sparkle format [PATH]` | Lay out the `.spk` files under `PATH` (default `.`) in the one standard way. `--check` only names those that would change |
| `sparkle lint [PATH]` | Name likely mistakes in the `.spk` files under `PATH` (default `.`): what is never read or called, the same thing twice, an example that tests nothing |
| `sparkle build PATH [-o DIR]` | Build into `.sparkle/bin/` (or `DIR`) |
| `-D NAME` | A build flag for ponyc. Overrides the OpenSSL flag Sparkle detects for `net`, as `-D openssl_3.0.x` or `-D libressl` |
| `--release` (with `build` or `run`) | Optimise the code, and check only `expects` contracts; builds take about twice as long |
| `sparkle prove PATH [--strict]` | Prove that overflows and contract clauses cannot fail; needs `z3`. `--strict` also fails, and names each one, when a method, private or not, states no contract, or changes a field and states no `guarantees`; see [the prover](reference/prover.md) |
| `--prove` (with `build` or `run`) | Leave out the overflow, conversion and contract checks `sparkle prove` shows cannot fail; needs `z3`. Prints `dropped A of B arithmetic checks and C of D contract checks` |
| `sparkle build PATH --certificate FILE` | As `--prove`, and write what it relied on to one file, `NAME.cert.json`: an in-toto statement in a DSSE envelope, with hashes and a query per dropped check; `--sign KEY` signs it with an SSH key |
| `sparkle verify-cert FILE [PATH]` | Re-check a certificate, or a GitHub attestation of one (`gh attestation download`), against the sources at `PATH`, deriving the proof again; `--binary FILE` checks the binary, `--signers FILE` the signature, `--solver CMD` uses another solver |
| `sparkle sign-cert FILE KEY` | Add a signature by an SSH key to a certificate |
| `sparkle translate PATH` | Print the Pony syntax tree it compiles, to see how code was read |

Errors are reported at `.spk` lines with types in Sparkle syntax. Fix the first error first. `check` is the fast way to see them; `run` also generates code.

## Writing a program

Unless asked for a single file, make a project: `src/main.spk` with `actor Main`, each type in its own file under `src/`, and `spec/spec_helper.spk` with a `spec/NAME_spec.spk` for each type. From the project's directory, repeat until all four pass, then run `sparkle lint`, which should print nothing, and `sparkle format`:

1. `sparkle check src` prints nothing.
2. `sparkle spec` reports `0 failures`.
3. `sparkle prove src --strict` reports `0 unproved` and lists no method that states no contract or changes a field without a `guarantees`, and no clause that says nothing, or you can say why. It needs `z3`.
4. `sparkle run src` prints what it should.

Read [projects](reference/projects.md) first: it has a complete small project to copy.

## Rules that differ from Crystal

Coming from Crystal or Ruby, read [from-crystal](reference/from-crystal.md) before writing code.

1. **Capabilities.** Every reference has one: `iso`, `trn`, `ref`, `val`, `box`, `tag`. Write it before the type: `val String`. A method can only read `self` unless declared `def ref`. A local set from a call, `words = s.split(" ")`, holds the value as its type usually is, `ref` for an `Array` and `val` for a `String`; write `x : iso T = …` to keep it `iso`. See [capabilities](reference/capabilities.md).
2. **Constructors** are `def self.new`, not `def initialize`; call them as `Foo.new`. Any other `def self.name` is a class method, as in Crystal: `Foo.name(…)`. A class whose fields all have defaults gets one for free.
3. **Fields** are `@name : Type`, private, and need a type.
4. **`x.name`** is a field read or a method call, whichever `x`'s type has. `x.@name` always reads a field.
5. **`!` and `?`.** `def first!` can fail and must be called as `first!`. `def empty?` is a predicate.
6. **Numbers.** `x = 0` is an `Int32` and `x = 1.5` a `Float64`. Types never mix silently: convert with `n.to_usize`, or declare `i : USize = 0`. Integer `+ - * / %`, unary `-` and conversions such as `n.to_u8` stop the program on overflow or division by zero; `&+ &- &*` and Pony's `n.u8` wrap, giving a wrong number in silence. Use them only where wrapping is the point, such as a hash, and never to be rid of an unproved check: read [the prover](reference/prover.md) before you act on what `sparkle prove` says.
7. **Blocks.** A method of yours that `yield`s is inlined at each call, as in Crystal. On Pony's types, `each`, `each_with_index` and `times` are loops, the prelude's methods (`map`, `select`, …) are inlined too, and any other block is a lambda. See [blocks](reference/blocks.md) and [collections](reference/collections.md).
8. **Contracts.** `expects`, `guarantees`, `modifies` and `maintains` lines open a method, type, loop or block body, `modifies` lists the fields and array slots that a method may change, and a `maintains` may also follow a loop's or block's statements as a checkpoint; each is checked at run time; a failure exits the program. See [contracts](reference/contracts.md).
9. **Actors.** Call a method and wait for its reply; post a message and go on. `on name(args)` declares a message handler, and `actor <~ name(args)` posts the message. Output order between actors is not fixed. See [actors](reference/actors.md).
10. **Spelling stays Crystal's.** Pony's types are written as Crystal writes types: type arguments in parentheses, `Array(Int32)`, not Pony's `Array[I32]`. Prefer Crystal's number names, `Int32` and `UInt8`; Pony's `I32` and `U8` also work.
11. **Printing.** `env.out <~ print(s)` posts a `String` to the output actor, which adds the newline: do not end `s` with `\n`.
12. **Several files.** As in Crystal, a file joins the program only by `require`: `require "./stack"` for `stack.spk` beside this one, `require "./shapes/*"` for all of a directory. See [files](reference/packages.md).
13. **Not supported:** macros other than the built-in `getter`, `setter` and `property` (`record`, `getter!`, `property!`), symbols, calls without parentheses that take arguments (`puts x`). See [limits](reference/limits.md).

## Reference

Read the page for the feature at hand.

| Page | Covers |
|---|---|
| [getting-started](reference/getting-started.md) | Installing, packages, `Main`, `env`, printing |
| [projects](reference/projects.md) | `src/` and `spec/`, the order of work, and a complete example with contracts and tests |
| [syntax](reference/syntax.md) | Comments, literals, variables, operators, strings |
| [types](reference/types.md) | Built-in types, unions, `?`, tuples, aliases, generics, `Proc` |
| [capabilities](reference/capabilities.md) | `iso` … `tag`, `recover`, `consume`, defaults |
| [classes](reference/classes.md) | `class`, `struct`, `primitive`, `trait`, `interface`, fields, methods, operators |
| [actors](reference/actors.md) | Actors, messages and handlers, sending data |
| [control-flow](reference/control-flow.md) | `if`, `unless`, `while`, `until`, `loop`, `case` |
| [blocks](reference/blocks.md) | Loops over collections, lambdas, `&.name` |
| [collections](reference/collections.md) | `map`, `select`, `reduce`, `min?`, `join` and the rest on `Array` |
| [library](reference/library.md) | Pony's `String`, parsing numbers, more `Array` methods, `env.args` and exit codes, in Sparkle's spelling |
| [enums](reference/enums.md) | `enum`, members, predicates, exhaustive `case` with `in` |
| [contracts](reference/contracts.md) | `expects`, `guarantees`, `modifies`, `maintains` on a type, loop or block, checkpoints, `old`, `result`, release builds, `trusted` wrappers around a library |
| [prover](reference/prover.md) | `sparkle prove`: its verdicts, what it relies on, what it cannot model, `--strict` and methods without a contract |
| [errors](reference/errors.md) | Partial methods (`!`), `raise`, `begin … rescue … ensure`, `unreachable` |
| [packages](reference/packages.md) | `require` of files, wildcards and libraries; laying out a project |
| [specs](reference/specs.md) | Tests: `describe`, `it`, `should`, `expect_stop`, testing actors |
| [networking](reference/networking.md) | Pony's `net`: TCP listeners and connections as actors |
| [from-crystal](reference/from-crystal.md) | What a Crystal programmer must unlearn |
| [from-pony](reference/from-pony.md) | Pony constructs and their Sparkle spelling |
| [limits](reference/limits.md) | What is not supported, and known gaps |
