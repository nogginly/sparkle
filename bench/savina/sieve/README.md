# Sieve of Eratosthenes

Finds the primes up to N with a chain of filter actors. A generator sends the odd numbers in order down the chain. Each filter holds up to P primes and drops any number one of them divides; a number that passes every filter is prime, and the last filter keeps it. A full filter makes a new filter after itself, so the chain grows as it runs.

```mermaid
flowchart LR
    G["Main: 5, 7, 9 …"] -- "candidate(n)" --> F1["Filter: 3, 5, 7 …"]
    F1 -- "candidate(n)" --> F2["Filter: …"]
    F2 -- "candidate(n)" --> F3["New filter"]
    F3 -- "done(count)" --> S["Sink"]
```

- **Actors.** A chain of `Filter`s, which grows, and a `Sink`.
- **Ends** when a `finish` message has passed down the whole chain, collecting each filter's count of primes.
- **Prints** `primes: K`, counting 2. Numbers travel the chain in order, so the result is the same on every run. Defaults: N = 100,000, 1,000 primes per filter.

## What it exercises

- **A pipeline**: every number passes through the filters one after another, and filters work on different numbers at the same time.
- **Creating actors while running**: the chain grows as primes are found.
- **Message order** along a chain, which the result relies on.
