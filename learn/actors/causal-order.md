# Two senders, one order

**Group:** [Actors and messages](../README.md#actors-and-messages)

```crystal
actor Server
  @out : OutStream

  def self.new(out : OutStream)
    @out = out
  end

  on closed
    @out <~ print("server: connection closed")
  end
end

actor Client
  @out : OutStream
  @server : Server

  def self.new(out : OutStream, server : Server)
    @out = out
    @server = server
  end

  on finish
    @out <~ print("client: closing")
    @server <~ closed
  end
end

actor Main
  def self.new(env : Env)
    server = Server.new(env.out)
    Client.new(env.out, server) <~ finish
  end
end
```

```text
client: closing
server: connection closed
```

**Question.** The client and the server both print through `env.out`: two senders, one receiver. Messages from different senders arrive in no fixed order, yet this program prints the same two lines in the same order on every run. Why?

> Write your answer down before opening the hint.

<details>
<summary>Hint</summary>

Work backwards from the server's `print`. What must already have happened before the server can post it?

</details>

<details>
<summary>Answer</summary>

The server posts its `print` only while it handles `closed`. The client posts `closed` only after its own `print`. So the two prints are linked by a chain of messages:

```mermaid
flowchart LR
  A["client posts print"] --> B["client posts closed"] --> C["server handles closed"] --> D["server posts print"]
```

Pony guarantees **causal order**. If one post comes before another in such a chain, any actor that receives both receives them in that order. The output actor therefore always gets the client's line first. Messages from one sender arriving in order is the simplest case of the same rule.

"No fixed order" applies to senders with no chain between them, such as two workers that each print on their own. Running this program 400 times shows the same order each time, but the runs prove nothing. The guarantee is what makes the order safe to rely on.

</details>

**Read more:** [Actors](../../skills/sparkle/reference/actors.md)
