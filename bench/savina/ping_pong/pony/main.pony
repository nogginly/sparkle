actor Pong
  var _count: U64 = 0

  be ping(sender: Ping) =>
    _count = _count + 1
    sender.pong()

  be report(env: Env) =>
    env.out.print("pongs: " + _count.string())

actor Ping
  var _left: U64
  let _peer: Pong
  let _env: Env

  new create(env: Env, n: U64, peer: Pong) =>
    _env = env
    _left = n
    _peer = peer

  be start() =>
    _peer.ping(this)

  be pong() =>
    _left = _left - 1
    if _left > 0 then
      _peer.ping(this)
    else
      _peer.report(_env)
    end

actor Main
  new create(env: Env) =>
    let n = try env.args(1)?.u64()? else 10_000 end
    Ping(env, n, Pong).start()
