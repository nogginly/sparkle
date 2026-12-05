# TCP echo spike

The first Sparkle program that talks to the network: an echo server and a client in one process. It tests what Savina never did, using a Pony package from outside `builtin` and `collections`, and implementing Pony's traits from Sparkle.

```mermaid
sequenceDiagram
  participant M as Main
  participant S as EchoServer
  participant E as Echoer
  participant C as Client
  M->>S: new (listen on port 0)
  S-->>S: _on_listening
  S->>C: new (connect to the port the OS chose)
  C->>E: "hello, echo" (TCP)
  E->>C: echoed (TCP)
  C-->>C: print, close
  E-->>S: finished (after _on_closed)
  S-->>S: close the listener; the program ends
```

```bash
sparkle run spikes/tcp_echo
```

```text
listening
client got: hello, echo
server: connection closed
```

## What it shows

1. **Pony's `net` works from Sparkle as written.** An actor takes on a Pony trait with `include TCPListenerActor`, and its lifecycle callbacks are ordinary methods: `def ref _on_received(data : iso Array(UInt8)) : ReadAction`.
2. **Pony's placeholder idiom carries over.** `@connection : TCPConnection = TCPConnection.none` gives the field a value before the constructor passes `self` to the real connection.
3. **A method may be less partial than its trait.** The trait's `_on_accept` is partial (`?`); an implementation that cannot fail is written without `!`.
4. **`net` needs a build flag, even without SSL.** It links OpenSSL and will not compile until a version is chosen. Sparkle chooses it from the libssl the linker finds; `-D NAME`, as in Crystal and ponyc, overrides it.

The friction met is in [NOTES.md](NOTES.md). The e2e spec runs the spike without a flag. The skill's [networking page](../../skills/sparkle/reference/networking.md) explains the program.
