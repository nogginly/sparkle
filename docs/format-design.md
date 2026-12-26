# `sparkle format`: a code formatter

Built as designed, in `src/sparkle/formatter.cr`. `sparkle format` lays out Sparkle source in one way, as `crystal tool format` does for Crystal, so that nobody, person or model, spends thought on it. The trials below were run by hand on 2026-12-26.

## What it does

```crystal
interface tag Sink
abstract on put( count:USize )
        expects count<=10
end


actor Small
  include Sink
  @n : USize=0   # the last one
  on put(n : USize)
      @n=n if n>0
  end
end
```

becomes

```crystal
interface tag Sink
  abstract on put(count : USize)
    expects count <= 10
end

actor Small
  include Sink
  @n : USize = 0 # the last one

  on put(n : USize)
    @n = n if n > 0
  end
end
```

A clause belongs to the method before it, whatever its indentation. A formatter shows that: it always puts the clause under its owner.

```text
sparkle format [PATH...]          rewrites the .spk files, and names those it changed
sparkle format --check [PATH...]  changes nothing, names the files it would change, and exits 1 if any
sparkle format -                  reads standard input, writes standard output, for editors
```

With no path it takes the current directory. Hidden files and directories, `.sparkle/` among them, are skipped. A file that does not parse is left alone and its error is printed as `check` prints it; the other files are still formatted, and the exit code is 1.

## The central choice: move the tokens, do not print the tree

There are two ways to write a formatter.

| | Print the syntax tree | Move the tokens |
|---|---|---|
| Output comes from | the parsed program | the source's own words, with new space between them |
| Comments | must be hung on tree nodes | stay between the tokens they were between |
| Can it lose something? | yes: the tree has already dropped `;`, spare parentheses and how a string was escaped | no word can be lost, as none is written afresh |
| Work | a printer for every node, kept in step with the parser | rules for space and indentation |

Think of a typist retyping a letter against a secretary straightening the page. **Move the tokens.**

The trial: from tokens alone, with a list of the words that open a block, how many lines would be indented as we indented them by hand?

| Source | Lines | Indented differently |
|---|---|---|
| `examples/`, `bench/`, `stdlib/`: 69 files | 4,310 | 3, all in one `rate = case size` |
| Three exercise programs written by models | 738 | 7, all in one `case` that starts mid-line |

All ten are one question of style, decision 1 below. But the first version of the trial mistook `return if x` for the start of a block, and one such mistake indents the rest of the file wrongly. So the formatter does not guess: the parser, which already decides these things, notes them as it reads.

```mermaid
flowchart LR
  S["Source"] --> L["Lexer<br/>tokens, each with its place in the source"]
  L --> C["Comments<br/>kept in a list of their own"]
  L --> P["Parser<br/>notes what each doubtful token is"]
  P --> F["Layout<br/>space, line breaks, indentation"]
  C --> F
  F --> Q{{"Same program?"}}
  Q -->|yes| W["Write the file"]
  Q -->|no| E["Report a fault,<br/>leave the file alone"]
  style Q stroke:#d97706,stroke-width:3px
```

What the parser notes:

| Written | What it may be |
|---|---|
| `if`, `unless`, `while`, `until`, `rescue` | the start of a block or clause, or a condition after a statement |
| `-` | minus, `a - 1`, or a sign, `-1` |
| `?` | part of `Int32?` and `a[i]?`, or a choice, `a ? b : c` |
| `\|` | a block's parameters, a union, or an operator |
| `{` | a block, a hash or a tuple |

## It must not change the program

Space matters in a few places: `a[i]? || b` is not `a[i] ? b : c`, and `expects (x)` is not `expects(x)`. The parser looks at the space before a token in 21 places. So before it writes a file, `sparkle format` reads its own output back and compares:

1. the tokens, in order, by their text in the source;
2. the comments, in order;
3. the two syntax trees, without their positions.

If any differ, that is a fault in the formatter: it says so, writes nothing, and exits 1. The check costs one more parse.

Positions do change, so the line numbers in a contract's failure or a certificate do too. A certificate covers exact bytes, so format before certifying.

## Rules

Crystal's, wherever Crystal has the same syntax, so that its formatter can settle an argument.

- **Indentation** is two spaces for each open block, bracket or type. `else`, `rescue`, `when`, `in` and `end` line up with the line that opened the block. A clause goes one step under its method, an abstract one too.
- **Line breaks are the author's.** No line is split or joined, however long. A line that continues the one before is indented one step more.
- **Blank lines:** at most one in a row, none just inside a block, and one between a method with a body and its neighbours.
- **Space:** one around an operator, after a comma, around the `:` of a type and inside a one-line block, `{ |x| x + 1 }`; none inside brackets, `[1, 2]`, or before the parenthesis of a call.
- **Comments** keep their text. One on its own line is indented as the line after it, or as the body when that line is an `end` or an `else`. One after code has a single space before it, and such comments on consecutive lines line up.
- **The file** ends with one newline, has no trailing space, and tabs that indent become spaces.
- **Left as written:** the inside of a string, `#{…}` included, numbers, and whether a space stands before a parenthesis or a bracket, as `f (x)` is not `f(x)`.

Two differences from Crystal follow from moving tokens and nothing else. Crystal adds a comma after the last element of a list that spans lines, which would be a new token. And it lines up `a ||` with the `b` on the next line, where our files indent `b` one step; inside a bracket, where the operands have lines of their own, both line them up.

There are no options and no configuration file.

## Decisions

1. **A block after `=` lines up with its first word,** A below, as in Crystal. Our files have it both ways, 1 against 3.

   ```crystal
   size = if n < 5        # A: as Crystal
            "small"
          else
            "large"
          end

   size = if n < 5        # B: from the start of the line
     "small"
   else
     "large"
   end
   ```

   It is also what a model wrote unasked. The price is that a change of name moves the lines below it, which B avoids.

2. **Columns are lined up as in Crystal**: consecutive constants, `LIMIT       = 10`, one-line `when`s, the pairs of a hash, one to a line, and trailing comments. Numbers stand to the right when every constant or `when` of the run is one. Constants with a type, which Crystal does not have, are not lined up.

3. **The command leaves Sparkle in Markdown alone.** The skill and `learn/` hold 172 `crystal` blocks; a spec checks that each one that parses is already formatted, so that a model learns one layout.

4. **CI runs `sparkle format --check`** on `examples/`, `bench/` and `stdlib/`, from the change that formats them.

## How it is tested

1. **Every `.spk` file in the repository**: formatting twice gives what formatting once gave, and the same-program check passes.
2. **Scrambled files**: take each of them, remove its indentation, and add or drop space where it means nothing; formatting must give the file back.
3. **Crystal as referee**: for snippets that are also Crystal, the output equals `crystal tool format`'s. Few whole files are: it accepts 4 of the 69.
4. **One spec for each rule** above.

## Steps

1. The lexer records where each token starts and ends in the source, and keeps comments in a list apart, so the parser sees what it sees today.
2. The parser notes the doubtful tokens; trees can be compared without positions.
3. Indentation, blank lines and comments. The specs above apply from here.
4. Space, then columns.
5. The command, `--check` and `-`, the skill's pages, the repository's own files, CI.

`sparkle lint` will use steps 1 and 2 as well.

## Left out until needed

Splitting long lines (18 of our 5,037 pass 100 columns), sorting `require`s, formatting part of a file, and the inside of `#{…}`.
