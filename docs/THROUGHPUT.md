# Throughput

How many items per minute one description processes, and how to measure it again. The model is derived from the engine code; the numbers come from the probe in [scripts/probes/throughput](../scripts/probes/throughput/README.md). Every number starts from a fresh description at its cold defaults, so it includes the warm-up a new subscriber meets.

## Summary

On a scratch org, from a fresh description at its cold defaults, one description processes a median of 3,367 trivial items per minute (t = 0; 2,956-4,141 over three repetitions) and 511 per minute at 100 ms per item (507-518). The CPU-bound point (2,000 ms per item) reaches 29.7 per minute with a chunk of 23 after three hops. With `MaxExecutionsPerMinute__c` = 100 the run delivers 142.3 per minute, warm-up included, against 95.0 once the idle delays dominate. Every number starts from a fresh description at its cold defaults and includes the warm-up a subscriber meets. A production pod may differ from a scratch org.

## Model

Single description, enough requests queued, starting from a fresh description at its cold defaults. The steady state is the limit the warm-up converges to.

| Symbol | Meaning                                        |
| ------ | ---------------------------------------------- |
| t      | per-item wall time (s)                         |
| t_c    | CPU time of a busy item, about t               |
| C      | items per chunk                                |
| h      | per-hop overhead (s)                           |
| d      | idle delay (min)                               |
| W      | items inserted for a point                     |
| c₀     | CPU a Queueable spends before sizing its chunk |

### Items per hop (steady state)

One description runs one chunk per Queueable ([one chunk per description per transaction](../DESIGN.md#one-chunk-per-description-per-transaction)), so a hop runs C items. Once the model is learned and the safety has reached 0.98 ([`MAX_SAFETY`](../apex-job/src/engine/domain/classes/consumption-learning/AdaptiveConsumptionLearner.cls#L4)):

```
C = min( 50,                       DEFAULT_MAX_CHUNK_SIZE: selector LIMIT and calculator start value
         L,                        MaxChunkSizeLimit__c when > 0 (default 50)
         C_dim for each dimension with a learned base > 0,
         F - 1,                    SmallestFailingChunk__c when > 1 (after a failure)
         R )                       remaining rate budget when MaxExecutionsPerMinute__c > 0

C_dim = floor( (A_dim - b) * s / p ) + 1        (0 when A_dim <= b)
A_cpu = 0.97 * (60,000 - c0) ms                 async CPU limit * AVAILABLE_LIMITS_BUFFER
b ~ p ~ t_c,   s -> 0.98                        learned base, per-item, safety
```

Constants: [`DEFAULT_MAX_CHUNK_SIZE`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L4) (50), [`AVAILABLE_LIMITS_BUFFER`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L10) (0.97), [`MAX_SAFETY`](../apex-job/src/engine/domain/classes/consumption-learning/AdaptiveConsumptionLearner.cls#L4) (0.98). Mechanism: [adaptive chunk calculation](../DESIGN.md#adaptive-chunk-calculation) and [safety boundaries](../DESIGN.md#safety-boundaries).

C_cpu >= 50 while (A_cpu - t_c) · s >= 49 · t_c, that is t_c <= about 1,140 ms at s = 0.98 and about 864 ms at the cold-start safety 0.74 ([`UNKNOWN_SAFETY`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L9)). Beyond it the chunk shrinks: 28 items at 2 s, about 11 at 5 s, from the formula. When b >= A_cpu (an item needing about 58-60 s of CPU; beyond 60 s the item is killed) the selector filters the description out (`CpuTimeBaseConsumption__c <= available`).

### Items per minute

```
H = h + C * t                       one hop: overhead + the chunk
X = 60 * C / H                      items per minute; x 60 per hour; x 1,440 per day of continuous work
E = 86,400 / H                      async executions per day while busy (one per hop)
```

### Regimes

| Regime     | When                     | X                                                            |
| ---------- | ------------------------ | ------------------------------------------------------------ |
| Hop-bound  | t << h / C (about 20 ms) | towards 60 · 50 / h, about 3,370 per minute with h0 = 0.89 s |
| Item-bound | h / C << t <= 1.14 s     | about 60 / t, minus the share h / H                          |
| CPU-bound  | t_c > 1.14 s             | 60 · C_cpu / (h + C_cpu · t), C_cpu < 50                     |
| Rate-bound | N < X (per minute)       | below N, cycles of one idle delay (see below)                |

h is not a constant: the overhead measured at t = 0 is h0 = 0.89 s, and the overhead of the other points differs from it (see [Measured](#measured)). The prediction column is X_cold(W, t) below, computed with h0.

### Warm-up from cold defaults

A fresh description has `MaxChunkSize__c` -1 ([`UNKNOWN_MAX_CHUNK_SIZE`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L2)), every base and per-item 0, every safety 0.74, `SuccessStreak__c` 0. Hop by hop (one chunk per hop; the learner runs in that hop's Finalizer, the next hop reads the result; see [consumption learning](../DESIGN.md#consumption-learning-algorithm) and [on success](../DESIGN.md#on-success)):

| Hop k  | Chunk sized by                                                                                                                                                                                                          | Learner after the hop (success)                                                                                                                                                                                                                                                                            |
| ------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1      | [bootstrap](../DESIGN.md#bootstrap-probe): `MaxChunkSize__c` < 1 gives [`COLD_START_CHUNK_SIZE`](../apex-job/src/engine/domain/classes/chunk-calculation/AdaptiveChunkCalculator.cls#L5) = 1, capped by the rate budget | streak 1; `MaxChunkSize__c` 1; no safety change; every base = that chunk's usage, a zero usage leaving it unknown (b is about t_c plus the chunk's fixed cost)                                                                                                                                             |
| 2      | model: per-item unknown, falls back to base; s = 0.74                                                                                                                                                                   | streak 2, every safety + [`SAFETY_STEP`](../apex-job/src/engine/domain/classes/consumption-learning/AdaptiveConsumptionLearner.cls#L2) 0.05 (0.79); per-item = (usage - b) / (C₂ - 1), about t_c, set directly                                                                                             |
| k >= 3 | model: learned b, p; s = s_k                                                                                                                                                                                            | safety + 0.05 until 0.98; hop 3 sets per-item = max(current, new) (kill cooldown, [`DEFAULT_KILL_COOLDOWN_COUNT`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L23) = 3); later hops blend with [`DEFAULT_LEARNING_RATE`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L20) 0.30 |

```
s_k     = min(0.98, 0.74 + 0.05 * (k - 2))                     safety used to size hop k >= 2: 0.74, 0.79, 0.84, 0.89, 0.94, 0.98 from hop 7
C_1     = 1
C_k     = min(50, L, R, floor((A_cpu - b) * s_k / p) + 1)      k >= 2, b ~ p ~ t_c (hop 2: p := b)
n(W, t) = the smallest n with C_1 + ... + C_n >= W             busy hops to drain W items
T_cold  = n(W, t) * h + W * t                                  run time (s), from the insert to the last chunk's end
X_cold(W, t) = 60 * W / T_cold                                 items per minute, warm-up included
```

T_cold has the form of the warm run time: n hops of overhead plus W items, whatever each chunk size, so the warm-up costs only the extra hops. h is the per-hop overhead measured the same way (insert to the last chunk's end). Two regimes follow from C_2:

- **t_c <= about 864 ms** (C_2 = 50 at s = 0.74): the warm-up is the bootstrap hop alone, n(W, t) = 1 + ceil((W - 1) / 50), one hop more than a warm start. Every later hop already runs the steady chunk.
- **t_c > about 864 ms**: chunks grow with the safety until hop 7. At 1,000 ms: 1, 43, 46, 48, 50 (steady from hop 5). At 2,000 ms: 1, 21, 23, 24, 25, 27, 28 (steady from hop 7). The learner reads slightly less CPU per item than the wall time, so a measured chunk can differ by one item from this prediction; the effect on items per minute is under 1 %.

The 1,000 ms and 2,000 ms points end before their chunk reaches the steady size, so their measured rate sits below X. X_cold covers that: it sums the actual trajectory, not the steady chunk. At t = 0 with h0 = 0.89 s, X_cold / X = 3,307 / 3,367, about 98 %: the bootstrap hop costs one hop in 55. Over an hour or a day of continuous work the warm-up happens once and its share vanishes.

A description is cold when it is created, after `ApexJobManager.resetConsumptionModel`, and after a learner reset (variation reset, floor kill). An idle gap keeps the learned state.

Can a cold description be killed during the warm-up? The code shows no path to it. For any hop, C <= (A_cpu - b) · s / p + 1, so the chunk's predicted CPU b + (C - 1) · p <= b + (A_cpu - b) · s <= A_cpu, and the Queueable's total stays at least 3 % (about 1.8 s) under the 60 s limit at s = 0.98. The warm-up only widens that margin: s <= 0.94 until hop 7 and, at hop 2, p := b >= the true per-item cost (b also holds the chunk's fixed cost). A kill needs an item to cost more CPU than learned by more than that margin, the same condition as in steady state. The bootstrap hop is a floor kill only when one item exceeds the limit on its own. A killed chunk's requests stay KILLED until the next hop retries them, so a probe point that sees a request that is not READY fails instead of publishing a number.

### Rate-limited description

`MaxExecutionsPerMinute__c` = N > 0 ([rate limit](../DESIGN.md#rate-limit)). When the window fills in under 60 s (N < X), each cycle runs k = ceil(N / C) busy hops (the last one sized to the remaining budget R), then one empty hop: the Finalizer that wrote the full log enqueues a delay-0 continuation, which finds the description blocked and enqueues the idle continuation with delay d. That executor starts λ (about 0-1 s) after the delay, the window has emptied, and it runs the next chunk:

```
Θ   = k * H + h_e + 60 * d + λ      cycle length (s); h_e ~ h, the empty hop
X_N = 60 * N / Θ                    items per minute
```

Cold, the first cycle has one hop more: the bootstrap hop runs min(1, R) = 1 item, then 50, then the remaining budget 49, so k₁ = 3; every later cycle is warm (the window has emptied, R = N). The probe's rate run (N = 100, t = 0, W = 300) drains as 1, 50, 49 | 50, 50 | 50, 50. Its run time ends at the last chunk, so it spans two full cycles and the busy hops of the third:

```
T_rate,cold = (k1 + 2 * k) * h + 2 * (h_e + 60 * d + λ)      k1 = 3, k = 2, d = 1
X_rate,cold = 60 * 300 / T_rate,cold
```

X_rate,cold counts only two idle delays for 300 items, so it sits above the long-run X_N. Both are given: X_rate,cold is the row's prediction, X_N the steady rate. With h0 = 0.89 s, N = 100 and λ = 0.5 s: X_rate,cold = 139.5 and X_N = 95.0 per minute.

`RateBlockedUntil__c` is the last chunk's end + 60 s, ceiled to the second. The idle executor starts at that chunk's end + the rest of its hop and Finalizer + h_e + 60 · d s + λ, so it normally finds the window open. If it starts before `RateBlockedUntil__c`, it runs empty and the cycle takes one more idle delay.

The limiter never exceeds N in any 60 s, and it delivers less than N per minute: once the window fills, the engine waits one idle delay, not until `RateBlockedUntil__c`. An earlier one-run warm pilot at N = 100 delivered 86-95 per minute, as the formula gives. For N close to X the cycle approaches k · H + 60 s: at N = 2,500 with h0 = 0.89 s, k = 50 hops of 0.89 s, Θ = 44.5 + 0.89 + 60 + 0.5 = 105.9 s and X_N = 60 · 2,500 / 105.9, about 1,420 per minute, 42 % of X (3,367). With N >= X the window never fills and X applies. This is the formula, not measured for large N.

### Idle and the idle delay

- When the queue drains, one idle executor runs every d minutes: 1,440 / d executions a day.
- A request inserted from a synchronous transaction wakes the engine at once: `wakeUp` enqueues at delay 0 and is gated only by a fresh lease or a `Processing` executor, not by a `Queued` idle continuation.
- A request inserted where the wake-up is skipped (inside a Queueable, Batch or `@future`) or scheduled for later waits for the next idle continuation (up to d min), or for the Watcher (up to [`WATCHER_INTERVAL_MINUTES`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L13) = 5 min) when no chain is alive. See [ApexJobConfigService](../DESIGN.md#apexjobconfigservice).
- d = [`DEFAULT_IDLE_ENQUEUE_DELAY_IN_MINUTES`](../apex-job/src/engine/domain/classes/ApexJobConstant.cls#L14) = 1 inside business hours; outside them `EnqueueDelayOutsideBusinessHours__c`, clamped to 0..10. d enters the rate-limited cycle (60 · d), the pickup latency above and the idle execution count. Formula only: a scratch org is always inside business hours and the probe never edits `BusinessHours`.

### Several descriptions

Each eligible description gets one chunk per hop, in selector order, so H = h + Σ Cᵢ · tᵢ, and each later chunk is sized against the CPU, heap and DML left by the earlier ones (a description whose base exceeds what is left is filtered out). `getJobCandidates` stops when fewer than 2 SOQL queries are left. Formula only, not measured: the table is single-description.

### Daily ceiling

`DailyAsyncApexExecutions` is shared by the org: 250,000, or 200 × user licences when larger. A busy single chain uses E = 86,400 / H executions a day, the share of the ceiling being E / 250,000 on a default org. At t = 0 (H = 0.89 s) E = 96,970 a day, 39 % of 250,000; at 100 ms per item (H = 5.80 s) E = 14,899, 6 %. Other async work in the org shares the same limit.

## Measured

Main run, 3 repetitions of each point, from a fresh description at its cold defaults:

Measured on a scratch org, 2026-11-30 UTC · API 68.0 · engine 13ade1a · 3 repetitions per point, median (min-max)

| t (ms) | W    | hops (pred) | per min, median (min-max) | X_cold(W, t) | X steady | max chunk (pred) | end safety (pred) | h (s) | per hour | per day | executions/day |
| ------ | ---- | ----------- | ------------------------- | ------------ | -------- | ---------------- | ----------------- | ----- | -------- | ------- | -------------- |
| 0      | 2701 | 54 (55)     | 3366.5 (2956.4-4140.7)    | 3307.0       | 3367.0   | 50 (50)          | 0.98 (0.98)       | 0.89  | 201990   | 4847760 | 96970          |
| 10     | 1851 | 37 (38)     | 2364.6 (1951.0-2602.0)    | 2120.8       | 2156.7   | 50 (50)          | 0.98 (0.98)       | 1.27  | 141876   | 3405024 | 68085          |
| 50     | 851  | 17 (18)     | 935.1 (886.5-947.6)       | 871.5        | 884.7    | 50 (50)          | 0.98 (0.98)       | 3.21  | 56106    | 1346544 | 26899          |
| 100    | 501  | 10 (11)     | 510.9 (507.2-518.3)       | 501.8        | 509.3    | 50 (50)          | 0.98 (0.98)       | 5.80  | 30654    | 735696  | 14899          |
| 500    | 151  | 4 (4)       | 116.2 (114.5-116.8)       | 114.6        | 115.9    | 50 (50)          | 0.89 (0.89)       | 19.78 | 6972     | 167328  | 4367           |
| 1000   | 90   | 3 (3)       | 59.0 (58.9-59.4)          | 58.3         | 58.9     | 46 (46)          | 0.84 (0.84)       | 30.51 | 3540     | 84960   | 2832           |
| 2000   | 45   | 3 (3)       | 29.7 (29.7-29.8)          | 29.1         | 29.5     | 23 (23)          | 0.84 (0.84)       | 30.28 | 1782     | 42768   | 2853           |

In the table, `h (s)` is the median seconds per hop, H = h + C · t, so it equals the overhead h only at t = 0; with the mean chunk W / hops, h = H - (W / hops) · t gives 0.77 s at 10 ms, 0.71 s at 50 ms and 0.79 s at 100 ms. `hops` counts the executors created since the insert minus the wake-up and the idle tail; the engine's own streak, which equals the prediction at every point, is one higher than it at the hop-bound points (54 against 55 at t = 0). X_cold(W, t) falls below the min-max of the 50, 100, 1000 and 2,000 ms rows: it uses h0 = 0.89 s, the t = 0 overhead, whose own repetitions span 0.73-1.02 s per hop, while the overhead computed above for those rows is lower (0.71 s and 0.79 s at 50 and 100 ms, 0.51 s at 1,000 ms and 0.28 s at 2,000 ms), so each hop is shorter than predicted.

Rate-limited run (N = 100, t = 0, W = 300, h0 = 0.89 s), 3 repetitions:

Measured on a scratch org, 2026-11-30 UTC · API 68.0 · engine 13ade1a · 3 repetitions per point, median (min-max)

| t (ms) | N   | W   | executors | per min, median (min-max) | X_rate,cold | X_N  | per hour | per day |
| ------ | --- | --- | --------- | ------------------------- | ----------- | ---- | -------- | ------- |
| 0      | 100 | 300 | 10        | 142.3 (142.0-142.7)       | 139.5       | 95.0 | 8538     | 204912  |

The measured 142.3 per minute is above X_rate,cold (139.5) and outside its min-max: the run took 126.5 s against the 129.0 s predicted, which sums nine hops at h0 (7 busy hops and 2 empty ones). X_N (95.0) is the long-run rate, reached only after many cycles. Not measured: several descriptions, outside business hours, production pods.

## How to rerun

Deploy the engine commit named in the summary header, then run the probe against a throwaway scratch org:

```
sf project deploy start -o <org> -d apex-job/src -w 20
scripts/probes/throughput/run.sh <org> > <run-log>
RATE_PER_MINUTE=100 BURN_MS_LIST=0 ITEMS=300 H0_SECONDS=<h of the t = 0 row> scripts/probes/throughput/run.sh <org> > <rate-log>
```

The protocol, knobs, exit codes and cleanup are in [the probe README](../scripts/probes/throughput/README.md).
