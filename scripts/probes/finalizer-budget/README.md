# Finalizer budget probe

Shows what the engine records when a trigger spends the Finalizer's DML budget.

The Finalizer runs with its own limits, and the write-back fires every trigger on `JobRequest__c` and `JobDescription__c` inside them. A DML past the limit throws a `LimitException`, which no `catch` stops: the whole Finalizer rolls back. Nothing is recorded (no outcome, no attempt, no kill, no learning) and nothing is re-enqueued, so the same requests re-run with their side effects on every cycle.

The probe deploys a trigger on `JobRequest__c` (after update) that, inside a Finalizer only, spends DML statements until a set number is left to the engine. It runs two scenarios:

| Scenario | Statements left after the trigger | Expected |
|---|---|---|
| control | 2 (the `delete` of succeeded requests and the lease release) | every request recorded |
| starved | 1 (the `delete` only) | the release must not take the Finalizer down |

## Safety

Run it against a throwaway scratch org only. It refuses any org that is not a scratch org (`../finalizer-overlap/scratch-org-guard.sh`). It deploys a trigger on `JobRequest__c` that spends about 150 DML statements in every Finalizer, inserts Accounts, and enables then disables the engine.

Expected result:

- before 43cce8f (the release took the last statement): red, exit 1. Seen on 2026-11-30: `System.LimitException: Too many DML statements: 151` at the release `update`, 10 requests `READY` at attempt 0, and the same request re-run 3 times over 2 cycles.
- from 43cce8f (the release skips itself without DML room): green, exit 0

## Prerequisites

- A throwaway scratch org with the package deployed
- `sf` and `node` on the path

## Run

```
scripts/probes/finalizer-budget/run.sh <org>
scripts/probes/finalizer-budget/run.sh --check <org>   # dry-run deploy only
```

Each scenario resets the description, inserts 10 requests, waits `HOP_SECONDS` for the first hop and its Finalizer, then disables the engine. It counts:

- side effects: the probe Accounts, one per execution of a request
- unrecorded: requests that produced their Account but are still `READY` at attempt 0 (requests no hop has reached yet are not counted)
- duplicates: requests that produced more than one Account

It exits 1 when the starved scenario has an unrecorded request or a duplicate, 0 when it has neither, and 3 (inconclusive) when a scenario ran nothing or the control itself lost results. It then disables the engine (`Enabled__c` only) and removes the probe metadata it deployed, also when a step fails.

## Knobs

| Variable | Default | Meaning |
|---|---|---|
| `HOP_SECONDS` | 50 | wait for the first hop and its Finalizer |

## Cleanup

Delete the scratch org when done.
