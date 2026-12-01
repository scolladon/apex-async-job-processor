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

## Protocol

Every point is measured as follows, repetitions outer and points inner, so a drift of the org spreads over every point:

1. Wait up to `EXIT_WAIT_SECONDS` for no live executor and a free lease, then require no Watcher, no live executor, a free lease and no `JobRequest__c` row. Otherwise the point is `INCONCLUSIVE`.
2. Size the point: `ITEMS`, or the number of items that fills `TARGET_SECONDS` in at least `MIN_HOPS` hops on the cold trajectory, and predict its hop count and poll timeout.
3. Run `setup.apex`: it recreates the description through the subscriber's builder, so it starts at its cold defaults, and inserts the requests in one bulk DML. It prints the cold values; anything but `-1 0 0.74` makes the point `INCONCLUSIVE`. `T0` is the server time printed last.
4. Poll the probe requests every `POLL_SECONDS`: none left is done, one not `READY` is `RED` (a succeeded request is deleted by the Finalizer), still some at the predicted timeout is `INCONCLUSIVE`.
5. Wait up to 30 s for the chain tail: an executor waiting and none busy, among those created since `T0`.
6. Read the end of the run (the description's last execution time, in whole seconds, so the end is up to 1 s early), the largest chunk, the safety and the streak reached, and the executors created since `T0`. An end not after `T0`, or fewer than 3 executors (2 with `RATE_PER_MINUTE`), is `INCONCLUSIVE`.
7. Print the `RESULT` line, then clean the point: delete the probe requests, wait until no executor is busy, abort the waiting ones. Print `POINT t=<ms> rep=<n> GREEN|RED|INCONCLUSIVE`.

The run ends with a markdown summary, one row per point.

`RESULT` fields: `t` per-item run time in ms; `items` requests inserted; `hops` busy hops, read from the success streak (a cold run without failure succeeds once per busy hop); `hops_pred` hops predicted on the cold trajectory; `chunk` mean items per hop, warm-up included; `max_chunk` the largest chunk the engine reached; `safety` and `streak` the CPU safety and the success streak at the end; `run_s` seconds from `T0` to the end; `hop_s` seconds per hop; `overhead_s` seconds per hop beyond the items' own run time; `per_min` items per minute.

Summary columns: `W` items; `hops (pred)` median measured hops and the prediction; `per min` median and min-max over the repetitions; `X_cold(W, t)` the cold prediction; `X steady` the steady-state rate; `max chunk (pred)` and `end safety (pred)` the median reached and the prediction; `H (s)` the median seconds per hop, H = h + C · t; `h (s)` the median overhead per hop, H − (W / hops) · t; `per hour`, `per day` the median rate scaled; `executions/day` busy hops per day. The cold prediction and the steady rate need a `t = 0` point in the list, or `H0_SECONDS`.

The 1,000 and 2,000 ms points end before their chunk reaches its steady size: the cold prediction covers it.

Deploy the engine commit named in the summary header before a rerun.

Rate-limited run (one invocation, cold like every point):

```
RATE_PER_MINUTE=100 BURN_MS_LIST=0 ITEMS=300 H0_SECONDS=<h of the main run's t = 0 row> scripts/probes/throughput/run.sh <org>
```

## Runtime

About 10 to 13 minutes per repetition with the default list, 30 to 40 minutes for 3. The rate run takes about 7 to 8 minutes.

## Knobs

| Variable            | Default                     | Meaning                                                                        |
| ------------------- | --------------------------- | ------------------------------------------------------------------------------ |
| `POLL_SECONDS`      | 5                           | wait between two reads of a running step (integer, at least 1)                 |
| `EXIT_WAIT_SECONDS` | 90                          | how long the cleanup waits for the busy executors to end (integer, at least 1) |
| `BURN_MS_LIST`      | `0 10 50 100 500 1000 2000` | per-item run times to measure, in ms (integers)                                |
| `REPEATS`           | 3                           | repetitions of the whole list (integer, at least 1)                            |
| `TARGET_SECONDS`    | 60                          | run time a sized point aims at (integer, at least 1)                           |
| `MIN_HOPS`          | 3                           | fewest hops a sized point runs (integer, at least 1)                           |
| `ITEMS`             | unset                       | items per point instead of the sizing (integer, at least 1)                    |
| `RATE_PER_MINUTE`   | 0                           | `MaxExecutionsPerMinute__c` of the description, 0 for none (integer)           |
| `H0_SECONDS`        | unset                       | overhead per hop of the `t = 0` row of the main run, for a rate-limited run    |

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
