# Files and libraries

A program is the file you run and every file it reaches by `require`, as in Crystal. A file that nothing requires is not part of it, even in the same directory.

## `require`

| Write | Means |
|---|---|
| `require "./stack"` | `stack.spk` beside this file, else `stack/stack.spk` |
| `require "../src/stack"` | the same, from the parent directory |
| `require "./shapes/*"` | every `.spk` file in `shapes/` |
| `require "./shapes/**"` | those, and the ones in directories below it |
| `require "json"` | a library: no `./` |

`use` is an error: write `require`.

```text
# src/main.spk
require "./stack"

actor Main
  def self.new(env : Env)
    s = Stack.new
    s.push(3)
    env.out <~ print("#{s.size}")
  end
end
```

```text
# src/stack.spk
class Stack
  @items : Array(Int64) = [] of Int64

  def ref push(x : Int64)
    @items.push(x)
  end

  def size : USize
    @items.size
  end
end
```

`sparkle run src/main.spk` runs it, and so does `sparkle run src`: a directory means its `main.spk`.

## Laying out a project

```text
stack/
  src/
    main.spk        requires "./stack"; holds actor Main and little else
    stack.spk       requires "./stack/*"
    stack/
      node.spk
      printer.spk
```

Tests go in `spec/`, beside `src/`: see [projects](projects.md).

Keep `actor Main` in a file of its own. Another program can then `require "../src/stack"` without meeting a second `Main`, which is an error; `require "../src/*"` would bring it in.

## Names

- All your files share one set of names, so two of them cannot both declare `Point`. There are no qualified names.
- Any of your files can call a method whose name starts with `_`. In a library it is private to the library.
- Files may require each other; each is read once. A library that one file requires is in scope in all of them, but require it where you use it.
- Several files may add methods to a Pony type such as `String`. Your own class is declared in one place.
- Names starting with `spk_` are reserved for names Sparkle generates, and are an error in your code.

## Libraries

`require "json"` is the Sparkle library's package `json` if it has one, else Pony's. The library is the directory named by `$SPARKLE_LIB`, else `share/sparkle/stdlib` beside an installed `bin/sparkle`, else a `stdlib/` directory found upward from the executable or the working directory. In it, a package is a directory, with every `.spk` file in it. Its `prelude/` package is in scope everywhere without a `require`.

## Errors

A type whose file was not required:

```text
src/main.spk:3:9: can't find declaration of 'Stack'
    s = Stack.new
        ^
    `Stack` is in a file this program does not require: add `require "./stack"`
```

A path that names a directory:

```text
src/main.spk:1:1: can't find file "./shapes": it is a directory with no `shapes.spk`. For every file in it, write `require "./shapes/*"`
```

A missing `./`:

```text
src/main.spk:1:1: no library is named "stack": for your own file, write `require "./stack"`
```
