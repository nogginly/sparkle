# Pony's library

Sparkle uses Pony's standard library. This page lists the methods everyday programs need, in Sparkle's spelling. For the rest, read Pony's documentation for the `builtin` and `collections` packages and translate with the rules below.

## Reading a Pony signature

| Pony | Sparkle |
|---|---|
| `fun i64(): I64 ?` (can fail) | `s.i64!`, inside `begin … rescue` or a method that can fail |
| `fun lower(): String iso^` (a fresh value) | `low = s.lower`: a local without a type holds it as a plain `String` |
| `fun ref strip()` (changes the receiver) | needs a `ref` value: `t : ref String = s.clone`, then `t.strip` |
| `fun size(): USize` (no arguments) | `s.size`, no parentheses |
| `fun is_empty(): Bool` | `x.empty?` |
| `I64`, `U8`, `USize` | `Int64`, `UInt8`, `USize` |

A `String` is `val`: it never changes. Methods such as `lower`, `substring` and `+` give a new string. The few that change a string in place, `strip`, `replace` and `append`, need a copy held as `ref`.

## String

| Method | Gives |
|---|---|
| `size` | the length in bytes, a `USize` |
| `empty?` | whether the size is 0 (from the prelude) |
| `lower`, `upper`, `reverse` | a new string |
| `substring(from, to)` | the bytes from `from` up to, not including, `to`; both are `ISize`, and negative counts from the end |
| `split(chars)` | an array of the pieces between any of `chars`; two separators in a row give an empty piece |
| `contains(s)`, `count(s)` | whether `s` occurs, and how often |
| `find!(s)` | where `s` first occurs, an `ISize`; fails when it does not |
| `repeat_str(n, sep)` | `n` copies joined by `sep` |
| `s[i]?` | the byte at `i`, a `UInt8`, or `nil` |
| `strip`, `replace(from, to)` | change a `ref` string in place; `replace` returns how many it replaced |
| `==`, `<` | compare by bytes |

```crystal
words = "the cat, the dog".split(" ,").reject { |w| w.empty? }
env.out <~ print("#{words}")
env.out <~ print("#{"Hello".lower} #{"Hello".substring(1, 3)} #{"Hello".substring(-3)}")
env.out <~ print("#{"banana".contains("an")} #{"banana".count("an")} #{"ab".repeat_str(3, "-")}")
```

```text
["the", "cat", "the", "dog"]
hello el llo
true 2 ab-ab-ab
```

To trim or replace, copy into a `ref` string first:

```crystal
t : ref String = "  padded  ".clone
t.strip
r : ref String = "a-b-c".clone
n = r.replace("-", "+")
env.out <~ print("[#{t}] #{r} #{n}")
```

```text
[padded] a+b+c 2
```

A `String` is bytes in UTF-8: `size`, `s[i]?` and `substring` count bytes, and `é` is two. `utf32!(i)` gives the number of the character that starts at `i`, and how many bytes it has, so step by that to show whole characters:

```crystal
actor Main
  def self.new(env : Env)
    s = "7 é€ x"
    at : USize = 0
    while at < s.size
      found = s.utf32!(at.to_isize) rescue unreachable
      stop = at + found[1].to_usize
      env.out <~ print("#{at}: #{s.substring(at.to_isize, stop.to_isize)}")
      at = stop
    end
  end
end
```

```text
0: 7
1:  
2: é
4: €
7:  
8: x
```

## Numbers and text

`"#{n}"` and `n.string` turn a number into text. Parsing can fail, so `i64!`, `i32!`, `u8!`, `usize!`, `f64!` and the rest are partial. They read a leading `-`, but not a `+`:

```crystal
begin
  env.out <~ print("#{"42".i64! + 1} #{"2.5".f64!}")
  env.out <~ print("#{"x".i64!}")
rescue
  env.out <~ print("not a number")
end
```

```text
43 2.5
not a number
```

The integer ones read all that a Sparkle literal may be, not only decimal digits: `"0x10"` is 16, `"0b11"` is 3 and `"1_000"` is 1000. When your input allows decimal digits only, look at the bytes first:

```crystal
class Digits
  def self.only?(s : String) : Bool
    first : USize = s[0]? == '-' ? 1 : 0
    (first...s.size).each do |i|
      byte = s[i]? || 0
      return false if byte < '0' || byte > '9'
    end
    first < s.size
  end
end

actor Main
  def self.new(env : Env)
    ["-12", "0x10", "1_000", "-"].each do |s|
      env.out <~ print("#{s} #{Digits.only?(s)}")
    end
  end
end
```

```text
-12 true
0x10 false
1_000 false
- false
```

Between number types, convert with `to_i32`, `to_usize` and the rest. They stop the program when the value does not fit, and a float is truncated: `3.7.to_i32` is `3`.

`+ - * /` stop the program when the result does not fit. To carry on instead, `addc`, `subc`, `mulc` and `divc` give the result and whether it overflowed:

```crystal
a : Int64 = 9223372036854775807
sum, over = a.addc(1)
env.out <~ print(over ? "error: too large" : "#{sum}")
```

```text
error: too large
```

### Hexadecimal and padding

Pony's `format` package pads a number, and writes it in another base:

```crystal
require "format"

actor Main
  def self.new(env : Env)
    n : UInt32 = 0x8ab027a
    env.out <~ print(Format.int(n, fmt: FormatHexSmallBare, prec: 8))
    env.out <~ print("#{Format.int(n, fmt: FormatHex)} #{Format.int(5_u32, prec: 3)}")
  end
end
```

```text
08ab027a
0x8AB027A 005
```

`prec` is the fewest digits, filled with zeros. `FormatHexSmallBare` is lower case without `0x`; `FormatHexBare` is upper case.

## Array

Beyond the methods on [collections](collections.md):

| Method | Gives |
|---|---|
| `slice(from, to)` | a new array of the elements from `from` up to `to` |
| `reverse` | a new array, reversed |
| `includes?(x)` | whether an element `==` `x` |
| `contains(x)` | whether `x` itself is in it: the same object, not one equal to it. On numbers it agrees with `includes?`. Use `includes?(x)` |
| `clone` | a copy; `copy = xs.clone` can be changed without changing `xs` |
| `insert!(i, x)` | puts `x` at `i`; fails past the end |
| `delete!(i)` | removes and returns the element at `i`; fails past the end |

Indexes are `USize`.

```crystal
xs = [10, 20, 30, 40]
copy = xs.clone
copy << 50
env.out <~ print("#{xs.slice(1, 3)} #{xs.reverse} #{xs.includes?(20)} #{copy.size}")
begin
  xs.insert!(0, 5)
  gone = xs.delete!(1)
  env.out <~ print("#{xs} #{gone}")
rescue
  env.out <~ print("out of range")
end
```

```text
[20, 30] [40, 30, 20, 10] true 5
[5, 20, 30, 40] 10
```

## The program's environment

`env` is the constructor's argument in `Main`:

| | Gives |
|---|---|
| `env.args` | the command line, a `val Array(String)`; `env.args[0]?` is the program |
| `env.vars` | the environment variables, as `NAME=value` strings |
| `env.out`, `env.err` | standard output and error: post `print(s)` to either |
| `env.exitcode(n)` | the exit status, an `Int32`, used when the program ends |

```crystal
if name = env.args[1]?
  env.out <~ print("hello #{name}")
else
  env.err <~ print("usage: hello NAME")
  env.exitcode(2)
end
```

## Standard input

Input arrives in pieces, as messages. Give `env.input` an object that includes `InputNotify`: its `apply` takes each piece, which may end in the middle of a line, and its `dispose` runs at the end.

```crystal
class Lines
  include InputNotify

  @env : Env
  @rest : String = ""

  def self.new(env : Env)
    @env = env
  end

  def ref apply(data : iso Array(UInt8))
    parts = (@rest + String.from_array(consume data)).split_by("\n")
    @rest = parts.pop? || ""
    parts.each { |line| @env.out <~ print("line: #{line}") }
  end

  def ref dispose
    @env.out <~ print("rest: #{@rest}") unless @rest.empty?
  end
end

actor Main
  def self.new(env : Env)
    env.input <~ apply(recover do Lines.new(env) end)
  end
end
```

`printf 'one\ntwo' | sparkle run src` prints `line: one` and `rest: two`.

## Not reachable yet

- Pony's iterators, such as `s.runes` and `s.values`, cannot be looped over with `each`. Loop over a string's bytes with an index and `s[i]?`.
- `String.from_utf32(c)` builds a `ref` string, which cannot be printed or stored as a `String` without `recover val`.
