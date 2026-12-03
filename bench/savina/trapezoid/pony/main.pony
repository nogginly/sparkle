use "collections"

primitive Curve
  fun at(x: F64): F64 =>
    ((x + 1.0) * (1.0 + (x * x)).sqrt()) / (1.0 + (x.sin() * x.sin()))

actor Worker
  be integrate(index: USize, left: F64, right: F64, pieces: USize,
    master: Master)
  =>
    let width = (right - left) / pieces.f64()
    var area: F64 = 0.0
    for i in Range[USize].till(0, pieces) do
      let x = left + (i.f64() * width)
      area = area + (((Curve.at(x) + Curve.at(x + width)) * width) / 2.0)
    end
    master.result(index, area)

actor Master
  let _env: Env
  let _areas: Array[F64] = Array[F64]
  var _reported: USize = 0

  new create(env: Env, workers: USize, pieces: USize, left: F64, right: F64) =>
    _env = env
    let share = (right - left) / workers.f64()
    for i in Range[USize].till(0, workers) do
      _areas.push(0.0)
      let start = left + (i.f64() * share)
      Worker.integrate(i, start, start + share, pieces / workers, this)
    end

  be result(index: USize, area: F64) =>
    try
      _areas(index)? = area
    else
      _env.out.print("no worker " + index.string())
    end
    _reported = _reported + 1
    if _reported == _areas.size() then
      var sum: F64 = 0.0
      for a in _areas.values() do sum = sum + a end
      _env.out.print("area: " + sum.string())
    end

actor Main
  new create(env: Env) =>
    let workers = size(env, 1, 10)
    let pieces = size(env, 2, 1_000_000)
    Master(env, workers, pieces, 1.0, 5.0)

  fun size(env: Env, at: USize, fallback: USize): USize =>
    try env.args(at)?.usize()? else fallback end
