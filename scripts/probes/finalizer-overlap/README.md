# Finalizer-overlap probe

Shows that a second executor can start while the first executor's Finalizer has not committed yet.

The parent Queueable reads `Completed` while its Finalizer is still pending. A wake-up (a new request) in that window starts a second executor, which re-runs requests the first chunk already ran and drops a rate-log entry.

## Safety

Run it against a throwaway scratch org only. Both probes refuse any org that is not a scratch org (`scratch-org-guard.sh`). Never run it on a dev hub or a production org: it deploys a trigger on `JobDescription__c` that adds about 7 s to every description update, inserts Accounts, and enables then disables the engine.

Expected result:

- on `main` (0920e54): red, exit 1
- after the executor lease lands: green, exit 0

Run it 3 times for each state.

## Prerequisites

- A throwaway scratch org with the package deployed (`run.sh` assigns the `AdminAsyncJob` permission set; for `abort-signature.sh`, assign it first)
- `sf` and `node` on the path

## Run

```
scripts/probes/finalizer-overlap/run.sh <org>
scripts/probes/finalizer-overlap/run.sh --check <org>   # dry-run deploy only
```

The script deploys the probe processor and trigger from its own folder (outside `packageDirectories`), runs `setup.apex` (one warm description, 30 requests, engine enabled), waits, inserts one more request (the wake-up), then checks:

- at `LOG_CHECK_AFTER_SECONDS`: the sum of items in the description's `RateLog__c` against the count of probe Accounts. A difference is a lost entry.
- at `RUN_SECONDS`: the executor `AsyncApexJob` rows, and any request argument that produced more than one Account (a duplicate execution).

It exits 1 on a lost entry or a duplicate execution, else 0. On code that has the executor lease, the wake-up transaction also samples the lease: when no lease was held, the wake-up missed the Finalizer window, and a clean run exits 3 (inconclusive) instead of 0; run it again. It then disables the engine (`Enabled__c` only) and removes the probe metadata it deployed, also when a step fails.

Each run tags its payloads and Accounts with its own run id, so several runs in the same org do not see each other's Accounts.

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

Checks whether the duplicate signature of an executor survives the abort of the job that carried it. The Watcher enqueue failed with `DuplicateMessageException` after a delayed executor was aborted. An Apex test cannot express this: in a test, enqueue and abort are synchronous and the signature is checked inside one transaction.

This probe proves or refutes the hunch only. No fix follows without its own design.

### Run

Throwaway scratch org only, with the package deployed, the engine enabled and no executor queued.

```
scripts/probes/finalizer-overlap/abort-signature.sh <org>
```

Every step is one anonymous-Apex transaction. The probe enqueues directly with the Watcher's signature (delay 5, `AsyncApexJobExecutor`), built as the spawner's `submit` does, because `submit` catches `DuplicateMessageException` and would hide it.

1. Enqueue with the Watcher's signature.
2. Next transaction: abort the job, then query `AsyncApexJob.Status` (expected `Aborted`).
3. New transaction: enqueue with the same signature and record whether it throws `DuplicateMessageException`. If it throws, retry every 30 s for 10 min and record the first success.
4. Control: an enqueue with another delay (4, then 3, then 2 on later runs, so no control reuses an earlier aborted signature) must succeed at once.
5. Abort every job the probe created, then repeat, 3 runs in total.

### Outcome rule

- `PROVEN`: step 3 threw in at least 2 of 3 runs and the control succeeded in every run. The signature outlives the abort, and a fix gets its own design.
- `NOT PROVEN`: anything else.

The script exits 0 either way (it is a measurement), and non-zero only on a script error. Knobs: `RUNS`, `RETRY_EVERY_SECONDS`, `RETRY_FOR_SECONDS`.
