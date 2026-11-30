# Throughput probe

Measures the engine's throughput (items per minute) against the per-item run time of a job description. Every point starts from a fresh description at its cold defaults, so the measure includes the warm-up the engine goes through on a new description.

## Safety

Run it against a throwaway scratch org only. It refuses any org that is not a scratch org (`../finalizer-overlap/scratch-org-guard.sh`). It deploys the `ThroughputProbeProcessor` class, enables then restores the engine switch, and inserts up to 2,701 requests per point. A full run of 3 repetitions uses about 440 async executions: 132 busy hops and 14 tail executors per repetition.

## Prerequisites

- A fresh scratch org with `apex-job/src` deployed
- Zero `JobRequest__c` rows and no Watcher scheduled (the probe exits 3 otherwise)
- `sf` and `node` on the path

## Run

```
scripts/probes/throughput/run.sh <org>
scripts/probes/throughput/run.sh --check <org>   # dry-run deploy only
```

Never edit `run.sh` while it runs: bash reads the script as it executes.

## Knobs

| Variable            | Default | Meaning                                                                        |
| ------------------- | ------- | ------------------------------------------------------------------------------ |
| `POLL_SECONDS`      | 5       | wait between two reads of a running step (integer, at least 1)                 |
| `EXIT_WAIT_SECONDS` | 90      | how long the cleanup waits for the busy executors to end (integer, at least 1) |

## Exit codes

| Code | Meaning                                                                                                                       |
| ---- | ----------------------------------------------------------------------------------------------------------------------------- |
| 0    | every point passed                                                                                                            |
| 1    | a point failed: a request is not `READY` after the run, or was killed                                                         |
| 2    | usage, refused org or a script error                                                                                          |
| 3    | inconclusive, or the org is not clean at the start (a leftover request, a scheduled Watcher, a live executor or a held lease) |
| 130  | interrupted                                                                                                                   |

## Cleanup

The exit trap runs in this order, also after a failure or an interruption, and each step prints a `Cleanup:` line when it fails and goes on:

1. disable the engine, so no Finalizer re-enqueues
2. delete the probe requests
3. wait until no executor started by the probe is busy
4. abort the waiting executors started by the probe
5. delete the probe description
6. restore the engine switch to its recorded value (deleting the org default when there was none)
7. delete the probe class

When a `Cleanup:` line appears, do what it names by hand, or delete the throwaway org.
