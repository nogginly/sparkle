# Bank transaction

A teller moves money between N accounts, M times, each time choosing two accounts and an amount at random. Every transfer is a short conversation among three actors: the teller asks the source to pay, the source pays the destination, and the confirmation travels back.

```mermaid
flowchart LR
    T["Teller"] -- "transfer(amount, to)" --> A["Account A"]
    A -- "deposit(amount, from)" --> B["Account B"]
    B -- "settled" --> A
    A -- "completed" --> T
    T -- "report" --> A
    A -- "balance(amount)" --> T
```

- **Actors.** One `Teller` and N `Account`s, which the teller creates.
- **Ends** when all M transfers are confirmed. The teller then asks every account for its balance and adds them up.
- **Prints** `transactions: M total: T`. Money moves but is never made or lost, so the total is what the accounts started with: N times the starting balance. Defaults: 100 accounts, 10,000 transfers.
- **Contracts.** An account `maintains` a balance that is never negative, and `expects` every amount to be positive and, when paying, no more than it holds. Each account starts with enough to pay every transfer, so no contract fails; the benchmark is timed with every clause checked and with only `expects`.

## What it exercises

- **A protocol between peers**: each transfer takes four messages, in a fixed order, among three actors, with no locks and no waiting.
- **Many conversations at once**: the teller starts all M transfers without waiting, so they interleave in every account's mailbox.
- **The cost of contracts**: checks on every message handled, measured against the same program without them.
