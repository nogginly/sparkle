# Sleeping barber

A barber's shop with a waiting room of C chairs. Customers arrive one after another; if the barber is asleep, the customer wakes the barber; if a chair is free, the customer sits, and if the room is full the customer leaves and comes back later. The barber cuts hair until the room is empty, then sleeps.

```mermaid
flowchart LR
    F["Factory"] -- "arrive" --> F
    F -- "enter(customer)" --> W["Waiting room"]
    W -- "cut(customer)" --> B["Barber"]
    W -- "full" --> C["Customer"]
    C -- "returned" --> F
    B -- "done" --> C
    B -- "ready" --> W
    C -- "left" --> F
```

- **Actors.** A `Factory` that sends customers in one per message, with some work between arrivals; a `WaitingRoom`; a `Barber`, who works for a while on each haircut; and one `Customer` actor per customer.
- **Ends** when every customer has had a haircut. The factory then asks the barber for the number of haircuts.
- **Two regimes.** When customers arrive faster than the barber cuts, the room fills and a jam sets in: every return is one more message for the waiting room, which delays the barber further. How soon that happens depends on the cost of a message, which varies with the number of threads, so the work done varies too. The test runs this regime at its default size, with arrivals twice as fast as haircuts, to check that turned-away customers are all served in the end. `run.sh` times the other regime, arrivals five times slower than haircuts, where the room does not fill, so the work is the same on any number of threads.
- **Prints** `haircuts: N checksum: X`, the checksum covering the barber's work. How many customers were turned away depends on timing, so it is not printed. Defaults: 1,000 customers, 10 chairs.

## What it exercises

- **A bounded queue inside one actor**, which refuses work when full rather than growing.
- **Many short-lived actors**: one per customer, each sending a few messages.
- **Work that returns**: a turned-away customer goes back through the factory, so the same request can be handled several times.
