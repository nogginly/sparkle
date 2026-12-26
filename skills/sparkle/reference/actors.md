# Actors

An actor is a class with its own state that runs on its own. You talk to it by sending it messages, and it handles them one at a time. No two threads ever touch an actor's fields.

```crystal
actor Printer
  @out : OutStream

  def self.new(out : OutStream)
    @out = out
  end

  on say(text : String)
    @out <~ print(text)
  end
end

actor Main
  def self.new(env : Env)
    printer = Printer.new(env.out)
    printer <~ say("one")
    printer <~ say("two")
  end
end
```

```text
one
two
```

## Messages

You **call a method** and wait for its reply before going on. You **post a message** and go on at once: the actor's handler will process it later, and you expect nothing back.

| You write | It means |
|---|---|
| `on say(text : String)` | declare the handler for the message `say` |
| `printer <~ say("one")` | post `say` to `printer`; do not wait |
| `self <~ tick` | post to this actor; `tick` is handled after the current message |
| `env.out <~ print(s)` | printing is a message to the output actor |

- `<~` is required for a message, and only for a message: `printer.say("one")` and `printer <~ size` are both errors that say which to write.

- A handler has no return type and no value. To get an answer, pass `self` and have the handler post one back: `squarer <~ square(7, self)`.
- Messages from one actor to another arrive in the order they were sent.
- Messages from different senders arrive in no fixed order. Make one actor do all the printing, and do not depend on the order between actors.
- A handler's parameters must be `iso`, `val` or `tag`, since they cross to another actor. A `String` literal is `val`, so it is fine. See [capabilities](capabilities.md).

## Replying

An actor is held as a `tag`: you can send it messages, not read it. Pass one to another actor to let it reply.

```crystal
actor Collector
  @out : OutStream
  @total : UInt64 = 0
  @pending : USize

  def self.new(out : OutStream, expected : USize)
    @out = out
    @pending = expected
  end

  on add(value : UInt64)
    @total += value
    @pending -= 1
    if @pending == 0
      @out <~ print("total = #{@total}")
    end
  end
end

actor Worker
  @sink : Collector

  def self.new(sink : Collector)
    @sink = sink
  end

  on run(n : UInt64)
    @sink <~ add(n * n)
  end
end

actor Main
  def self.new(env : Env)
    count : USize = 3
    sink = Collector.new(env.out, count)
    n : UInt64 = 1
    count.times do |i|
      Worker.new(sink) <~ run(n + i.u64)
    end
  end
end
```

```text
total = 14
```

Each `Worker` sends to `Collector` in its own time; addition does not care about the order, so the output is the same on every run.

## Methods on actors

```crystal
actor Greeter
  @out : OutStream

  def self.new(out : OutStream)
    @out = out
  end

  on greet(name : String)
    @out <~ print(line(name))
  end

  def line(name : String) : String
    "hello, #{name}"
  end
end
```

Other code cannot call a `def` on an actor, because a `tag` reference can only be posted messages. Use `def` for helpers.

## Actors by interface

An interface can name the messages its actors handle with `abstract on`, which has no body and no `end`. An actor that has those `on`s satisfies it, with no `include`, and a reference typed as the interface can be posted them:

```crystal
interface tag Listener
  abstract on heard(n : USize)
end

actor Hearer
  @out : OutStream

  def self.new(out : OutStream)
    @out = out
  end

  on heard(n : USize)
    @out <~ print("heard #{n}")
  end
end

actor Main
  def self.new(env : Env)
    listener : Listener = Hearer.new(env.out)
    listener <~ heard(3)
  end
end
```

```text
heard 3
```

An `abstract on` may state what it `expects`, on the next line; an actor that says `include Listener` then checks it. See [contracts](contracts.md#on-an-interface-or-a-trait).

Write `interface tag`: an actor reference is a `tag`, and a plain `interface` asks for a `ref`.

## Sending data

```crystal
actor Sink
  on take(data : val Array(String), out : OutStream)
    out <~ print("got #{data.size}")
  end
end

actor Main
  def self.new(env : Env)
    data = recover val do
      list = Array(String).new
      list << "a"
      list << "b"
      list
    end
    Sink.new <~ take(data, env.out)
    Sink.new <~ take(data, env.out)
  end
end
```

- `val` data is shared: send it to any number of actors.
- `iso` data is moved: write `consume x` as the argument.
- A `ref` value cannot be sent. Build it in `recover`, or make it `val` once it is finished.

## Main and `env`

`Main` is the actor that starts the program. Its constructor runs first and gets `env`. The program ends when every actor has no messages left.

```crystal
actor Main
  def self.new(env : Env)
    env.out <~ print("args: #{env.args.size}")
  end
end
```

```text
args: 1
```

## Threads

A program runs on one scheduler thread per core by default, and actors move between threads to share the work. Moving costs: on Pony 0.78.2, a message handed to an actor on another thread takes about 25 times as long as one to an actor on the same thread (about 0.8 µs against 30 ns, measured on an 18-core Apple M5 Pro). Idle threads also spin while they look for work, so CPU use grows with the thread count even when nothing runs in parallel.

- **Many small messages, little work in each** (a chain such as ping-pong, or a token round a ring): fewer threads are faster. On one thread such a program can run ten times as fast in wall time, at a fraction of the CPU.
- **Real work per message** (a computation, parsing a chunk): more threads should help once the work outweighs the hand-off; how much work that takes is not yet measured.

Choose the number when running the program, with the runtime's own option, after `--`:

```bash
sparkle run app -- --ponymaxthreads=1
```

`--ponymaxthreads=N` caps the threads; `--ponynoblock` turns off the cycle detector's messages, which shortens a one-thread run further. The measurements are in the Savina benchmarks of Sparkle's repository, `bench/savina/README.md`.
