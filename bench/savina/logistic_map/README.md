# Logistic map

S series each compute N terms of the logistic map, x → r·x·(1 − x), which is chaotic for the rates used here. Each series has its own rate actor, and asks it for every new term: one request and one reply per step.

```mermaid
flowchart LR
    M["Master"] -- "start" --> S["Series i"]
    S -- "compute(term)" --> R["Rate computer i"]
    R -- "next_term(term)" --> S
    S -- "result(i, term)" --> M
```

- **Actors.** One `Master`, S `Series`, and one `RateComputer` per series. Series i starts at 0.0025·(i + 1) with rate 3.46 + 0.0025·i.
- **Ends** when every series has computed its N terms and reported its last one.
- **Prints** `series: S terms: N sum: X`, the sum of the last terms. The master stores each result in its own slot and adds them in order, so the sum is the same on every run, whatever order the results arrive in. Defaults: 10 series, 1,000 terms.

## What it exercises

- **Request and reply in pairs**: S independent conversations, each strictly one message at a time.
- **Floating-point work** in the messages, a little per step.
- **Parallelism with no sharing**: the series need nothing from each other, so they could all run at once on separate threads.
