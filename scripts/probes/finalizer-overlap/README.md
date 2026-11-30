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

- A throwaway scratch org with the package deployed (both probes assign the `AdminAsyncJob` permission set themselves)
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

Red/green proof that the Watcher and the idle continuation restart the engine after an external abort of the idle-delay executor. A signed executor that is aborted keeps its duplicate signature for the idle delay `d`, so a second signed enqueue is refused and nothing restarts the engine. An Apex test cannot express this: in a test, enqueue and abort are synchronous and the signature is checked inside one transaction.

### Run

Throwaway scratch org only, with the package deployed.

```
scripts/probes/finalizer-overlap/abort-signature.sh <org>
```

Prerequisites, checked in every scenario (otherwise it is `INCONCLUSIVE`): no Watcher scheduled, no executor alive and the lease free (the probe waits up to `PRECONDITION_WAIT_SECONDS` for the last two), no runnable request, and an idle delay `d` of at least 1 minute.

The probe assigns `AdminAsyncJob` when the running user lacks it, enables the engine (inserting the org-default `ApexJobConfig__c` row when absent), and on exit restores the switch (deleting the inserted row), aborts the executors it started and removes its temporary files.

### Stand-in

No path of the fix queues a signed idle-delay executor, so the probe builds the one main's idle continuation queued: `MinimumQueueableDelayInMinutes = d` and a `DuplicateSignature` of `d` plus `AsyncApexJobExecutor`.

### Steps

Each run has two scenarios, A (Watcher) then B (idle continuation). Every step is its own anonymous-Apex transaction, and verdicts are read in a transaction after the subject committed.

1. Preconditions (above).
2. Enqueue the stand-in, then abort it (expected `Aborted`).
3. Hold check: a signed enqueue inside a savepoint must be refused (`HELD`), then it is rolled back. A timing guard skips the scenario when the hold is about to end.
4. Subject. A: `new ApexJobWatcher().execute(null)`; verdict: an executor is alive (GREEN) or not (RED). B: `new JobExecutorQueueableSpawner().enqueue(0)` runs with no work, and its Finalizer takes the idle path; once it is `Completed` (up to `FINALIZER_WAIT_SECONDS`), the verdict is whether an executor is alive within `FINALIZER_WAIT_SECONDS`.
5. Abort the live executors, then wait until the stand-in's hold has ended (`d` minutes plus 15 s after its enqueue).

Each scenario holds the idle-delay signature for `d` minutes, so a run lasts about `2 * (d * 60 + 15)` s plus the steps (about 3 min with a 1 minute delay).

### Result

One line per scenario: `RUN <n> <A|B> GREEN|RED|INCONCLUSIVE <reason>`.

| Exit | Meaning |
|---|---|
| 0 | every scenario of every run is GREEN |
| 1 | at least one scenario is RED |
| 3 | no RED, at least one INCONCLUSIVE |
| 2 | usage, a refused org (not a scratch org), a failed permission assignment or any other script error (a CLI call failing, a value read back from the org that is not the expected shape) |

Expected: exit 1 on main (f61feea) and exit 0 on the fix, 3 runs each. Knobs: `RUNS`, `PRECONDITION_WAIT_SECONDS`, `FINALIZER_WAIT_SECONDS`.
