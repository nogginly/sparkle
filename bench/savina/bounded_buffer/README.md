# Bounded buffer

P producers make items and C consumers use them, through a manager that holds at most B items. A producer may make its next item only when the manager says so, and the manager says so only while there is room, so a fast producer cannot flood a slow consumer.

```mermaid
flowchart LR
    P["Producer"] -- "data(item)" --> M["Manager"]
    M -- "produce" --> P
    M -- "take(item)" --> C["Consumer"]
    C -- "available" --> M
    P -- "exhausted" --> M
    M -- "stop" --> C
    C -- "total(count, sum)" --> M
```

- **Actors.** P `Producer`s, C `Consumer`s and one `Manager`. The manager keeps the buffer, the consumers waiting for an item, and the producers waiting for room.
- **The bound counts promises.** A producer told to produce has an item on its way, so the manager counts those too: items buffered plus items promised never pass B. Counting only the buffer lets it overshoot by up to P, which the manager's `maintains` caught when many threads ran.
- **Each item** costs some work to make and some to use.
- **Ends** when every producer has made its items and every consumer is idle with the buffer empty. The consumers then report how many items they used and their sum.
- **Prints** `items: P×I sum: S`. Which consumer gets which item depends on timing, but the items themselves do not, so the sum is the same on every run. Defaults: a buffer of 50, 40 producers and 40 consumers, 100 items each.

## What it exercises

- **Flow control** between actors: back-pressure built from messages, since a mailbox itself has no limit.
- **Matching two queues** in one actor, waiting producers against waiting consumers.
- **Many-to-many through one actor**, which every item passes through twice.
