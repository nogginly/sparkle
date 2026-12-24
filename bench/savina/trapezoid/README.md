# Trapezoid

Approximates the area under a curve between two points by cutting it into many thin trapezoids and adding their areas. The range is split evenly among W workers; each works out its share alone and sends one number back.

```mermaid
flowchart LR
    M["Master"] -- "integrate(i, left, right, pieces)" --> W1["Worker 1"]
    M -- "integrate(…)" --> W2["Worker 2"]
    W1 -- "result(i, area)" --> M
    W2 -- "result(i, area)" --> M
```

- **Actors.** One `Master` and W `Worker`s.
- **The curve** is (x + 1) · √(1 + x²) / (1 + sin² x), from 1 to 5.
- **Ends** when every worker has reported. The master stores each share in its own slot and adds them in order, so the sum is the same on every run, whatever order the shares arrive in.
- **Prints** `area: A`, to four decimals, as the last digits of `sin` differ between systems. Defaults: 10 workers, 1,000,000 trapezoids.

## What it exercises

- **Embarrassingly parallel work**: the workers share nothing and send one message each, so threads should help here if anywhere.
- **Floating-point arithmetic** in a tight loop, with square roots and sines.
- **The cost of Sparkle against Pony** on numbers: this benchmark has a hand-written Pony twin.
