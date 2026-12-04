# Precise π

Computes π to D decimal digits with the Bailey–Borwein–Plouffe series, π = Σ 16⁻ᵏ (4/(8k+1) − 2/(8k+4) − 1/(8k+5) − 1/(8k+6)). Each term adds about 1.2 digits. A master hands terms to W workers, keeping one term in flight per worker; each worker computes its term to D digits and sends it back, and the master adds it to the sum. When a term comes back as zero at that precision, the master stops handing out terms and prints the sum once the last ones are in.

```mermaid
flowchart LR
    M["Master"] -- "term(k)" --> W1["Worker 1"]
    M -- "term(k + 1)" --> W2["Worker …"]
    W1 -- "result(term)" --> M
    W2 -- "result(term)" --> M
```

- **Actors.** One `Master` and W `Worker`s.
- **Arithmetic.** Numbers are fixed-point, kept as arrays of base-10⁹ limbs: the whole part, then nine decimal digits per limb. A term needs only division by small numbers and subtraction, and the sum only addition, so the benchmark carries its own arithmetic. Savina's version uses Java's `BigDecimal`; neither Sparkle nor Pony's standard library has one.
- **Exact sums.** Adding fixed-point numbers is exact, so the order in which terms arrive does not change the result.
- **Prints** `pi: 3.14159…`, D digits after the point. Defaults: 200 digits, 4 workers.

## What it exercises

- **A master keeping workers busy**: a new task goes to each worker as it reports, the pattern of a work queue.
- **Large immutable messages**: each term is an array of limbs, built in `recover` and sent as `val`.
- **Integer arithmetic** in loops over arrays.
