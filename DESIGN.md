# Design Document — Async Job Processor

A Salesforce DX unlocked package implementing a Queueable-based async job processor with adaptive governor limit tracking. Jobs are defined via `JobDescription__c` metadata and processed as `JobRequest__c` records in priority order, with chunk sizes dynamically adjusted based on learned consumption patterns.

---

## Table of Contents

- [Architecture Overview](#architecture-overview)
- [Data Model](#data-model)
- [Execution Flow](#execution-flow)
- [Domain Layer](#domain-layer)
- [Service Layer](#service-layer)
- [Adapter Layer](#adapter-layer)
- [Application Layer](#application-layer)
- [Adaptive Chunk Calculation](#adaptive-chunk-calculation)
- [Consumption Learning Algorithm](#consumption-learning-algorithm)
- [Governor Limit Tracking](#governor-limit-tracking)
- [Malformed Argument Handling](#malformed-argument-handling)
- [Monitoring UI](#monitoring-ui)
- [Operator Scripts](#operator-scripts)
- [Security Model](#security-model)
- [Extensibility](#extensibility)
- [Key Design Decisions](#key-design-decisions)

---

## Architecture Overview

Hexagonal architecture with four layers under `apex-job/src/engine/`:

```
┌─────────────────────────────────────────────────────────┐
│                    APPLICATION                          │
│  ApexJobManager (public API)                            │
│  AsyncApexJobExecutor (Queueable + Finalizer)           │
├─────────────────────────────────────────────────────────┤
│                      DOMAIN                             │
│  JobCandidate → JobExecutable → JobExecuted             │
│  LimitsUsage, ConsumptionModel, ApexJobStatus           │
│  AdaptiveChunkCalculator, AdaptiveConsumptionLearner    │
│  ChunkSizeLimit, ExecutionWriteBack                     │
├─────────────────────────────────────────────────────────┤
│                      SERVICE                            │
│  ApexJobFactory (DI), LimitService, JobExecutorService  │
│  ApexJobTransactionContext, ApexJobConfigService         │
├─────────────────────────────────────────────────────────┤
│                      ADAPTER                            │
│  JobSelectorImpl, JobRepositoryImpl (without sharing)   │
│  JobExecutorQueueableSpawner, ApexJobWatcher             │
│  ApexJobConfigServiceImpl, ApexJobLoggerImpl             │
└─────────────────────────────────────────────────────────┘
```

- **Application** — Public API and orchestration. The only external surface.
- **Domain** — Pure business logic, no database access. Core types model the job lifecycle.
- **Service** — Interfaces, DI container, transaction context. Bridges domain and adapter.
- **Adapter** — Database/external access, all `without sharing`. SOQL, DML, platform API calls.

Additional directories:
- `apex-job/src/admin/` — Permission sets and custom permissions.
- `apex-job/src/monitor/` — LWC monitoring console and Apex controller.

---

## Data Model

```
ApexJobConfig__c (Hierarchy Custom Setting)
  ├── Enabled__c (Checkbox, default: true)
  ├── EnqueueDelayOutsideBusinessHours__c (Number, default: 0)
  ├── ExecutorLeaseJobId__c (Text, engine-managed)
  └── ExecutorLeaseSince__c (DateTime, engine-managed)

JobDescription__c [1]                          JobRequest__c [N]
  ├── ProcessorName__c (Text, unique, ext ID)    ├── JobDescription__c (Lookup, required)
  ├── Enabled__c (Checkbox)                      ├── Argument__c (LongTextArea, 131072)
  ├── Priority__c (Number, default: -1)          ├── Status__c (Picklist: READY|FAILURE|KILLED|ABORTED|SUCCESS|MALFORMED_ARGUMENT)
  ├── isRecurrent__c (Checkbox)                  ├── Enabled__c (Checkbox)
  ├── AllowedDays__c (MultiselectPicklist)        ├── IsCandidate__c (Formula, Checkbox)
  ├── AllowedStartTime__c (Time)                 ├── AttemptNumber__c (Number)
  ├── AllowedEndTime__c (Time)                   ├── NextExecutionDateTime__c (DateTime, default NOW())
  ├── MinJobInterval__c (Number)                 ├── LastSelectionDateTime__c (DateTime)
  ├── MaxExecutionAttempt__c (Number, -1=∞)      ├── LastExecutionDateTime__c (DateTime)
  ├── MaxChunkSize__c (Number, -1=unknown)       ├── LastExecutionMessage__c (LongTextArea)
  ├── MaxChunkSizeLimit__c (Number, default: 50) ├── WaitTime__c (Number, ms)
  ├── SmallestFailingChunk__c (Number)           ├── ChunkRunTime__c (Number, ms)
  ├── ConsecutiveFailures__c (Number)            ├── UnitRunTime__c (Number, ms)
  ├── SuccessStreak__c (Number)                  ├── ProcessingTime__c (Number, ms)
  ├── VariationResetThreshold__c (Number, 0.3)   └── JobIds__c (LongTextArea, audit trail)
  ├── LearningRate__c (Number, 0.30)             // EWMA α — weight of the latest observation
  ├── VariationResetCount__c (Number, 3)         // consecutive variations before model reset
  ├── ConsecutiveVariationCount__c (Number, 0)   // engine-managed counter
  ├── KillCooldownCount__c (Number, 3)           // consecutive successes that must pass before EWMA resumes after a kill/failure
  ├── KillBackoffUntil__c (DateTime)             // engine-managed; not selected before this time after a floor kill
  ├── MaxExecutionsPerMinute__c (Number, 0 = no limit)
  ├── ExecutionsInCurrentWindow__c (Number)      // engine-managed; items in the last 60 s at the last write
  ├── RateLog__c (LongTextArea, 131072)          // engine-managed; endEpochMs:items; of the last 60 s
  ├── RateBlockedUntil__c (DateTime)             // engine-managed; not selected before this time
  ├── LastExecutionDateTime__c (DateTime)
  └── 18 dimensions × 3 fields = 54 consumption model fields
```

### The 18-Dimension Consumption Model

Each Salesforce governor limit dimension has three fields on `JobDescription__c`:

- **Base** — Fixed cost per chunk execution, independent of chunk size.
- **PerItem** — Marginal cost per additional item beyond the first.
- **Safety** — Fraction [0.5–0.98] of remaining capacity to target.

| # | Dimension | Salesforce Governor Limit |
|---|---|---|
| 1 | `cpuTime` | CPU time (10,000 ms) |
| 2 | `heapSize` | Heap size (12 MB async) |
| 3 | `callout` | Total callouts (100) |
| 4 | `calloutTime` | Callout time (120,000 ms, custom-tracked) |
| 5 | `publishImmediateDml` | Platform event immediate DML (150) |
| 6 | `dmlRows` | DML rows (10,000) |
| 7 | `dmlStatements` | DML statements (150) |
| 8 | `queryRows` | Query rows (50,000) |
| 9 | `queries` | SOQL queries (100) |
| 10 | `soslQueries` | SOSL queries (20) |
| 11 | `futureCalls` | @future calls (50) |
| 12 | `aggregateQueries` | Aggregate queries (300) |
| 13 | `apexCursorRows` | Apex cursor rows (300,000) |
| 14 | `fetchCallsOnApexCursor` | Fetch calls on Apex cursor (2,000) |
| 15 | `emailInvocations` | Email invocations (10) |
| 16 | `mobilePushApexCalls` | Mobile push calls (10) |
| 17 | `queryLocatorRows` | Query locator rows (10,000) |
| 18 | `queueableJobs` | Queueable jobs (1) |

Field names are derived algorithmically by `ConsumptionModel.asList()` from `LimitsUsage.dimensions()`:
```
dimension "cpuTime" → CpuTimeBaseConsumption__c, CpuTimePerItemConsumption__c, CpuTimeSafety__c
```

### IsCandidate__c Formula Field

All scheduling eligibility is encapsulated in a single formula on `JobRequest__c`:

```
Enabled__c = TRUE
AND JobDescription__r.Enabled__c = TRUE
AND Status__c IN (READY, FAILURE, KILLED)
AND NextExecutionDateTime__c <= NOW()
AND (AttemptNumber__c < MaxExecutionAttempt__c OR MaxExecutionAttempt__c = -1)
AND (AllowedDays__c includes current day OR AllowedDays__c IS NULL)
AND (TIMENOW() between AllowedStartTime__c and AllowedEndTime__c, or both NULL)
AND (KillBackoffUntil__c IS NULL OR NOW() >= KillBackoffUntil__c)
AND (MaxExecutionsPerMinute__c IS NULL OR = 0 OR RateBlockedUntil__c IS NULL OR NOW() >= RateBlockedUntil__c)
```

The selector query filters on `IsCandidate__c = TRUE AND NextExecutionDateTime__c <= :now`; the date filter is indexed.

A request runs when `NextExecutionDateTime__c <= now`; leave the field unset on insert to run as soon as possible. A `null` date (explicit on insert, or left by an update) means not scheduled, so a manual re-queue must set a date.

### Rate limit

A description with `MaxExecutionsPerMinute__c` = N runs at most N items in any 60 s; items are `JobRequest__c` rows.

- Every staged chunk (success, failure, abort, kill, malformed, rolled back) is logged at its end in `RateLog__c` by the Finalizer, as `endEpochMs:items;` entries.
- The budget is checked at selection by `AdaptiveChunkCalculator` through `SlidingRateWindow`. The log is the authority.
- `RateBlockedUntil__c` is only a selector filter. It is recomputed at each write with the N of that write and rounded up to the second, because a DateTime field floors milliseconds.
- An oversized log (`RateLog__c` holds 131072 characters) coalesces its oldest entries, which over-counts. Malformed entries are skipped. An entry ending after the read or write time can only come from an edit: it is not counted and the next write drops it, so it cannot block the description. Item counts are summed as `Long`, so an edited log cannot wrap the count and lift the cap.
- Reset clears the log and the hint.
- No seed: in the minute after deploy, up to N extra items may be admitted once.
- Cold start: the probes showed a one-item overrun, so the calculator caps its below-one path by the remaining budget and `JobCandidate` always asks the calculator. Every sizing path re-checks the log.

Throughput impact: [docs/THROUGHPUT.md](docs/THROUGHPUT.md#rate-limited-description)

---

## Execution Flow

```
External trigger (ApexJobWatcher scheduled job or JobRequest insert trigger)
     │   JobRequestAfterInsert → JobExecutorQueueableSpawner.wakeUp()
     │   (once per transaction; skipped in Batch/@future) → enqueue(0)
     ▼
JobExecutorQueueableSpawner.enqueue()
     │ (delay-0 enqueues are signed; the Watcher and the idle continuation
     │  gate on isAlive and enqueue unsigned)
     ▼
System.enqueueJob(new AsyncApexJobExecutor(), options)
     │
     ▼
═══════════════════════════════════════════════════════════
  QUEUEABLE TRANSACTION — AsyncApexJobExecutor.execute(QueueableContext)
═══════════════════════════════════════════════════════════
     │
     ├── attachFinalizer(this)
     ├── cannotRun() guard (system enabled? no duplicate executor?)
     │
     └── LOOP:
          ├── JobRepository.getJobCandidates(alreadyExecuted)
          │     └── JobSelectorImpl: 18-dimension WHERE + IsCandidate__c = TRUE + NextExecutionDateTime__c <= now (indexed)
          │          ORDER BY Priority DESC, MaxChunkSize ASC, ...
          │
          ├── JobCandidate.getExecutableChunk()
          │     ├── MaxChunkSize == -1? → chunk = 1 (bootstrap probe)
          │     └── AdaptiveChunkCalculator.getMaxPossible(jobDescription)
          │           └── min across 18 dims: (available - base) × safety / perItem + 1
          │
          ├── JobExecutable.executeChunk()
          │     ├── Type.forName(processorName).newInstance() → ApexJob
          │     ├── LimitService.startSnapshot()
          │     ├── apexJob.execute(ApexJobContext)      ← USER CODE
          │     ├── LimitService.stopSnapshot() → LimitsUsage delta
          │     └── return JobExecuted
          │
          └── accumulate result, loop back
               (exits when no candidates remain or governor limits exhausted)
     │
     ▼
═══════════════════════════════════════════════════════════
  FINALIZER TRANSACTION — AsyncApexJobExecutor.execute(FinalizerContext)
═══════════════════════════════════════════════════════════
     │
     ├── [Block 1: Persist]
     │     ├── UNHANDLED_EXCEPTION →
     │     │     charged chunk (in flight, else list tail) → synthesize KILLED
     │     │     other completed chunks → rolledBackBy(): request trace only,
     │     │       description staged as a completed run
     │     │     one engine error line each (logged before recording)
     │     └── JobRepository.recordJobExecution(results) (re-read, write only engine-owned fields)
     │           ├── per result, JobExecuted.stageOutcomeOn(stored description):
     │           │     ├── request side: completed-run staging or rollback trace
     │           │     ├── Calculate timing metrics
     │           │     └── Determine next status (state machine)
     │           ├── then, only if no learned field changed, JobExecuted.stageLearning():
     │           │     └── ConsumptionLearner.adjustFrom{Success|Failure|Kill}()
     │           ├── Database.update(records, allOrNone=false)
     │           └── Database.delete(successfulJobs, allOrNone=false)
     │
     ├── ExecutorLease.releaseFor(parent job)
     │
     └── [Block 2: Re-enqueue]
           ├── results recorded → JobExecutorSpawner.enqueueContinuation(parent job)
           └── idle, or recording threw (results discarded) → JobExecutorSpawner.enqueueIdleContinuation(parent job), configured idle delay
```

### Job Request Lifecycle

```
Created (READY) ──▶ Picked up (IsCandidate__c = TRUE)
    │
    ├── SUCCESS ──▶ Record DELETED (non-recurrent)
    ├── SUCCESS ──▶ READY + NextExecutionDateTime (recurrent)
    ├── FAILURE ──▶ READY + NextExecutionDateTime, AttemptNumber++
    ├── KILLED  ──▶ READY + NextExecutionDateTime
    ├── ROLLED BACK ──▶ status/attempt unchanged, trace written, re-selected
    └── ABORTED ──▶ Final state (attempt limit reached)
```

---

## Domain Layer

All domain classes live under `apex-job/src/engine/domain/classes/`. No database access.

### Core Types

| Class | Responsibility |
|---|---|
| `ApexJob` | Interface — the single extension point. Implementors define `execute(ApexJobContext): ApexJobResult`. |
| `ApexJobContext` | Read-only carrier of deserialized `Argument__c` values for a chunk. |
| `ApexJobResult` | Execution outcome. Contains `ApexJobStatus` + optional error + mutable `consumedLimits` (populated post-execution by infrastructure). |
| `ApexJobStatus` | Enum: `READY`, `SUCCESS`, `FAILURE`, `ABORTED`, `KILLED`, `MALFORMED_ARGUMENT`. |
| `JobRequestArgumentParser` | Parses each `JobRequest__c.Argument__c` via `JSON.deserializeUntyped`, returning a `ParseResult(validArguments, malformedErrors)` so one bad row can't fail the whole chunk. |
| `ExecutionWriteBack` | Pure value type the repository builds per executed chunk from the selector's copy and the re-read stored row: it yields the request, outcome and learned rows to write and says whether the learning group changed since selection. See Engine write-back. |
| `ApexJobConstant` | Sentinel values: `UNKNOWN_MAX_CHUNK_SIZE = -1`, `UNKNOWN_SAFETY = 0.74`, `DEFAULT_MAX_CHUNK_SIZE = 50`. |
| `LimitsUsage` | Map-backed store with 18 typed properties. `dimensions()` returns the canonical ordered list driving the entire system. |
| `ConsumptionModel` | Flyweight mapping a dimension name to its three `JobDescription__c` field names. `asList()` is lazily cached. |

### Lifecycle Objects

**`JobCandidate`** — Wraps a `JobDescription__c` with its eligible `JobRequest__c` list. `getExecutableChunk()` computes chunk size and produces a `JobExecutable`. Bootstrap logic: `MaxChunkSize__c == -1` forces `chunkSize = 1`.

**`JobExecutable`** — Executes a chunk. Parses arguments via `JobRequestArgumentParser`; short-circuits to `MALFORMED_ARGUMENT` without invoking the processor when every request is malformed. Otherwise instantiates the processor via reflection (`Type.forName`), passes only the valid arguments, wraps execution in limit snapshots. Catches processor exceptions and converts to `FAILURE` results. Attaches `malformedRequestErrors` to the `ApexJobResult` for per-request staging. Returns a `JobExecuted`.

**`JobExecuted`** — Post-execution staging. Exposes `executable` (public read-only reference to the source `JobExecutable`, used by the finalizer to tell the in-flight chunk from the completed ones). Three responsibilities:
1. Stage `JobRequest__c` records: compute timing metrics, determine next status via a state machine. Malformed requests (in `malformedRequestErrors`) are tagged terminal (`Status__c = MALFORMED_ARGUMENT`, no retry).
2. Drive consumption learning: route to `ConsumptionLearner.adjustFrom{Success|Failure|Kill}()` based on result status. Skipped entirely when the chunk-level status is `MALFORMED_ARGUMENT` — no processor ran, so no limits were consumed that deserve learning.
3. Record a rollback: `rolledBackBy(Id, JobExecuted.RollbackCause)` returns a rolled-back copy whose request side only writes the rollback trace (`LastExecutionMessage__c`) while the description side stages as a completed run; `describeRollback()` renders the engine log line.

### Subdirectories

- `chunk-calculation/` — `ChunkSizeCalculator` interface + `AdaptiveChunkCalculator` implementation; `ChunkSizeLimit` is the value type behind `MaxChunkSizeLimit__c`: a blank, 0 or negative limit caps nothing.
- `consumption-learning/` — `ConsumptionLearner` interface + `AdaptiveConsumptionLearner` implementation; `KillRule` holds the kill predicates the learner branches on (floor kill, exhausted attempts).

---

## Service Layer

All services live under `apex-job/src/engine/service/`.

### ApexJobFactory — DI Container

`ApexJobFactory` interface with `ApexJobFactoryImpl` implementation. All instances are **static lazy singletons** — one per transaction, shared across the entire execution loop.

```
getLogger()                → class named by ApexJobConfig__c.LoggerClassName__c (fail-safe wrapped), else ApexJobLoggerImpl
getSelector()              → JobSelectorImpl
getRepository()            → JobRepositoryImpl
getSpawner()               → JobExecutorQueueableSpawner
getExecutorService()       → JobExecutorServiceImpl
getExecutorLease()         → ExecutorLeaseImpl
getFinalizerAttacher()     → JobExecutorFinalizerAttacherImpl
getConfigService()         → ApexJobConfigServiceImpl
getLimitService()           → LimitServiceImpl
getChunkSizeCalculator()   → AdaptiveChunkCalculator
getConsumptionLearner(job) → new AdaptiveConsumptionLearner(job)  // NOT a singleton
getArgumentParser()        → JobRequestArgumentParser
```

Every component follows the same DI handshake:
```apex
public SomeClass() { this(new ApexJobFactoryImpl()); }          // production
@TestVisible private SomeClass(ApexJobFactory factory) { ... }   // test injection
```

### LimitService

Tracks 18 governor limit dimensions. `startSnapshot()` / `stopSnapshot()` measure deltas. `getAvailableLimits()` returns remaining capacity with a 3% buffer on `cpuTime` and `heapSize`.

**Callout time** has no `System.Limits` API — tracked via a static `totalCalloutTimeConsumedInMs` accumulator using wall-clock timestamps, detected by comparing `Limits.getCallouts()` before and after.

### ApexJobTransactionContext

Static singleton holding two per-transaction booleans. `hasExecutedJobs` is set to `true` after the first chunk executes and is consumed by `JobSelectorImpl` to control whether unknown-model jobs (`MaxChunkSize = -1`) are included in the candidate query. `hasAttemptedWakeUp` is set by `JobExecutorQueueableSpawner.wakeUp()` so the insert trigger attempts at most one wake-up per transaction.

### ApexJobConfigService

Reads `ApexJobConfig__c.getOrgDefaults()` on every call, so a change made earlier in the same transaction is seen (a custom setting read costs no SOQL). `getConfig()` is on the port and returns that org default row (the executor lease reads it through the port). Provides `isSystemEnabled()` (global kill switch), `getEnqueueDelayInMinutes()` (idle re-enqueue delay, considering business hours, clamped to [0, 10] minutes) and `getLoggerClassName()` (the configured logger class name, null when unset).

Throughput impact: [docs/THROUGHPUT.md](docs/THROUGHPUT.md#idle-and-the-idle-delay)

### JobExecutorService

Queries `AsyncApexJob` to detect if another `AsyncApexJobExecutor` is already running. Prevents duplicate parallel executors.

---

## Adapter Layer

All adapters live under `apex-job/src/engine/adapter/`, all `without sharing`.

### JobSelectorImpl — 18-Dimension SOQL

The WHERE clause includes all 18 base-consumption checks plus structural filters:

```sql
WHERE JobDescription__c NOT IN :excludedIds
  AND IsCandidate__c = TRUE
  AND NextExecutionDateTime__c <= :now
  AND JobDescription__r.MaxChunkSize__c >= :minMaxChunkSize
  AND JobDescription__r.CpuTimeBaseConsumption__c <= :availableLimits.cpuTime
  AND JobDescription__r.HeapSizeBaseConsumption__c <= :availableLimits.heapSize
  ... (16 more dimensions)
ORDER BY Priority__c DESC, MaxChunkSize__c ASC,
         CalloutBaseConsumption__c ASC, LastExecutionDateTime__c ASC NULLS FIRST,
         NextExecutionDateTime__c ASC
LIMIT 50
```

`NextExecutionDateTime__c` carries a custom index (`allowNullValues` true); the explicit filter lets the optimizer lead with it, and the formula stays as the residual check.

**Callout guard**: If DML has occurred in the transaction, `maxCallout` is set to 0, excluding callout-making jobs (prevents Salesforce's "Uncommitted Work Pending" error).

### JobRepositoryImpl — Result Persistence

`recordJobExecution()` runs in the Finalizer. Uses `Database.update(records, false)` and `Database.delete(successJobs, false)` — `allOrNone: false` is deliberate because partial success beats total failure in the Finalizer context.

`JobIds__c` accumulation: appends the 15-char async job ID to a semicolon-delimited string, and keeps only the last 20 ids.

### JobExecutorQueueableSpawner

Enqueues the next `AsyncApexJobExecutor`. The delay-0 enqueues (wake-up, monitor restart, continuation) carry a `QueueableDuplicateSignature` to prevent race-condition double-enqueues. A refused signed enqueue logs the held-signature line (debug), the stack trace (debug) and one error, and returns `null`; it never logs "engine killed". Every enqueue first checks for a free queueable slot (`Limits.getQueueableJobs() < Limits.getLimitQueueableJobs()`) and returns `null` otherwise, ahead of the running or lease check. `wakeUp()` is the trigger's entry point: once per transaction, skipped in Batch and `@future` contexts.

Two methods serve the Finalizer. `enqueueContinuation(parentJobId)` enqueues with delay 0 after chunks were recorded; it is blocked only by a fresh lease of another job. It does not wait on a `Processing` executor: while the parent's lease is fresh, every Queueable that starts yields, so a `Processing` executor is a yielder, and waiting on it would leave only that yielder's idle continuation and stall the busy chain for the idle delay. On the residual paths where the parent wrote no lease (rollback, no DML room, a failed hold), the continuation may be enqueued while a real executor is `Processing`: the Queueable start check makes it yield, and a duplicate run would need a second executor in a row that also writes no lease. `enqueueIdleContinuation(parentJobId)` enqueues after the configured idle delay when nothing ran, unsigned; it is blocked only by another alive executor of the class (`JobExecutorService.isAlive(parentJobId)`), not by a lease, since an idle executor holds none and a lease of another job must not postpone the idle chain forever.

`enqueue()`, the Watcher's entry point, checks the free slot and the enabled flag, then the lease (`isHeldByOtherThan(null)`), then `isAlive(null)`, and enqueues unsigned with the idle delay. A refused Watcher run logs nothing.

### Engine write-back

The `JobDescription__r` the Finalizer holds is the selector's snapshot, taken before the chunk ran. The description has other writers while the chunk runs: the operator (Reset, enable or disable, priority, rate limit, any field edit), subscriber automation on `JobDescription__c`, and, on the residual paths below, an overlapping executor's Finalizer. Writing the snapshot back would revert all of them. So the Finalizer writes only the fields the engine owns, and learns only when no learned field changed since selection.

`JobRepositoryImpl.recordJobExecution` re-reads the stored description rows once (`Database.queryWithBinds`, system mode) and builds one `ExecutionWriteBack` per executed chunk from the selected copy and its stored row. It never writes the selector's copy. Three field groups are written as fresh rows:

| Group | Fields | Written |
|---|---|---|
| Request | `Status__c`, `LastExecutionMessage__c`, `NextExecutionDateTime__c`, `AttemptNumber__c`, `LastSelectionDateTime__c`, `LastExecutionDateTime__c`, `WaitTime__c`, `ChunkRunTime__c`, `UnitRunTime__c`, `ProcessingTime__c`, `JobIds__c` | Always |
| Outcome | `LastExecutionDateTime__c`, `RateLog__c`, `RateBlockedUntil__c`, `ExecutionsInCurrentWindow__c` | Always; the rate entry is recorded on the stored log, so a Reset's clear or an overlapping executor's entry is kept |
| Learning | every `ConsumptionModel.asList()` field, `MaxChunkSize__c`, `ConsecutiveFailures__c`, `SuccessStreak__c`, `SmallestFailingChunk__c`, `ConsecutiveVariationCount__c`, `KillBackoffUntil__c` | Only when unchanged since selection |

The change check compares the values of the learning group between the selected copy and the stored row. It does not compare `SystemModstamp`: the platform stores audit and DateTime values to the whole second, so a Reset in the same second as the previous write would be invisible. When any learning field differs (a Reset, or another Finalizer's learning), the chunk's learning is discarded and only the outcome group is written. An edit of any other field (priority, rate limit, enable flag) does not skip learning and is never overwritten, since those fields are not in any written group.

The three mechanisms are layers, not alternatives:

| Layer | Protects | What the others leave open |
|---|---|---|
| Owned fields only | Fields the engine never writes: `Enabled__c`, `Priority__c`, `MaxExecutionsPerMinute__c`, request `Enabled__c` | A field both the engine and another writer own: Reset writes the model fields and clears the rate log |
| Re-read of the stored row | The rate log, recorded on the stored log | The re-read alone says nothing about whether learning still applies; learning on the re-read copy would turn a Reset's `-1` into this chunk's size |
| Learned-field value check | The model: a Reset survives whole whatever second it lands in | Without owned fields it still reverts operator fields on the unchanged path; without the re-read it has nothing to compare and no stored log to record the rate on |

**Per-chunk learning isolation**: `descriptionRowsOf` runs the learner in a `try`. A learning exception is logged as one error line naming the chunk, that chunk's outcome group is still written, and the partial mutations the learner left on the in-memory description are never copied. The other chunks and this chunk's outcome are recorded, so the Finalizer still takes `enqueueContinuation`. A throw from the re-read or from the DML statement itself is a failed recording and keeps the idle delay.

### Executor lease

The engine must know whether another executor is still working, and working includes its Finalizer, where results, rate entries and learning are committed. The platform does not say. The parent `AsyncApexJob` reads `Completed` from inside its own Finalizer. No `AsyncApexJob` row, `JobType` or field tells a pending Finalizer from a committed one. The Queueable and its Finalizer share one request id, so there is no second job to look up. Without more, `isRunning` reports nothing during the Finalizer, and a wake-up or the Watcher starts a second executor that re-runs the same requests. So the engine records the fact itself.

`ExecutorLease` is a port (`service/`) with an adapter `ExecutorLeaseImpl`. The state is two engine-managed fields on the `ApexJobConfig__c` org default, `ExecutorLeaseJobId__c` and `ExecutorLeaseSince__c`, read at no SOQL cost through `ApexJobConfigService.getConfig()` and written with only those two fields.

| State | How it is reached | Effect on `isHeldByOtherThan(id)` |
|---|---|---|
| Free | Both fields blank | false |
| Held | `holdFor(queueableJobId)` as the last act of a Queueable that ran at least one chunk | true for any other job while `ExecutorLeaseSince__c` is less than `EXECUTOR_LEASE_GRACE_MINUTES` (1) old |
| Released | `releaseFor(parentJobId)` in the parent's Finalizer, same commit as the results; clears only a lease naming that parent, and logs a failed write instead of throwing | false |
| Stale | The grace elapsed without a release | false: treated as dead |

`JobExecutorServiceImpl.isRunning(id)` is `isHeldByOtherThan(id) || isProcessing(id)`.

`JobExecutorServiceImpl.isAlive(id)` is true when an executor other than `id` is Queued, Holding, Preparing or Processing; it costs one `AsyncApexJob` count. Unlike `isRunning`, it sees an executor that is still waiting for its delay, and it does not see an aborted one.

**DML reserve and skip**: `LimitServiceImpl` subtracts `ENGINE_RESERVED_DML_STATEMENTS` and `ENGINE_RESERVED_DML_ROWS` (1 each) from the available DML, so chunk sizing leaves room for the lease write. `holdFor` calls `LimitService.hasDmlRoom()` and, when no statement or row is left (a chunk overshot its estimate), skips the write and logs one error naming the job. `releaseFor` does the same in the Finalizer, where no reserve applies: a trigger fired by the write-back can spend its budget, and a release DML past the limit would throw an uncatchable `LimitException` that rolls back every recorded result (`scripts/probes/finalizer-budget`).

Accepted residuals:

| Residual | When | Effect | Bound / why accepted |
|---|---|---|---|
| Rollback, early retry | The Queueable ends in `UNHANDLED_EXCEPTION`; its lease write is rolled back | An executor may start during that Finalizer and re-run the rolled-back chunks | They run again anyway; the rate entry is kept by the write-back |
| No DML room, one possible duplicate | A chunk overshot its estimate and used the reserved statement or row | The lease is skipped (one error line); an overlapping executor may re-run that Queueable's requests once | Rare: the reserve leaves room in the normal case |
| Finalizer dies | An uncatchable limit in the Finalizer itself, for example a trigger on `JobRequest__c` that spends the whole DML budget during the write-back | Nothing is recorded (no outcome, attempt, kill or learning) and nothing re-enqueued: the requests rerun after the grace with their side effects, at the next Watcher tick, and again on every cycle while the cause stays | 1 minute lease block, at most 5 minutes chain restart; the engine cannot see a failure of its own Finalizer |
| No DML room at the release | The write-back fits but leaves no statement or row for the release | The release is skipped (one error line); the results are kept and the chain pauses until the lease is stale | The lease grace (1 minute), seen on a scratch org |
| Finalizer pending longer than the grace | A Finalizer still uncommitted after 1 minute | Treated as dead: a second executor may run | The engine's Finalizer is deterministic and fast |
| Hold DML throws | `holdFor` fails at the Queueable end (for example a row lock on the config) | One error line naming the job; no lease is written, so an overlapping executor may re-run that Queueable's requests once | Rare; the Queueable's completed chunks are kept instead of being rolled back |
| Release DML throws | `releaseFor` fails in the Finalizer | One error line; wake-ups and the successor's start are blocked until the lease is stale | Stall at most the grace; nothing lost, the Finalizer still re-enqueues because a continuation ignores its own parent's lease |
| Same-millisecond start | Two Queueables start together with no Processing row and no lease | Both may run | Exists without the lease, not widened |
| Reset of an already-reset description | The selected copy is already at the reset values and a Reset lands during the run | The value check sees no change, so this chunk's learning is applied | Harmless: the row then holds what a Reset followed by this chunk would hold |

`ApexJobLogger` exposes `error()`, `debug()` and `flush()`. The engine calls `flush()` in one place: a `finally` around the whole Finalizer body, after recording and re-enqueueing; the Queueable never flushes. Each executor resolves a fresh logger with `ApexJobFactory.newLogger()` when it is created, and both its Queueable and its Finalizer first call `ApexJobFactory.adoptLogger()` with it, so the spawner and every other service log into that one instance, the single Finalizer flush covers the Queueable's lines and its own, and the executor the Finalizer enqueues starts with a fresh logger instead of inheriting the buffered one. Lines logged outside a Queueable and its Finalizer (trigger wake-up, watcher) are never flushed by the engine. The per-chunk Queueable debug line is a bounded summary from `JobExecuted.describeExecution()`: description name, request ids, status. Adapters buffer lines and persist them in `flush()`.

### ApexJobWatcher — Schedulable Watchdog

12 cron jobs (every 5 minutes) call `spawner.enqueue()`. If the executor chain dies unexpectedly, the watcher restarts it within 5 minutes: it enqueues unless an executor is alive or another job holds a fresh lease, also after an external abort of a queued executor. A refused Watcher run logs nothing. Scheduling is idempotent — checks for existing `CronTrigger` records before creating.

### Other Adapters

| Class | Purpose |
|---|---|
| `ApexJobRepositoryImpl` | Simple CRUD for `ApexJobManager` public API (insert/update/upsert). |
| `JobExecutorFinalizerAttacherImpl` | Thin wrapper around `System.attachFinalizer()` for testability. |
| `ApexJobConfigServiceImpl` | Reads `ApexJobConfig__c` custom setting + `BusinessHours` for off-hours delay. |
| `ExecutorLeaseImpl` | Implements `ExecutorLease`: holds, checks and releases the executor lease on the `ApexJobConfig__c` org default (`without sharing`). |
| `ApexJobLoggerImpl` | Delegates to `System.debug()`. |
| `ApexJobLoggerResolver` | Turns `LoggerClassName__c` into a logger; never throws, falls back to `ApexJobLoggerImpl` with one error line. |
| `ApexJobFailSafeLogger` | Wraps the subscriber logger; a throw re-routes the line and the failure to `ApexJobLoggerImpl`. |
| `JobDescriptionActionsController` | `with sharing`, `@AuraEnabled` bridge for the reset consumption model LWC action; reads `WITH USER_MODE`, so object and field access gate the action. |

---

## Application Layer

### ApexJobManager — Public API

Static utility class providing all external operations:

```apex
// Create a job request
ApexJobManager.request()
    .forProcessor('MyProcessor')
    .payload(myObject)
    .scheduleAt(Datetime.now().addHours(1))
    .save();

// Define a job type
ApexJobManager.define()
    .processor('MyProcessorClassName')
    .priority(10)
    .recurrent()
    .maxAttempts(3)
    .save();

// Admin operations
ApexJobManager.enableJobDescription(id);
ApexJobManager.disableJobDescription(id);
ApexJobManager.enableJobRequest(id);
ApexJobManager.disableJobRequest(id);
ApexJobManager.resetConsumptionModel(processorName);
```

### AsyncApexJobExecutor — The Runtime Engine

Implements `Queueable`, `Finalizer`, and `Database.AllowsCallouts`. The same instance serves both roles — Salesforce preserves the object heap across the Queueable→Finalizer boundary, allowing `lastExecutableJob` and `jobExecutionResults` to flow without external storage.

**Queueable phase**: Attaches self as Finalizer, runs an infinite loop querying candidates and executing chunks until no candidates remain or governor limits are exhausted. As its last act, when at least one chunk ran, it holds the executor lease for its own job (`ExecutorLease.holdFor`), after all callouts since DML before a callout drops the callout descriptions.

**Finalizer phase**: Two independent try/catch blocks:
1. **Persist**: If `UNHANDLED_EXCEPTION`: the chunk in flight (else the last completed one) is recorded `KILLED`; every other completed chunk is recorded rolled back (request status and attempt unchanged, trace written, description learns), one error line each. Persist all results via `recordJobExecution`.
2. **Re-enqueue**: If system enabled, enqueue the next executor (delay 0 if work done and recorded; configured idle delay if idle or if recording threw, results discarded).

The two-block design ensures a persistence failure does not prevent re-enqueueing. Between them the Finalizer releases the lease named by its parent job in the same transaction as the results.

A Queueable also starts only when `isRunning` is false: no other executor is `Processing` and no other job holds a fresh lease.

---

## Adaptive Chunk Calculation

`AdaptiveChunkCalculator` computes the maximum safe chunk size for a job within current governor limits.

### Formula (per dimension)

```
chunk = ((available - base) × safety / perItem) + 1
```

- `available` = remaining capacity from `LimitService.getAvailableLimits()`
- `base` = learned fixed overhead from `JobDescription__c`
- `perItem` = learned marginal cost per item (falls back to `base` if unknown)
- `safety` = learned safety factor [0.5–0.98]
- `+1` because `base` covers item #1

### Multi-Dimension Constraint

The calculator iterates all 18 dimensions and takes the **minimum** chunk size across all dimensions with a known `base > 0`. Early exit if any dimension yields `≤ 1`.

### Hard Limits Applied After Model Calculation

1. `MaxChunkSizeLimit__c` — Absolute upper cap (default 50). A blank, 0 or negative value means no cap (applied through `ChunkSizeLimit`).
2. `SmallestFailingChunk__c - 1` — Stays below the smallest previously-failing chunk size.

### Bootstrap Probe

When `MaxChunkSize__c == -1` (unknown), `JobCandidate` still asks the calculator, which returns `min(COLD_START_CHUNK_SIZE, remainingRateBudget)`, i.e. `chunkSize = 1` without a rate limit. This single-item probe establishes the initial `base` measurement. Only after `chunkSize > 1` runs does `perItem` get learned.

Throughput impact: [docs/THROUGHPUT.md](docs/THROUGHPUT.md#items-per-hop-steady-state)

---

## Consumption Learning Algorithm

`AdaptiveConsumptionLearner` updates the `JobDescription__c` consumption model after each execution.

### Safety Boundaries

```
SAFETY_STEP                   = 0.05  (±5% per execution)
MIN_SAFETY                    = 0.5   (floor)
MAX_SAFETY                    = 0.98  (ceiling)
KILL_PENALTY                  = 1.1   (10% inflation on KILL)
DEFAULT_LEARNING_RATE         = 0.30  (EWMA α — weight of latest observation)
DEFAULT_VARIATION_RESET_COUNT = 3     (consecutive variations before reset)
DEFAULT_KILL_COOLDOWN_COUNT   = 3     (consecutive successes before EWMA resumes after a kill/failure)
```

### On Success

1. Reset `ConsecutiveFailures = 0`, increment `SuccessStreak`, clear `SmallestFailingChunk = 0`.
2. Ratchet up `MaxChunkSize = min(max(current, chunkSize), MaxChunkSizeLimit)` (no cap when the limit is blank, 0 or negative).
3. Increase safety by `+SAFETY_STEP` (capped at 0.98).
4. Per dimension:
   - If the current learned value is unknown (sentinel `0`) → **cold start**: set it directly to the observed value.
   - Else, compute the variation relative to current:
     - If the relative variation is above `VariationResetThreshold__c` **and** the absolute chunk-total deviation is above the dimension's noise floor (`LimitsUsage.noiseFloor(dimension)`, carried as `ConsumptionModel.noiseFloor` and evaluated by `ConsumptionModel.isSignificantVariation`: 5 ms CPU, 4,096 B heap, 5 ms callout time, 1 for counters) → it is **not** assimilated. For the per-item value the deviation is `|newPerItem − currentPerItem| × (chunkSize − 1)`; `ConsecutiveVariationCount__c` increments. A full model reset fires only when the counter reaches `VariationResetCount__c` (default `3`). Any normal (within-threshold) observation resets the counter to `0`, so transient noise no longer wipes the model.
     - Otherwise (within threshold), **assimilate** depending on the post-failure cooldown window:
       - If `SuccessStreak__c < KillCooldownCount__c` → **cooldown active**: `Math.max(current, observed)` — keeps the just-inflated post-kill ceiling sticky so a single recovery chunk cannot blend it back down; this defeats the pre-remediation scenario where EWMA eroded kill penalties after 2–3 observations and re-invited the same kill.
       - Else → **EWMA blend**: `newValue = α·observed + (1−α)·current`, where α = `LearningRate__c` (default `0.30`). Smoothly absorbs small variations instead of permanently latching outliers like the old pure `max()` approach did.
   - For `chunkSize == 1`, the routing lands on `base`; for `chunkSize > 1`, on `perItem` (computed as `(observed − base) / (chunkSize − 1)`).

### On Failure

1. Increment `ConsecutiveFailures`, reset `SuccessStreak = 0`.
2. Record `SmallestFailingChunk = min(current, chunkSize)`.
3. Decrease safety by `-SAFETY_STEP`.
4. If safety drops below `MIN_SAFETY (0.5)` → **full model reset**.

### On Kill (governor limit crash, no consumed limits available)

Three paths, first match wins:
- **Floor kill**: one-item chunk and, as selected before this kill, `SmallestFailingChunk__c` 1 or 2 or `MaxChunkSize__c < 1` → full reset plus `KillBackoffUntil__c = kill end time + KILL_BACKOFF_MINUTES (5)`.
- **Reset**: If `ConsecutiveFailures >= MaxExecutionAttempt` → wipe all model fields to unknown sentinels (including `ConsecutiveVariationCount__c = 0`).
- **Inflate**: For each dimension, lower safety by `SAFETY_STEP` AND multiply `base` and `perItem` by `KILL_PENALTY (1.1)`. If safety would drop below 0.5 → reset instead.

The other resets leave a running backoff untouched; the operator Reset clears it.

### State Transition Summary

```
SUCCESS → safety↑, base/perItem EWMA-blended toward observation,
          MaxChunkSize ratcheted up
          observations outside VariationResetThreshold increment a counter;
          reset only after VariationResetCount consecutive hits

FAILURE → safety↓, SmallestFailingChunk updated
          reset if safety < 0.5

KILL    → safety↓, base×1.1, perItem×1.1
          full reset if consecutive failures exceed max attempts
          full reset if safety < 0.5
```

Throughput impact: [docs/THROUGHPUT.md](docs/THROUGHPUT.md#warm-up-from-cold-defaults)

---

## Governor Limit Tracking

`LimitsUsage` is the central data structure — a `Map<String, Integer>` with typed property accessors and a `dimensions()` static method returning the canonical ordered list.

Three distinct usages:

| Context | Each dimension contains | Source |
|---|---|---|
| Available limits | `Limits.getLimitX() - Limits.getX()` (with 3% buffer on CPU/heap) | `LimitService.getAvailableLimits()` |
| Start/stop delta | `consumed_at_stop - consumed_at_start` | `LimitService.stopSnapshot()` |
| Stored model | Learned base/perItem/safety decimal values | `JobDescription__c` fields |

The dual-access design (named properties + string key via `get(dimension)`) lets algorithms iterate all dimensions generically without switch statements:
```apex
for (ConsumptionModel model : ConsumptionModel.asList()) {
    Integer consumed = limitsUsage.get(model.dimension);
    // ... generic processing
}
```

---

## Malformed Argument Handling

`JobRequest__c.Argument__c` is user-supplied JSON. A single malformed value must not fail the entire chunk or unjustly penalize the consumption model — the fault belongs to the row, not the processor.

### Parser

`JobRequestArgumentParser.parse(jobRequests)` returns a `ParseResult`:

```apex
public class ParseResult {
  public List<Object> validArguments;        // parsed values for processor
  public Map<Id, String> malformedErrors;    // jobRequestId → parser error message
}
```

Each request is tried independently in a `try/catch` around `JSON.deserializeUntyped`; any exception (`JSONException` or otherwise) is captured and the request routed to `malformedErrors`. Blank `Argument__c` is valid-as-null (preserves the pre-existing convention).

### Executor short-circuit

`JobExecutable.executeChunk()`:

1. Calls the parser.
2. If **every** request is malformed (`validArguments.isEmpty() && !malformedErrors.isEmpty()`) → builds an `ApexJobResult(MALFORMED_ARGUMENT)` without calling the processor. Also attaches `malformedRequestErrors = parseResult.malformedErrors` to the result.
3. Otherwise → calls the processor with only the valid arguments. Processor-thrown exceptions still convert to `FAILURE` as before. Malformed-request errors are still attached to the result for downstream staging.

### Per-request staging

`JobExecuted.stageJobRequestExecution(jobRequest)` branches before the usual retry/success logic:

- If `jobRequest.Id` appears in `malformedRequestErrors` → `Status__c = MALFORMED_ARGUMENT`, `LastExecutionMessage__c = <parser error>`, `NextExecutionDateTime__c = null`, `AttemptNumber__c++`. **Terminal — no retry.** Timing metrics are skipped because the processor never touched this request.
- Otherwise → the existing state machine runs (`calculateTimingMetrics`, `determineNextStatus`).

### Consumption-learning skip

`JobExecuted.stageJobDescriptionExecution()` still runs `updateRateLimitCounter()` (a malformed-spam flood is bounded by the rate limit (≤ N items in any 60 s) like any other burst). But when the chunk-level status is `MALFORMED_ARGUMENT`, the method **returns before invoking the `ConsumptionLearner`** — no processor ran, so the observed limits don't describe meaningful work and shouldn't be blended into `base`/`perItem`.

---

## Monitoring UI

### Component Architecture

```
┌─ Async_Job_Monitor (Lightning App) ──────────────────────────────┐
│  ┌─ Job_Monitor_Console (FlexiPage) ───────────────────────────┐ │
│  │  ┌─ jobMonitorConsole (LWC container) ────────────────────┐ │ │
│  │  │  ┌─ engineControls ──┐  ┌─ statusByProcessorTable ──┐ │ │ │
│  │  │  │  Toggle ON/OFF    │  │  Aggregate by processor    │ │ │ │
│  │  │  │  Watcher status   │  │  Status, count, metrics    │ │ │ │
│  │  │  │  Executor count   │  │  5s polling                │ │ │ │
│  │  │  │  Restart button   │  └────────────────────────────┘ │ │ │
│  │  │  │  5s polling       │                                  │ │ │
│  │  │  └──────────────────-┘                                  │ │ │
│  │  │  ┌─ requestTable (full width) ────────────────────────┐ │ │ │
│  │  │  │  Paginated job request list, infinite scroll       │ │ │ │
│  │  │  │  Status color-coding, timing metrics               │ │ │ │
│  │  │  │  2s polling with diff-and-replace                  │ │ │ │
│  │  │  └────────────────────────────────────────────────────┘ │ │ │
│  │  └────────────────────────────────────────────────────────┘ │ │
│  └─────────────────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────────────────┘
```

**`engineControls`** — Polls every 5 s with one `getEngineStatus()` call (enabled flag, executor count, watcher status); each tick skips its Apex call while the host is hidden (Lightning's page cache keeps the console connected but not rendered after in-app navigation) and polling resumes on the first tick after it is visible again; `disconnectedCallback` clears the timer when the component is removed, and the timer is re-armed after each tick, so a failed call is logged and does not stop polling. Provides pause/resume/restart/stop actions (Stop's toast shows how many executors were aborted and how many are still finishing) gated by `Manage_Async_Job_Engine` custom permission (client-side check + server-side `assertPerm()`).

**`statusByProcessorTable`** — Polls every 5 s: `getStatusByProcessor()` returns count-only groups (`GROUP BY Status__c, JobDescription__c`), then `getJobDescriptionInfos(ids)` supplies the processor name, the statistics (`MaxChunkSize__c`, `SmallestFailingChunk__c`, `SuccessStreak__c`, `ConsecutiveFailures__c`, `LastExecutionDateTime__c`) and the rate-limit fields, merged per processor. Each tick skips its Apex calls while the host is hidden (Lightning's page cache keeps the console connected but not rendered after in-app navigation); `disconnectedCallback` clears the timer when the component is removed, and the timer is re-armed after each tick, so a failed call does not stop polling.

**`requestTable`** — Polls at 2s: each tick skips its Apex call while the host is hidden (Lightning's page cache keeps the console connected but not rendered after in-app navigation); `disconnectedCallback` clears the timer when the component is removed, and the timer is re-armed after each tick, so a failed call does not stop polling. Paginated with infinite scroll (page size 50). Diff-and-replace strategy: only refreshes the first page and compares IDs before triggering a full update. Row styling encodes status (red=FAILURE, darker red=KILLED, green=SUCCESS, striped=not candidate).

**`jobDescriptionResetConsumption`** — Headless LWC quick action on `JobDescription__c` record pages. Delegates to `JobDescriptionActionsController.resetConsumptionModel()`.

### Apex Controller

`JobMonitorController` (`with sharing`) provides all backend methods. Read methods respect sharing; mutation methods (`pauseEngine`, `resumeEngine`, `restartEngine`, `stopEngine`) additionally require the `Manage_Async_Job_Engine` custom permission, enforced via `FeatureManagement.checkPermission`. `pauseEngine` and `resumeEngine` write only `Enabled__c` on the org default row, so the other fields, the engine-managed lease included, are left as stored. `stopEngine` asserts the permission through `pauseEngine` (the same `Enabled__c` write), then aborts the Queued, Preparing and Holding executors of `AsyncApexJobExecutor` through a `without sharing` inner class, because `System.abortJob` otherwise needs Modify All Data. It leaves a Processing executor to finish (an abort would not stop it and would hide it from every running check) and leaves the lease. It returns `EngineStopResult { abortedCount, runningCount }`.

`getEngineStatus()` returns `EngineStatus { enabled, executorCount, watcherScheduled }` in one round trip. `getStatusByProcessor()` counts rows per group only (one query row per group); per-processor statistics come from `getJobDescriptionInfos()`.

---

## Operator Scripts

Anonymous-Apex scripts under `scripts/apex/` (outside every `sfdx-project.json` packageDirectory — never deployed to orgs):

| Script | Purpose | Run |
|---|---|---|
| `scripts/apex/restart-watcher.apex` | Aborts every existing `Async Job Watcher` cron trigger and calls `ApexJobWatcher.schedule()` to re-register the 12 slots. Use when the scheduler drifts or after renaming classes involved. | `sf apex run -f scripts/apex/restart-watcher.apex -o <org-alias>` |

---

## Security Model

### Custom Permissions

| Permission | Purpose |
|---|---|
| `Manage_Async_Job_Engine` | Controls pause/resume/restart actions. Enforced client-side (LWC) and server-side (`assertPerm`). |
| `Bypass_JobRequest_Trigger` | Suppresses auto-enqueue on `JobRequest__c` insert. For bulk data loads. |

### Permission Set: AdminAsyncJob

Full CRUD + ModifyAll + ViewAll on `JobDescription__c` and `JobRequest__c`. Read/write on all custom fields. Includes `Manage_Async_Job_Engine`. Grants the `Job_Monitor_Console` tab (Visible).

### Sharing Model

- All adapters: `without sharing` — engine runs in system context, not user context.
- `JobMonitorController`: `with sharing` — monitoring respects user access.
- Every SOQL query and DML statement in the package states its mode, `WITH SYSTEM_MODE` / `as system`, because API 67+ defaults to user mode. The one exception is `JobDescriptionActionsController`'s `WITH USER_MODE` read.
- `JobDescriptionActionsController`: `with sharing` + `WITH USER_MODE` (the user's object and field access are the action's gate).
- Anonymous scripts under `scripts/` and `apex-job/test/functional/script` run in user mode because anonymous Apex refuses system mode.

---

## Extensibility

### Adding a New Job Processor

Implement the `ApexJob` interface:

```apex
public class MyProcessor implements ApexJob {
    public ApexJobResult execute(ApexJobContext context) {
        // Process context.getArguments()
        return new ApexJobResult(ApexJobStatus.SUCCESS);
    }
}
```

Create a `JobDescription__c` record with `ProcessorName__c = 'MyProcessor'`. Create `JobRequest__c` records to enqueue work.

### Adding a New Governor Limit Dimension

1. Add a constant to `LimitsUsage.ALL_DIMENSIONS` and a property.
2. Add three fields to `JobDescription__c` following the naming convention: `{Dimension}BaseConsumption__c`, `{Dimension}PerItemConsumption__c`, `{Dimension}Safety__c`.
3. Add the `Limits.get*()` calls to `LimitServiceImpl`.
4. Add the WHERE clause to `JobSelectorImpl`.
5. If the dimension is measured in time or bytes rather than counted, add its noise floor to `LimitsUsage.NOISE_FLOOR_BY_DIMENSION`, next to the dimension; counters default to 1.

Zero changes needed in `AdaptiveChunkCalculator`, `AdaptiveConsumptionLearner`, or `ConsumptionModel` — they iterate `LimitsUsage.dimensions()` dynamically.

---

## Key Design Decisions

### Self-Finalizer Pattern

`AsyncApexJobExecutor` implements both `Queueable` and `Finalizer`. Salesforce preserves the entire object heap across this boundary, allowing instance state (`lastExecutableJob`, `jobExecutionResults`) to flow without external storage. This eliminates the need for a staging object or platform cache.

### allOrNone: false in the Finalizer

The Finalizer is the last opportunity to persist results. Using `allOrNone: false` ensures partial success — one bad record does not block persisting all other results. The rows written are fresh rows holding only engine-owned fields (see Engine write-back), never the selector's copy of a description.

### Two-Transaction Architecture

The Queueable runs user code; the Finalizer persists results and re-enqueues. This separation is necessary because DML after a callout-containing transaction can fail, and governor limits reset between phases.

### One Chunk per Description per Transaction

A description gets at most one chunk of at most 50 requests per transaction. `JobRepositoryImpl.extractDescriptionIds` feeds the descriptions already executed into `JobSelectorImpl`, which excludes them (`JobDescription__c NOT IN :jobDescriptionIdsToExclude`) and caps rows at `ApexJobConstant.DEFAULT_MAX_CHUNK_SIZE`.

Throughput per per-item run time, measured and modelled: [docs/THROUGHPUT.md](docs/THROUGHPUT.md).

**Why it stays:**

- The rate log (`RateLog__c`) is written only in the finalizer (`JobExecuted.updateRateLimitCounter`) and read by `AdaptiveChunkCalculator.remainingRateBudget`, so several chunks in one transaction would read a stale counter.
- The consumption learner runs in the finalizer, so later chunks would size against an un-updated model.
- Every eligible description gets a turn.
- A failing finalizer would lose up to about 5,000 recordings instead of 50.
- Executed requests stay on the heap until the finalizer.

### Bootstrap Single-Item Probe

When `MaxChunkSize__c == -1`, the system runs exactly 1 item. This establishes the `base` measurement. Only after `chunkSize > 1` runs does `perItem` get learned. This cold-start strategy ensures the system never over-commits on an unknown workload.

### Safety Factor as a Learned Throttle

The safety coefficient is not static — it is actively tuned. Success streaks push it toward 0.98 (using nearly all capacity). Failures push it toward 0.5. A KILL event penalizes both consumption estimates (×1.1) and safety (−5%), making the system very conservative after crashes.

### SmallestFailingChunk as a Hard Ceiling

Once any chunk of size N fails, `SmallestFailingChunk = N` and the calculator enforces `chunk ≤ N - 1`. This prevents retrying a chunk size that has already proven too large, independent of the safety factor math. Resets to 0 on success.

### Variation Reset Threshold with N-of-N Counter

If an observation diverges from the learned model by more than `VariationResetThreshold__c` (default 30%) **and** the absolute deviation of the chunk total exceeds the dimension's noise floor, the sample is **not** blended in — instead `ConsecutiveVariationCount__c` increments. The model is reset only once the counter reaches `VariationResetCount__c` (default 3). A single outlier (cold cache, one-off cascade) is tolerated and can no longer wipe the model; sustained workload drift still triggers a reset and re-enables the bootstrap probe. Any within-threshold observation clears the counter. The noise-floor conjunction exists because readings at the measurement floor of cheap jobs (e.g. 1 ms of CPU over a 50-item chunk) can swing by 100 % relative while carrying no real information, so they no longer count as variation.

### Post-Kill `Math.max` Cooldown

EWMA is symmetric — within-threshold observations blend both up and down. After a `KILL`, `inflateConsumptionModel` multiplies `base` and `perItem` by `KILL_PENALTY = 1.1`. Without a safeguard, the next successful chunk (which typically consumes less than the inflated value) would blend the inflation 30 % of the way back down and re-enable aggressive chunk sizes — exactly the regression the 2026-04-20 Scenario A run surfaced (three clustered kills early, then a nine-item kill mid-run).

The cooldown: while `SuccessStreak__c < KillCooldownCount__c` (default `3`), the within-threshold assimilation uses `Math.max(current, observed)` instead of EWMA blending. The kill penalty sticks for `N` successful chunks, proving the smaller chunk size is actually safe, before the model is allowed to relax. On the `N`-th success, the streak ≥ `N` and EWMA resumes.

The cooldown reuses the existing `SuccessStreak__c` field — no new state. Side effects: the same window also follows any non-kill `FAILURE` (which also resets `SuccessStreak__c = 0`), making learning slightly more conservative post-failure — a deliberate feature. A brand-new `JobDescription__c` at cold start also spends its first `N` successes in Math.max semantics, naturally matching the conservative bootstrap posture; the `currentBase == 0` branch still short-circuits to a direct assignment on observation #1.

### Static Singleton DI

All factory instances are static — one per Apex transaction. This is essential because `LimitServiceImpl.totalCalloutTimeConsumedInMs` is a static accumulator that must be shared across all snapshot cycles. The trade-off: tests must use constructor injection to avoid cross-test pollution.

### DuplicateSignature on Enqueue

The signature is the only atomic check between concurrent transactions, so it stays where a hold cannot strand work: the delay-0 paths (wake-up, monitor restart, continuation). It does not stop a second executor running chunks while a Finalizer is pending: the executor lease does (see Executor lease).

The abort hold: an aborted delayed job keeps its signature until its enqueue time plus its delay, and no API reads or releases it. An aborted delay-0 job holds nothing. A dedup key that outlives cancellation is not a liveness signal, so the Watcher and the idle continuation, the two paths a held idle-delay signature would leave dead, gate on `isAlive` and enqueue unsigned.

| Situation | Guard |
|---|---|
| Idle chain: executor queued for the idle delay, Watcher tick | `isAlive(null)` sees it and the Watcher does nothing; after an abort it is not alive and the Watcher restarts the chain |
| Busy chain: delay-0 continuation queued, wake-up or restart before it starts | signature on delay 0 refuses; an aborted delay-0 job holds nothing |
| Two inserts in two concurrent transactions, nothing running | both pass `isRunning`; the delay-0 signature keeps one |
| Two idle chains: one chain's Finalizer decides while the other's executor is queued | `isAlive` sees the other executor and the chain defers, whatever the delays |
| A yielder's idle Finalizer while the busy chain's continuation is queued | `isAlive` sees the continuation and the yielder defers |
| Wake-up or Restart while an idle chain's executor is queued (`isRunning` ignores Queued) | unchanged on the way in; merged at the first idle Finalizer, as above |

Accepted residuals:
- Two idle chains from a same-instant race: the Watcher and an idle Finalizer, or two idle Finalizers, read "nothing alive" before either enqueue commits. Each extra chain costs one no-op executor per idle delay. They merge at the first idle Finalizer that sees the other chain's executor alive, and at the latest at the next busy phase; there is no fixed time bound.
- An idle chain waiting on an older, longer delay: an executor queued with a longer delay (outside business hours, up to 10 minutes) is still queued when the delay becomes shorter, so the idle Finalizer defers to it for one cycle. Inserts still wake the engine at once.

### Callout Guard in Selector

If DML has occurred in the current transaction, the selector sets `maxCallout = 0`, excluding all callout-making jobs. This enforces Salesforce's "Uncommitted Work Pending" constraint at the query level rather than at runtime.

### Trigger-Based Auto-Wake

The `JobRequestAfterInsert` trigger immediately enqueues the executor when new requests are inserted, providing low-latency job pickup. The `Bypass_JobRequest_Trigger` custom permission suppresses this during bulk data operations.

---

## Directory Structure

```
apex-job/
├── src/
│   ├── admin/
│   │   ├── customPermissions/
│   │   │   ├── Bypass_JobRequest_Trigger.customPermission-meta.xml
│   │   │   └── Manage_Async_Job_Engine.customPermission-meta.xml
│   │   └── permissionsets/
│   │       └── AdminAsyncJob.permissionset-meta.xml
│   ├── engine/
│   │   ├── adapter/
│   │   │   └── classes/       (JobSelectorImpl, JobRepositoryImpl, ApexJobWatcher, ...)
│   │   ├── application/
│   │   │   └── classes/       (ApexJobManager, AsyncApexJobExecutor)
│   │   ├── domain/
│   │   │   ├── classes/       (ApexJob, JobCandidate, JobExecutable, JobExecuted, ...)
│   │   │   │   ├── chunk-calculation/     (AdaptiveChunkCalculator)
│   │   │   │   └── consumption-learning/  (AdaptiveConsumptionLearner, KillRule)
│   │   │   ├── customindex/   (JobRequest__c.NextExecutionDateTime__c)
│   │   │   ├── lwc/           (jobDescriptionResetConsumption)
│   │   │   ├── objects/       (JobDescription__c, JobRequest__c, ApexJobConfig__c)
│   │   │   ├── triggers/      (JobRequestAfterInsert)
│   │   │   ├── layouts/
│   │   │   └── quickActions/  (JobDescription__c.Reset)
│   │   └── service/
│   │       └── classes/       (ApexJobFactory, LimitService, ApexJobTransactionContext, ...)
│   └── monitor/
│       ├── applications/      (Async_Job_Monitor)
│       ├── classes/adapter/   (JobMonitorController)
│       ├── flexipages/        (Job_Monitor_Console)
│       ├── lwc/               (jobMonitorConsole, engineControls, statusByProcessorTable, requestTable)
│       └── tabs/              (Job_Monitor_Console)
└── test/
    ├── unit/                  (18 test classes + helpers)
    ├── integration/           (5 test classes)
    └── functional/            (6 test classes + test data)
```
