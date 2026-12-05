# Networking

Pony's `net` package works from Sparkle as written. `require "net"` brings in `TCPListener`, `TCPConnection` and their traits. This echo server and client run as `sparkle run spikes/tcp_echo` ([source](../../../spikes/tcp_echo/main.spk)):

```text
require "net"

actor EchoServer
  include TCPListenerActor

  @listener : TCPListener = TCPListener.none
  @out : OutStream
  @auth : TCPServerAuth

  def self.new(auth : TCPListenAuth, out : OutStream)
    @out = out
    @auth = TCPServerAuth.new(auth)
    @listener = TCPListener.new(auth, "localhost", "0", self)
  end

  def ref _listener : TCPListener
    @listener
  end

  def ref _on_accept(fd : UInt32) : Echoer
    Echoer.new(@auth, fd, @out)
  end

  def ref _on_listening
    @out <~ print("listening")
  end

  def ref _on_listen_failure
    @out <~ print("could not listen")
  end
end

actor Echoer
  include TCPConnectionActor
  include ServerLifecycleEventReceiver

  @connection : TCPConnection = TCPConnection.none
  @out : OutStream

  def self.new(auth : TCPServerAuth, fd : UInt32, out : OutStream)
    @out = out
    @connection = TCPConnection.server(auth, fd, self, self)
  end

  def ref _connection : TCPConnection
    @connection
  end

  def ref _on_start_failure(reason : StartFailureReason)
    @out <~ print("could not start")
  end

  def ref _on_received(data : iso Array(UInt8)) : ReadAction
    @connection.send(consume data)
    KeepReading
  end
end

actor Main
  def self.new(env : Env)
    EchoServer.new(TCPListenAuth.new(env.root), env.out)
  end
end
```

## How it fits

- **Take on a trait with `include`.** `include TCPListenerActor` and `include TCPConnectionActor` make the actor a listener or a connection. A client adds `include ClientLifecycleEventReceiver`, a server's connection `include ServerLifecycleEventReceiver`.
- **Write the methods the trait requires.** The callbacks are ordinary `def ref` methods with an underscore name: `_listener` and `_connection` return the field, and the rest are `_on_listening`, `_on_accept`, `_on_received`, `_on_closed` and so on. If one is missing, the error gives its signature. A method may be less partial than the trait's: `_on_accept` is partial in Pony, and is written without `!` when it cannot fail.
- **Start with `.none`.** A field cannot be read before the constructor sets it, and the real object needs `self`. Give the field Pony's placeholder: `@connection : TCPConnection = TCPConnection.none`, then replace it in `new`.
- **Auth comes from `env.root`.** `TCPListenAuth.new(env.root)` and `TCPConnectAuth.new(env.root)` are made in `Main` and passed on. `TCPServerAuth.new(listen_auth)` makes the one that `TCPConnection.server` takes.
- **Connect and serve.** `TCPConnection.client(auth, host, port, "", self, self)` connects; `TCPConnection.server(auth, fd, self, self)` takes the `fd` that `_on_accept` is given. Ports are `String`s.
- **Read, send, close.** `_on_received(data : iso Array(UInt8)) : ReadAction` gets the bytes and returns `KeepReading` to go on. `@connection.send("text")` or `@connection.send(consume data)` writes, and `@connection.close` ends the connection; `_on_closed` follows.

## OpenSSL

`net` links OpenSSL, even for plain TCP. Sparkle finds the `libssl` the linker will use and passes the matching flag to ponyc, `openssl_3.0.x`, `openssl_1.1.x` or `openssl_4.0.x`. To choose one, or for LibreSSL, pass it: `sparkle run -D openssl_3.0.x app` or `-D libressl`. The same holds for `require "ssl"` and `"crypto"`.
