use "collections"
use "random"

actor Account
  var _balance: I64

  new create(balance: I64) =>
    _balance = balance

  be transfer(amount: I64, to: Account, teller: Teller) =>
    _balance = _balance - amount
    to.deposit(amount, this, teller)

  be deposit(amount: I64, from: Account, teller: Teller) =>
    _balance = _balance + amount
    from.settled(teller)

  be settled(teller: Teller) =>
    teller.completed()

  be report(teller: Teller) =>
    teller.balance(_balance)

actor Teller
  let _env: Env
  let _transactions: USize
  let _accounts: Array[Account] = Array[Account]
  var _completed: USize = 0
  var _reports: USize = 0
  var _total: I64 = 0

  new create(env: Env, transactions: USize) =>
    _env = env
    _transactions = transactions

  be start(count: USize, opening: I64) =>
    for _ in Range[USize].till(0, count) do
      _accounts.push(Account(opening))
    end
    let rand = Rand(42, 0)
    for _ in Range[USize].till(0, _transactions) do
      let from = rand.int(count.u64()).usize()
      var to = rand.int(count.u64() - 1).usize()
      if to >= from then to = to + 1 end
      let amount = rand.int(1_000).i64() + 1
      try
        _accounts(from)?.transfer(amount, _accounts(to)?, this)
      else
        _env.out.print("no such account")
      end
    end

  be completed() =>
    _completed = _completed + 1
    if _completed == _transactions then
      for account in _accounts.values() do
        account.report(this)
      end
    end

  be balance(amount: I64) =>
    _reports = _reports + 1
    _total = _total + amount
    if _reports == _accounts.size() then
      _env.out.print("transactions: " + _completed.string()
        + " total: " + _total.string())
    end

actor Main
  new create(env: Env) =>
    let accounts = size(env, 1, 100)
    let transactions = size(env, 2, 10_000)
    let teller = Teller(env, transactions)
    teller.start(accounts, transactions.i64() * 1_000)

  fun size(env: Env, at: USize, fallback: USize): USize =>
    try env.args(at)?.usize()? else fallback end
