<div align="center">
  	<h1>Async Processor</h1>
  	<p>Performant job selection and execution utilities for Apex with governor limit safety.</p>
 </div>
 
 Build job processors that respect limits. The engine selects eligible jobs, sizes chunks, and runs them in Queueable. It learns after each run.

 - [Why](#why)
   - [The four walls you hit](#the-four-walls-you-hit)
   - [How Async Processor stays under every limit](#how-async-processor-stays-under-every-limit)
 - [Install](#install)
 - [Quick start](#quick-start)
 - [Developer API: Request and Job](#developer-api-request-and-job)
 - [Implementing ApexJob](#implementing-apexjob)
 - [Exploitation and monitoring](#exploitation-and-monitoring)
 - [Monitoring console](#monitoring-console)
 - [Configuration](#configuration)
 - [Queueable runtime](#queueable-runtime)
 - [Algorithms](#algorithms)
   - [Learning](#learning)
   - [Chunking](#chunking)
   - [Selector (Jar of Rocks)](#selector-jar-of-rocks)
 - [Architecture](#architecture)

## Why

Queueable looks free. It isn't. The platform meters async at four levels you can't see from Apex, and the obvious design — _one `System.enqueueJob` per record_ — trips every one of them. Salesforce says it plainly in its own [Asynchronous Processing decision guide][async]: async patterns have **"no SLA"**, are **"subject to multiple governor mechanisms,"** and **"can cause processing delays due to the finite nature of the resources allocated to asynchronous infrastructure."** The platform **"doesn't scale infinitely."**

Async Processor inverts the pattern: **one self-chaining executor drains a backlog you own, sizing each chunk to the limits it has measured.** One slot, never a swarm.

- Simple. Extensible.
- Governor-limit safe by design.
- Testable via dependency injection.
- Hexagonal architecture.

### The four walls you hit

A single routine bulk operation can hit all four — and none of them is visible from Apex until you're already over.

**1 · The 24-hour async ceiling.** Batch + `@future` + Queueable + Scheduled all draw from **one budget — 250,000 executions or `user licenses × 200` per rolling 24 h, whichever is greater** ([limits][gov]). One Queueable per record lets a single bulk job spend six figures of that budget in minutes. When it trips, _every_ async feature in the org starts throwing `AsyncApexExecutions Limit exceeded` — and you usually learn about it hours later, from a [proactive alert][alert], org-wide.

**2 · A finite pool of worker threads — with no dial to turn.** Async handlers run on **"a finite number of worker threads on each application server,"** and the **"fair usage algorithm controls the number of threads that an org has available for each message type"** ([guide][async]) — a small per-org share, with no setting to raise it. Fan out chained Queueables and you saturate _your own_ share. No exception is thrown; jobs simply sit `Queued`. `AsyncApexJob` shows you rows, never a reason.

**3 · Queue-depth caps.** You can enqueue at most **50 Queueables per transaction**, chain only **1** from inside a running job, and the **Apex Flex Queue holds 100** jobs before it rejects new ones ([flex queue][flex]). A burst overflows it instantly: `You've exceeded the limit of 100 jobs in the flex queue`.

**4 · Flow control & fair usage — the silent one.** Before adding work to a message type's queue, the platform **checks the first several thousand entries; if most belong to your org and you already hold worker threads, your new entries are moved to the back of the queue — a process it calls _re-enqueuing_** ([fundamentals][fund]). Keep flooding and the fair-usage algorithm **cuts the threads allocated to your org** ([guide][async]). The blast radius isn't local — your runaway Queueable delays _unrelated_ async: Bulk API loads, Platform Event delivery, integration callbacks, nightly batch. The symptom (integrations gone slow) sits nowhere near the cause (a fire-and-forget Queueable someone shipped last week). Almost nobody connects the two.

None of it is observable from the platform — `AsyncApexJob` reports _status_, never _consumption_. You hit the wall before you knew it was there.

```text
NAIVE — one Queueable per record
────────────────────────────────────────────────────────────────────
  bulk load 10k rows
        │  System.enqueueJob × 10,000   (burst)
        ▼
  ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓  platform queue ──▶ overflow at 100 holding
        │                                  flow control ──▶ shoved to back
        ▼                                  fair usage   ──▶ your threads cut
  ┌──────────────────────────────┐    24h cap ──▶ 250k executions drained
  │ your fair share of threads    │
  │ ░░░░░░░  SATURATED  ░░░░░░░░  │ ──▶ Platform Events   delayed
  └──────────────────────────────┘ ──▶ Bulk API async    delayed
                                     ──▶ @future / batch   starved

ASYNC PROCESSOR — one executor treats them all
────────────────────────────────────────────────────────────────────
  JobRequest__c backlog  (your table, priority-ordered)
        │
        ▼  System.enqueueJob × 1
  ┌──────────────────────────────┐  ◀─┐
  │ AsyncApexJobExecutor          │   │ re-enqueue (self-chain)
  │ select ▸ size chunk ▸ execute │   │
  │ ▸ record ▸ repeat             │ ──┘
  └──────────────────────────────┘
        │  idle? back off 1–10 min  (off-hours aware)
        ▼
  ┌──────────────────────────────┐
  │ your fair share of threads    │
  │ ▏ one steady slot ▏           │ ──▶ Platform Events   clear
  └──────────────────────────────┘ ──▶ Bulk API async    clear
                                     ──▶ @future / batch   clear
  Watcher ── every 5 min ── restarts the chain only if it dies
```

### How Async Processor stays under every limit

| Wall | How fast you hit it | What Async Processor does |
|---|---|---|
| **250k execs / 24 h** | One bulk job, one Queueable per record | Runs **many requests per execution** via learned chunking; **idle back-off** + a 5-min watchdog instead of busy-spin keep the execution count near-flat — [`AsyncApexJobExecutor`][f1], [`ApexJobConfigServiceImpl`][f5] |
| **Finite per-org threads** | A swarm of chained Queueables | **Exactly one executor at a time** — a duplicate signature on delay-0 enqueues, an alive check on the Watcher and the idle continuation, and the running-executor guard — so you never hold more than one scarce slot — [`JobExecutorQueueableSpawner`][f2], [`JobExecutorServiceImpl`][f3] |
| **Flex / queue depth 100** | A burst of enqueues | The backlog lives in **your `JobRequest__c` table**, drained in priority order by one queueable — the platform queue never sees the burst — [`JobSelectorImpl`][f4] |
| **Flow control / fair usage** | Flooding any message type | One entry in the queue at a time never trips the "first several thousand entries" re-enqueuing check — **the async lane stays clear for your integrations** |

Throughput: about 1,906 trivial items per minute on one description, 477 at 100 ms per item, warm-up included; see [docs/THROUGHPUT.md](docs/THROUGHPUT.md).

Same backlog, drained by one disciplined executor instead of a swarm — plus a learned, per-processor consumption model and a [monitoring console](#monitoring-console) so you can finally _see_ what each job costs.

[gov]: https://developer.salesforce.com/docs/atlas.en-us.apexcode.meta/apexcode/apex_gov_limits.htm
[async]: https://architect.salesforce.com/decision-guides/async-processing
[fund]: https://architect.salesforce.com/docs/architect/fundamentals/guide/async-fundamentals
[flex]: https://developer.salesforce.com/docs/atlas.en-us.apexcode.meta/apexcode/apex_flex_queue.htm
[alert]: https://help.salesforce.com/s/articleView?id=000382490&type=1
[f1]: apex-job/src/engine/application/AsyncApexJobExecutor.cls
[f2]: apex-job/src/engine/adapter/JobExecutorQueueableSpawner.cls
[f3]: apex-job/src/engine/service/JobExecutorServiceImpl.cls
[f4]: apex-job/src/engine/adapter/JobSelectorImpl.cls
[f5]: apex-job/src/engine/adapter/ApexJobConfigServiceImpl.cls

 ## Install

 Requires Node.js 22.22.1+, npm 9+, Salesforce CLI.

 ```bash
 npm install
 sf org create scratch -f config/project-scratch-def.json -a dev -d 1
 npm run build
 ```

 ## Quick start

 1) Implement your processor ([ApexJob](apex-job/src/engine/domain/classes/ApexJob.cls)).

 ```apex
 public with sharing class DataCleanupExecutor implements ApexJob {
   public ApexJobResult execute(ApexJobContext ctx) {
     // Use ctx.arguments
     return new ApexJobResult(ApexJobStatus.SUCCESS);
   }
 }
 ```

 2) Define a Job Description.

 ```apex
 Id jobDescriptionId = ApexJobManager.define()
   .processor('DataCleanupExecutor')
   .priority(100)
   .minInterval(10)
   .maxAttempts(-1) // unlimited retries
   .allowedOn(new List<String>{ '2','3','4','5','6' }) // Mon..Fri (2..6)
   .allowedBetween(Time.newInstance(9,0,0,0), Time.newInstance(17,0,0,0))
   .save().Id;
 ```

 3) Create Job Requests.

 ```apex
 ApexJobManager.request()
   .forDescription(jobDescriptionId)
   .payload(new Map<String,Object>{ 'startDate' => '2025-01-01' })
   .scheduleAt(Datetime.now())
   .save();

 ApexJobManager.request()
   .forProcessor('DataCleanupExecutor')
   .payloadJson('{"foo":"bar"}')
   .save();
 ```

 4) Start the engine (once per org).

 ```apex
 ApexJobWatcher.schedule();
 ```

 ## Developer API: Request and Job

 File: [ApexJobManager](apex-job/src/engine/application/ApexJobManager.cls)

 - Job Description builder: `define()` → chain `processor(String)`, `priority(Integer)`, `minInterval(Integer)`, `maxAttempts(Integer)`, `recurrent()`, `allowedOn(List<String>)`, `allowedBetween(Time, Time)`, then `save()`.
 - Manage descriptions: `enableJobDescription(Id|String)`, `disableJobDescription(Id|String)`, `resetConsumptionModel(String processorName)`.
   - A Reset made while a chunk of the description runs wins: that chunk's learning is discarded; its outcome and rate-log entry are kept.
   - An edit of a field the engine does not learn (priority, rate limit, enable flag) during a run is kept and does not discard that chunk's learning.
 - Job Request builder: `request()` → chain `forDescription(Id)` or `forProcessor(String)`, `payload(Object)` or `payloadJson(String)`, `scheduleAt(Datetime)`, then `save()`. Without `scheduleAt`, the request is due as soon as it is inserted (`NextExecutionDateTime__c` defaults to `NOW()`). A request runs when `NextExecutionDateTime__c <= now`; a `null` date (explicit on insert, or left by an update) means not scheduled, so a manual re-queue must set a date.
 - Manage requests: `enableJobRequest(Id)`, `disableJobRequest(Id)`.

 Your Apex processor implements [ApexJob](apex-job/src/engine/domain/classes/ApexJob.cls) and returns [ApexJobResult](apex-job/src/engine/domain/classes/ApexJobResult.cls). Context arrives in `ApexJobContext.arguments`.

 ## Implementing ApexJob

 Contract (file: [ApexJob](apex-job/src/engine/domain/classes/ApexJob.cls)):

 ```apex
 public interface ApexJob {
   ApexJobResult execute(ApexJobContext apexJobContext);
 }
 ```

 - Input: `ApexJobContext.arguments` is a `List<Object>`. One entry per `JobRequest__c` in the chunk.
 - Output: return one `ApexJobResult` for the whole chunk.

 Input patterns
  
 - Primitive payload (see [ApexJobFunctionalBaseTest](apex-job/test/functional/classes/ApexJobFunctionalBaseTest.cls)):

 ```apex
 public ApexJobResult execute(final ApexJobContext ctx) {
   final List<Datetime> when = new List<Datetime>();
   for (final Object raw : ctx.arguments) {
     final String json = '' + raw;
     when.add((Datetime) JSON.deserialize(json, Datetime.class));
   }
   return new ApexJobResult(ApexJobStatus.SUCCESS);
 }
 ```

 - Typed DTO (recommended):

 ```apex
 public class JobArgs { public String recordId; public Integer batchSize; }

 public ApexJobResult execute(final ApexJobContext ctx) {
   try {
     for (final Object raw : ctx.arguments) {
       final String json = JSON.serialize(raw); // Or `'' + raw;` if you are sure the toString() method is not overriden  
       final JobArgs args = (JobArgs) JSON.deserialize(json, JobArgs.class);
       // use args.recordId, args.batchSize
     }
     return new ApexJobResult(ApexJobStatus.SUCCESS);
   } catch (final Exception e) {
     return new ApexJobResult(e);
   }
 }
 ```

 - Dynamic map:

 ```apex
 public ApexJobResult execute(final ApexJobContext ctx) {
   for (final Object raw : ctx.arguments) {
     final Map<String, Object> args = (Map<String, Object>) raw;
     final String recordId = (String) args.get('recordId');
     final Integer batchSize = (Integer) args.get('batchSize');
   }
   return new ApexJobResult(ApexJobStatus.SUCCESS);
 }
 ```

 Notes
 - Payload is set via `ApexJobManager.request().payload(...)` or `.payloadJson(...)`.
 - At runtime, `JobRequestArgumentParser` deserializes each `JobRequest__c.Argument__c` into `ApexJobContext.arguments` before your processor runs.
 - A chunk may contain several arguments. Make your work idempotent.
- Delivery is at-least-once: when the Queueable dies with an unhandled exception the platform rolls back the DML of every chunk it ran, but callouts and publish-immediately platform events already happened and repeat when the chunk runs again.
- To see what a rolled-back chunk did: the request's `LastExecutionMessage__c` holds the rollback trace (failed `AsyncApexJob` id, exception, callouts made, immediate events published), `JobIds__c` keeps the failed `AsyncApexJob` id among the last 20, and the engine logger error line `AsyncJob: chunk rolled back <description> (<request ids>): <trace>` is the durable record, since a later successful retry deletes the request.

Malformed arguments
 - If `Argument__c` cannot be parsed by `JSON.deserializeUntyped`, the request is marked `Status__c = MALFORMED_ARGUMENT` and is **not** retried (the data is user-supplied and won't fix itself).
 - Other valid requests in the same chunk run normally; your processor receives only the valid arguments.
 - If *every* request in a chunk is malformed, the processor is **not called** and the consumption learner is skipped (no unjust penalty on the model).

 Returning results
  
 - Success:

 ```apex
 return new ApexJobResult(ApexJobStatus.SUCCESS);
 ```

 - Business failure without exception:

 ```apex
 return new ApexJobResult(
   ApexJobStatus.FAILURE,
   new ApexJobResult.ApexJobError('Validation failed', null)
 );
 ```

 - Unexpected exception:

 ```apex
 try { /* work */ }
 catch (final Exception e) { return new ApexJobResult(e); }
 ```

 Kill handling (hard transaction aborts)
 - You never return `KILLED` yourself.
 - The Queueable finalizer detects unhandled kills and appends a synthetic result with status `KILLED` (file: [AsyncApexJobExecutor](apex-job/src/engine/application/AsyncApexJobExecutor.cls)).
 - On a kill the platform rolls back every chunk of that Queueable. The charged chunk (the one in flight, else the last completed one) is recorded `KILLED`; every other completed chunk runs again with its status and attempt number unchanged, while its description still learns from the measured run and logs its items in the description's rate window (`MaxExecutionsPerMinute__c`). The engine re-enqueues promptly.
 - The learner then adapts (penalizes consumption and/or resets) so next chunks run smaller and safer (files: `JobExecuted.stageJobDescriptionExecution()`, `AdaptiveConsumptionLearner`).
 - Known limit: a job that exceeds a governor limit even at one item is killed again. Once its own failures have capped it at one item (or it was killed running alone with an unknown model), the engine resets its model and does not select the description for `KILL_BACKOFF_MINUTES` (5) minutes (`JobDescription__c.KillBackoffUntil__c`), so the other descriptions keep running; each period costs one failed Queueable. With `MaxExecutionAttempt__c = -1` this repeats forever: give such jobs a finite value so their requests end `ABORTED`. Reset clears the backoff.

 ## Exploitation

File: [ApexJobWatcher](apex-job/src/engine/adapter/ApexJobWatcher.cls)

- `ApexJobWatcher.schedule()` registers 12 Scheduled Apex jobs (every 5 minutes). Idempotent.
- Each tick checks config. If enabled, it enqueues `AsyncApexJobExecutor` with a computed delay.
- Monitor via `AsyncApexJob`, `JobRequest__c` fields (`Status__c`, `LastExecutionDateTime__c`, `LastExecutionMessage__c`, `AttemptNumber__c`, `NextExecutionDateTime__c`), and `JobDescription__c.LastExecutionDateTime__c`. A `null` `NextExecutionDateTime__c` on a `READY`/`FAILURE`/`KILLED` row means not scheduled.
- Bypass `JobRequest__c` after insert trigger via the `Bypass_JobRequest_Trigger` custom permission. The trigger attempts at most one wake-up per transaction and none from Batch or `@future`.

## Monitoring console

UI: Lightning App "Async Job Monitor" with App Page "Job Monitor Console".

Monitoring is possible at all because the backlog lives in _your_ data, not the opaque platform queue:

```text
 NAIVE — backlog in the platform queue   │  ENGINE — backlog in YOUR table
   ├ capped (100 holding)                │    ├ unbounded JobRequest__c rows
   ├ opaque: AsyncApexJob = status only  │    ├ queryable: status, attempts,
   └ no priority, no cost visibility     │    │  next-run, timing, learned cost
                                         │    └ priority-ordered + LWC console
```

- **Access**
  - App Launcher → Async Job Monitor → Job Monitor Console.
  - Deploys with metadata: `applications/Async_Job_Monitor.app-meta.xml`, `tabs/Job_Monitor_Console.tab-meta.xml` and `flexipages/Job_Monitor_Console.flexipage-meta.xml`.

- **Permission required for controls**
  - Custom Permission: `Manage_Async_Job_Engine` (Included in the `AdminAsyncJob` permission set).
  - Without it, nothing displays.

- **Controls** (calls `JobMonitorController`)
  - Pause engine → sets only `ApexJobConfig__c.Enabled__c = false`.
  - Resume engine → sets only `ApexJobConfig__c.Enabled__c = true`.
  - The other org-default fields, the engine-managed executor lease included, are left as stored.
  - Restart executor → enqueues a new `AsyncApexJobExecutor` now.
  - Stop → pauses the engine (same write as Pause), then aborts the queued executors; an executor that is processing finishes its current run and does not re-enqueue. Resume then Restart starts it again. The toast shows how many were aborted and how many are still finishing.
  - An executor aborted from Setup → Apex Jobs is recovered by the Watcher within 5 minutes; Stop is the supported way to stop the engine.
  - Guard rails: live counts from `AsyncApexJob` for executors and the scheduled watcher.
  - Engine status: one `getEngineStatus()` call (enabled flag, executor count, watcher scheduled).

- **Tables and status**
  - Status by processor: grouped counts by `Status__c`, max chunk metrics, attempts, next/last execution and the kill backoff end (`KillBackoffUntil__c`) — a backed-off description's requests leave the Requests table until it passes.
  - Requests: live candidate queue ordered by priority, chunk size, callout base, and dates.
  - Engine state: enabled flag, active executors, recovery scheduler alive.

 ## Configuration

 Files:
 - [ApexJobConfig](apex-job/src/engine/domain/objects/ApexJobConfig__c/*)
 - [ApexJobConfigServiceImpl](apex-job/src/engine/adapter/ApexJobConfigServiceImpl.cls)

 Global switches (Hierarchy Custom Setting `ApexJobConfig__c`):
 - `Enabled__c` (Checkbox). Turns the engine on/off.
 - `EnqueueDelayOutsideBusinessHours__c` (0..10). Minutes to wait when outside Business Hours. Default idle delay is 1 minute. Values are clamped to [0,10].
 - `LoggerClassName__c` (Text). Apex class the engine logs through; blank means System.debug.
 - `ExecutorLeaseJobId__c` (Text) and `ExecutorLeaseSince__c` (DateTime). Engine-managed: do not edit. The platform reports an executor `Completed` while its Finalizer has not committed, and nothing exposes a pending Finalizer, so an executor that ran chunks records its job id here at the end of its Queueable and its Finalizer clears it with the results. While a lease of another job is less than 1 minute old, the engine counts that job as running and does not start a second executor.

 ### Plug your logger

 The engine logs through the `ApexJobLogger` port. To route its log lines to your own tooling, write a class and name it in the org default of `ApexJobConfig__c.LoggerClassName__c`.

 Contract:
 - The class is `public`, has a `public` no-argument constructor, and implements `ApexJobLogger` (`void error(String message); void debug(String message); void flush();`, a `public` interface, no namespace).
 - The name is `MyLogger` or `Outer.Inner`; it is trimmed and case-insensitive.
 - Blank means System.debug, with no extra line.
 - Unusable class (not found, not public, not an `ApexJobLogger`, no usable no-arg constructor, constructor throws): the engine falls back to System.debug and writes one error line naming the class and the reason.
 - A logger that throws while logging: the line and the failure go to System.debug, engine flow is unchanged.
 - A logger whose `flush()` throws: the failure goes to System.debug, engine flow is unchanged, and the lines still buffered in the logger are lost.
 - The setting is read in every transaction (enqueuing, Queueable, Finalizer, trigger wake-up, watcher); a change applies from the next transaction.
 - The engine calls `flush()` in one place only: once at the end of every Finalizer, after recording and re-enqueueing. The Queueable never flushes, so persisting logs costs the engine nothing while it runs chunks. Buffer lines in the logger instance and persist them in `flush()`.
 - The executor carries its logger instance from the Queueable into its Finalizer, even when a `LimitException` ends the Queueable, and both share that instance with every engine service they use. One instance therefore holds the Queueable's lines and the Finalizer's, and the single flush persists them all. Each executor resolves its own logger when it is created, so the Queueable a Finalizer enqueues starts with a fresh, empty logger. Hold only serializable state.
 - The tax of a buffering logger is heap: the buffered lines count against the Queueable heap, then against the Finalizer heap they are serialized into.
 - Lines logged outside a Queueable and its Finalizer (trigger wake-up, watcher) are never flushed by the engine: a buffering logger drops them.
 - Keep it cheap: a `System.LimitException` cannot be caught. The engine logs one debug line per executed chunk inside the Queueable loop (description name, request ids and status, never request arguments), plus, in the Finalizer, 1 line on success, one `error()` per chunk rolled back by an unhandled exception, and up to 6 (4 of them `error()`) when recording and re-enqueueing both fail. That cost sits outside the learned consumption model, so no job reserves room for it. Keep DML and event publishing in `flush()`, never in `debug()` or `error()`. The Finalizer flushes last, after recording and re-enqueueing: a `LimitException` inside `flush()` still rolls back that recording and the re-enqueue.

 Example adapter for [Nebula Logger](https://github.com/jongpie/NebulaLogger), written and owned by the subscriber (not shipped in this package):

 ```apex
 public class NebulaApexJobLogger implements ApexJobLogger {
   private final List<Entry> entries = new List<Entry>();

   public void debug(final String message) {
     this.entries.add(new Entry(System.LoggingLevel.DEBUG, message));
   }

   public void error(final String message) {
     this.entries.add(new Entry(System.LoggingLevel.ERROR, message));
   }

   public void flush() {
     for (Entry entry : this.entries) {
       Logger.newEntry(entry.level, entry.message);
     }
     this.entries.clear();
     Logger.saveLog();
   }

   private class Entry {
     private final System.LoggingLevel level;
     private final String message;

     private Entry(final System.LoggingLevel level, final String message) {
       this.level = level;
       this.message = message;
     }
   }
 }
 ```

 Nebula buffers entries in statics, which reset between the Queueable and its Finalizer, so the adapter buffers in its own instance and hands the entries to Nebula only in `flush()`: the Finalizer saves the Queueable's lines and its own with one `saveLog()`, including the lines of a Queueable a `LimitException` ended. Replayed entries carry the Finalizer's timestamp and transaction; add a timestamp to `Entry` to keep the original time.

 Candidate rules (`JobRequest__c.IsCandidate__c`):
 - `JobRequest__c.Enabled__c` and `JobDescription__c.Enabled__c` must be true.
 - Status in READY, FAILURE, KILLED. (Terminal statuses — `SUCCESS`, `ABORTED`, `MALFORMED_ARGUMENT` — are never re-selected.)
 - Time window and days respected (`AllowedDays__c`, `AllowedStartTime__c`, `AllowedEndTime__c`).
 - Attempts below `MaxExecutionAttempt__c` (or -1 for unlimited).
 - `NextExecutionDateTime__c <= now` (a null date is not scheduled).
 - `JobDescription__c.KillBackoffUntil__c` unset or past.
 - `JobDescription__c.MaxExecutionsPerMinute__c` 0/unset, or `RateBlockedUntil__c` unset or past (at most N items in any 60 s).

 Tip: The learner updates consumption fields on `JobDescription__c`. You rarely set them by hand.

 ## Queueable runtime

 File: [AsyncApexJobExecutor](apex-job/src/engine/application/AsyncApexJobExecutor.cls)

```text
 new JobRequest__c ─(trigger)─┐        ┌─ ApexJobWatcher ─ every 5 min,
                              ▼        │   re-arms the chain only if it died
                          Spawner ◀────┘   (trigger: wake-up once per transaction)
                              │  enqueueJob ×1   (DuplicateSignature = no doubles)
                              ▼
 ╔════════════ QUEUEABLE transaction ═════════════╗
 ║  attach Finalizer                              ║
 ║  ┌─ loop ──────────────────────────────────┐  ║
 ║  │  select candidates   (priority-ordered)  │  ║
 ║  │  size chunk          (adaptive)          │  ║
 ║  │  execute   ◀── your ApexJob.execute()    │  ║
 ║  │  measure limits consumed                 │  ║
 ║  └── until no candidates OR limits exhausted┘  ║
 ╚═══════════════════════╤════════════════════════╝
                         ▼   limits reset at the boundary
 ╔════════════ FINALIZER transaction ═════════════╗
 ║  persist results  +  learn (update model)      ║
 ║  re-enqueue:  did work → now · idle → back off  ║
 ╚═══════════════════════╤════════════════════════╝
                         └──▶ next Queueable  (self-chain)
```

 - Queueable + Finalizer.
 - Loop: fetch candidates → pick first executable → execute chunk → collect results.
 - Finalizer: records results, then re-enqueues.
   - If this run did work: re-enqueue with 0 minutes.
   - If idle: use configured delay.
   - If recording failed: results are discarded and the idle delay is used.

 ## Algorithms

 The engine is a closed control loop — every chunk it runs measures the limits it cost, and that measurement sizes the next one:

```text
   (1) SIZE  ──▶  (2) EXECUTE  ──▶  (3) MEASURE  ──▶  (4) LEARN
    ▲   chunk = min over 18 limits     actual limit      blend into
    │   (avail−base)·safety/perItem+1  usage this run    base/perItem/safety
    │                                                        │
    └──────────────  next chunk sized by what  ◀─────────────┘
                     this run just taught it
   SUCCESS → safety↑, chunk↑      FAILURE → safety↓, cap chunk
   KILL    → base/perItem ×1.1, safety↓  (back off hard)
```

 ### Learning

 File: [AdaptiveConsumptionLearner](apex-job/src/engine/domain/classes/consumption-learning/AdaptiveConsumptionLearner.cls)

 - Tracks `Base`, `PerItem`, `Safety` per dimension from `ConsumptionModel.asList()` (internally cached).
 - Success: safety +0.05 (capped at 0.98), reset failure count, increment success streak, raise `MaxChunkSize__c` up to `MaxChunkSizeLimit__c` (blank or non-positive: no cap).
 - Failure: safety -0.05, track `ConsecutiveFailures__c` and `SmallestFailingChunk__c`.
 - Floor kill: a one-item kill of a description already capped at one item (`SmallestFailingChunk__c` 1 or 2) or with an unknown model resets the model and sets `KillBackoffUntil__c` to the kill time + 5 minutes. When no chunk is in flight the kill is charged to the last completed chunk, so a subscriber logger exhausting a limit can back off an unknown or capped description for one period.
 - Kill: penalize `Base` and `PerItem` by 1.1, lower safety. Reset if failures reach configured max.
 - Per-dimension base/per-item updates use an **EWMA blend** (`α·observed + (1−α)·current`, α = `LearningRate__c`, default 0.30) — smooth adaptation instead of a hard `max()` ratchet that outliers could stick permanently.
 - Observations whose variation exceeds `VariationResetThreshold__c`, and only when the absolute deviation of the chunk total also exceeds the dimension's noise floor, are not assimilated; instead `ConsecutiveVariationCount__c` increments. A full model reset fires only once the counter reaches `VariationResetCount__c` (default 3), so a single noisy sample can no longer wipe months of learning.
 - After a `KILL` or `FAILURE` (which zeroes `SuccessStreak__c`), the next `KillCooldownCount__c` successful chunks (default 3) still fall back to `Math.max` semantics so the post-kill `base × 1.1` / `perItem × 1.1` inflation stays sticky until the smaller chunk size is proven safe. Once the streak catches up, EWMA resumes.
 - Safety floor still triggers a reset (safety would drop below `MIN_SAFETY = 0.5`).
 - Per-item update applies when chunk size > 1; when chunk size == 1, update base only.
 - Safety range: [0.5 .. 0.98].

 ### Chunking

 File: [AdaptiveChunkCalculator](apex-job/src/engine/domain/classes/chunk-calculation/AdaptiveChunkCalculator.cls)

 - For each dimension with known base:
   - `usable = availableLimit - base`
   - If usable > 0: `chunk = (usable * safety / perItem) + 1`
 - Take the minimum across dimensions.
 - Apply caps: `MaxChunkSizeLimit__c` (a blank, 0 or negative value means no cap), `SmallestFailingChunk__c - 1`.
 - Unknown `MaxChunkSize__c` yields chunk = 1 to bootstrap.

 ### Selector (Jar of Rocks)

 Files: [JobSelectorImpl](apex-job/src/engine/adapter/JobSelectorImpl.cls), `apex-job/src/engine/domain/objects/JobRequest__c/fields/IsCandidate__c.field-meta.xml`

 - Database pre-filter on base consumption and candidacy rules. Only eligible rows reach Apex.
 - Extra callout guard avoids "Uncommitted work pending".
 - Order to pack the jar well:
   - Priority desc → important jobs first.
   - MaxChunkSize asc → smaller chunks first (fill the gaps).
   - Lower callout base first, then oldest.

 ## Architecture

 Hexagonal design.

 - Domain: [ApexJob](apex-job/src/engine/domain/classes/ApexJob.cls), [ApexJobContext](apex-job/src/engine/domain/classes/ApexJobContext.cls), [ApexJobResult](apex-job/src/engine/domain/classes/ApexJobResult.cls), [JobCandidate](apex-job/src/engine/domain/classes/JobCandidate.cls), [AdaptiveConsumptionLearner](apex-job/src/engine/domain/classes/consumption-learning/AdaptiveConsumptionLearner.cls), [AdaptiveChunkCalculator](apex-job/src/engine/domain/classes/chunk-calculation/AdaptiveChunkCalculator.cls).
 - Application: [AsyncApexJobExecutor](apex-job/src/engine/application/AsyncApexJobExecutor.cls), [ApexJobManager](apex-job/src/engine/application/ApexJobManager.cls).
 - Adapters: [JobSelectorImpl](apex-job/src/engine/adapter/JobSelectorImpl.cls), [JobRepositoryImpl](apex-job/src/engine/adapter/JobRepositoryImpl.cls), [ApexJobWatcher](apex-job/src/engine/adapter/ApexJobWatcher.cls), [ApexJobConfigServiceImpl](apex-job/src/engine/adapter/ApexJobConfigServiceImpl.cls), [ApexJobLoggerImpl](apex-job/src/engine/adapter/ApexJobLoggerImpl.cls), [ApexJobLoggerResolver](apex-job/src/engine/adapter/ApexJobLoggerResolver.cls), [ApexJobFailSafeLogger](apex-job/src/engine/adapter/ApexJobFailSafeLogger.cls), [JobExecutorQueueableSpawner](apex-job/src/engine/adapter/JobExecutorQueueableSpawner.cls), [JobExecutorFinalizerAttacherImpl](apex-job/src/engine/adapter/JobExecutorFinalizerAttacherImpl.cls), [LimitServiceImpl](apex-job/src/engine/service/LimitServiceImpl.cls).

 ```plantuml
 @startuml
 title Async Processor (Hexagonal)

 package "Application" {
   class AsyncApexJobExecutor
   class ApexJobManager
 }

 package "Domain" {
   interface ApexJob
   class ApexJobContext
   class ApexJobResult
   class JobCandidate
 }

 package "Adapters" {
   class JobSelectorImpl
   class JobRepositoryImpl
   class ApexJobWatcher
   class ApexJobConfigServiceImpl
   class ApexJobLoggerImpl
   class ApexJobLoggerResolver
   class ApexJobFailSafeLogger
   class JobExecutorQueueableSpawner
   class JobExecutorFinalizerAttacherImpl
   class LimitServiceImpl
 }

 AsyncApexJobExecutor --> JobRepositoryImpl : fetch/record
 AsyncApexJobExecutor --> JobSelectorImpl : select
 JobRepositoryImpl --> JobCandidate : build
 JobCandidate --> ApexJob : execute chunk
 ApexJobWatcher --> AsyncApexJobExecutor : enqueue
 ApexJobManager --> JobDescription__c : manage
 @enduml
 ```

  ## Authors
  
  - scolladon and contributors

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, coding standards, and testing guidance.

## License

MIT — see [LICENSE](LICENSE).
