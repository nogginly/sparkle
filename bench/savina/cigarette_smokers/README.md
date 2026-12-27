# Cigarette smokers

Three smokers each hold an endless supply of one ingredient: tobacco, paper or matches. An arbiter puts the other two on the table, chosen at random, and the smoker who holds the third makes a cigarette and smokes it. Once that smoker has picked them up, the arbiter puts out the next pair.

```mermaid
flowchart LR
    A["Arbiter"] -- "smoke" --> S["Smoker"]
    S -- "started" --> A
    A -- "stop(i)" --> S
    S -- "stopped(i, count)" --> A
```

- **Actors.** One `Arbiter` and three `Smoker`s. A smoker tells the arbiter it has started, then smokes, which is some work, so the next smoker can start while it does.
- **Ends** after R rounds. The arbiter tells every smoker to stop, and each reports how many cigarettes it smoked.
- **Prints** `rounds: R smoked: a b c checksum: X`, the three counts adding up to R and the checksum covering the work of smoking. The arbiter's random generator has a fixed seed, so its choices, and so the counts, are the same on every run. Defaults: 1,000 rounds.

## What it exercises

- **A coordinator choosing who runs next**: every round goes through one actor's decision.
- **Overlap**: a smoker's work runs while the arbiter starts the next round, so two smokers can work at once.
- **Collecting results at the end** from actors that only the coordinator knows.
