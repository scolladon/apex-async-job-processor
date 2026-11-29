# Finalizer-overlap probe

Shows that a second executor can start while the first executor's Finalizer has not committed yet.

The parent Queueable reads `Completed` while its Finalizer is still pending. A wake-up (a new request) in that window starts a second executor, which re-runs requests the first chunk already ran and drops a rate-log entry.

## Safety

Run it against a throwaway scratch org only. Never run it on a dev hub or a production org: it deploys a trigger on `JobDescription__c` that adds about 7 s to every description update, inserts Accounts, and enables then disables the engine.

Expected result:

- on `main` (0920e54): red, exit 1
- after the executor lease lands: green, exit 0

Run it 3 times for each state.

## Prerequisites

- A throwaway scratch org with the package deployed
- `sf` and `node` on the path

## Run

```
scripts/probes/finalizer-overlap/run.sh <org>
scripts/probes/finalizer-overlap/run.sh --check <org>   # dry-run deploy only
```

The script deploys the probe processor and trigger from its own folder (outside `packageDirectories`), runs `setup.apex` (one warm description, 30 requests, engine enabled), waits, inserts one more request (the wake-up), then checks:

- at `LOG_CHECK_AFTER_SECONDS`: the sum of items in the description's `RateLog__c` against the count of probe Accounts. A difference is a lost entry.
- at `RUN_SECONDS`: the executor `AsyncApexJob` rows, and any request argument that produced more than one Account (a duplicate execution).

It exits 1 on a lost entry or a duplicate execution, else 0. It then disables the engine (`Enabled__c` only) and removes the probe metadata it deployed.

## Knobs

| Variable | Default | Meaning |
|---|---|---|
| `WAKE_UP_AFTER_SECONDS` | 1 | delay between setup and the wake-up insert |
| `LOG_CHECK_AFTER_SECONDS` | 45 | log-sum check, after the wake-up insert |
| `RUN_SECONDS` | 180 | duplicate-execution check, after the wake-up insert |

The log sum is read at 45 s because every write prunes entries older than 60 s: the sum is only comparable to the Account count inside the first window.

## Cleanup

Delete the scratch org when done.

## Abort signature probe
