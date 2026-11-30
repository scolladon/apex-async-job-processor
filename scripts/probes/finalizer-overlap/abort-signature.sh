#!/usr/bin/env bash
# Red/green probe: after an external abort of the idle-delay executor, do the Watcher and the
# idle continuation still restart the engine. Red on main, green on the fix.
# Usage: abort-signature.sh <org>
# Exit: 0 all GREEN, 1 any RED, 3 no RED and some INCONCLUSIVE, 2 usage, refused org or a script error.
set -euo pipefail

readonly RUNS="${RUNS:-3}"
readonly PRECONDITION_WAIT_SECONDS="${PRECONDITION_WAIT_SECONDS:-60}"
readonly FINALIZER_WAIT_SECONDS="${FINALIZER_WAIT_SECONDS:-60}"
readonly POLL_SECONDS=5
readonly HOLD_MARGIN_SECONDS=30
readonly HOLD_END_MARGIN_SECONDS=15
readonly MARKER="ABORT_PROBE"
readonly PERMISSION_SET="AdminAsyncJob"
readonly LIVE_STATUSES="'Queued','Holding','Preparing','Processing'"

[[ $# -eq 1 ]] || {
  echo "Usage: $0 <org>" >&2
  exit 2
}
readonly ORG="$1"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HERE
# shellcheck source=scratch-org-guard.sh
source "$HERE/scratch-org-guard.sh"
require_scratch_org "$ORG"

WORK="$(mktemp -d)"
readonly WORK
readonly VERDICTS_FILE="$WORK/verdicts"
: >"$VERDICTS_FILE"

# State set by the steps, always in the main shell (never inside a command substitution).
ORIGINAL_ENABLED=""
START_MS=""
DELAY=""
T_BEFORE=""
T_AFTER=""
STAND_IN_ID=""
LIVE_AFTER=""
REASON=""

# A script error must never read as RED (exit 1): it exits 2.
fail() {
  echo "$1" >&2
  exit 2
}

is_number() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

# The CLI output echoes the source too: read the marker from the USER_DEBUG lines only.
run_apex() {
  local file="$WORK/step.apex" out="$WORK/step.out"
  printf '%s\n' "$1" >"$file"
  sf apex run -o "$ORG" -f "$file" >"$out" || {
    cat "$out" >&2
    return 1
  }
  grep 'USER_DEBUG' "$out" | grep -o "${MARKER} .*" || true
}

field() {
  awk -v key="$2" '$2 == key { print $3 }' <<<"$1"
}

json_get() {
  node -e 'const path = process.argv[1].split("."); let v = JSON.parse(require("fs").readFileSync(0, "utf8")).result; for (const k of path) v = v[k]; console.log(v);' "$1"
}

query_count() {
  sf data query -o "$ORG" --json -q "$1" | json_get totalSize
}

assign_permission_set() {
  local user_id assigned
  user_id="$(sf org display user -o "$ORG" --json | json_get id)" || { echo "Cannot read the running user" >&2; exit 2; }
  assigned="$(query_count "SELECT Id FROM PermissionSetAssignment WHERE AssigneeId = '${user_id}' AND PermissionSet.Name = '${PERMISSION_SET}'")" || { echo "Cannot read the permission set assignment" >&2; exit 2; }
  [[ "$assigned" -gt 0 ]] && return 0
  sf org assign permset -n "$PERMISSION_SET" -o "$ORG" >/dev/null || { echo "Cannot assign ${PERMISSION_SET}" >&2; exit 2; }
}

# Records Enabled__c of the org default (true, false or ABSENT), enables the engine, records the start time.
enable_engine() {
  local out start_ms original_enabled
  out="$(run_apex "
ApexJobConfig__c c = ApexJobConfig__c.getOrgDefaults();
System.debug(LoggingLevel.ERROR, '${MARKER} ORIGINAL ' + (c.Id == null ? 'ABSENT' : String.valueOf(c.Enabled__c)));
System.debug(LoggingLevel.ERROR, '${MARKER} START ' + System.now().getTime());
if (c.Id == null) {
  insert as user new ApexJobConfig__c(SetupOwnerId = UserInfo.getOrganizationId(), Enabled__c = true);
} else {
  update as user new ApexJobConfig__c(Id = c.Id, Enabled__c = true);
}")" || fail "Cannot enable the engine"
  start_ms="$(field "$out" START)"
  original_enabled="$(field "$out" ORIGINAL)"
  is_number "$start_ms" || fail "Cannot enable the engine: '${out}'"
  [[ "$original_enabled" =~ ^(true|false|ABSENT)$ ]] || fail "Cannot enable the engine: '${out}'"
  START_MS="$start_ms"
  ORIGINAL_ENABLED="$original_enabled"
}

restore_org() {
  if [[ "$ORIGINAL_ENABLED" == "ABSENT" ]]; then
    run_apex "delete as user [SELECT Id FROM ApexJobConfig__c WHERE SetupOwnerId = :UserInfo.getOrganizationId() WITH USER_MODE];" >/dev/null
  else
    run_apex "update as user new ApexJobConfig__c(Id = ApexJobConfig__c.getOrgDefaults().Id, Enabled__c = ${ORIGINAL_ENABLED});" >/dev/null
  fi
}

abort_live_executors() {
  run_apex "
for (AsyncApexJob j : [SELECT Id FROM AsyncApexJob WHERE JobType = 'Queueable' AND ApexClass.Name = 'AsyncApexJobExecutor' AND Status IN (${LIVE_STATUSES}) AND CreatedDate >= :DateTime.newInstance(${START_MS}L) WITH USER_MODE]) {
  System.abortJob(j.Id);
}" >/dev/null
}

on_exit() {
  [[ -z "$START_MS" ]] || abort_live_executors || echo "Cleanup: aborting the live executors failed" >&2
  [[ -z "$ORIGINAL_ENABLED" ]] || restore_org || echo "Cleanup: restoring the engine switch failed (was ${ORIGINAL_ENABLED})" >&2
}
trap 'on_exit; rm -rf "$WORK"' EXIT

abort_job() {
  [[ "$1" =~ ^[a-zA-Z0-9]{15,18}$ ]] || fail "Invalid job id: $1"
  run_apex "System.abortJob('$1');" >/dev/null || fail "Cannot abort job $1"
}

job_status() {
  sf data query -o "$ORG" --json -q "SELECT Status FROM AsyncApexJob WHERE Id = '$1'" |
    node -e 'console.log((JSON.parse(require("fs").readFileSync(0, "utf8")).result.records[0] || {}).Status)'
}

live_count() {
  field "$(run_apex "System.debug(LoggingLevel.ERROR, '${MARKER} LIVE ' + [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'Queueable' AND ApexClass.Name = 'AsyncApexJobExecutor' AND Status IN (${LIVE_STATUSES}) WITH USER_MODE]);")" LIVE
}

server_now_ms() {
  field "$(run_apex "System.debug(LoggingLevel.ERROR, '${MARKER} NOW ' + System.now().getTime());")" NOW
}

precondition_snapshot() {
  run_apex "
Id none = null;
System.debug(LoggingLevel.ERROR, '${MARKER} WATCHERS ' + [SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name LIKE 'Async Job Watcher%' WITH USER_MODE]);
System.debug(LoggingLevel.ERROR, '${MARKER} LIVE ' + [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'Queueable' AND ApexClass.Name = 'AsyncApexJobExecutor' AND Status IN (${LIVE_STATUSES}) WITH USER_MODE]);
System.debug(LoggingLevel.ERROR, '${MARKER} LEASE ' + new ExecutorLeaseImpl().isHeldByOtherThan(none));
DateTime now = System.now();
System.debug(LoggingLevel.ERROR, '${MARKER} RUNNABLE ' + [SELECT COUNT() FROM JobRequest__c WHERE IsCandidate__c = TRUE AND NextExecutionDateTime__c <= :now WITH USER_MODE]);
System.debug(LoggingLevel.ERROR, '${MARKER} DELAY ' + new ApexJobConfigServiceImpl().getEnqueueDelayInMinutes());"
}

# Sets DELAY; sets REASON and returns 1 when a precondition fails.
preconditions() {
  local snapshot waited=0
  snapshot="$(precondition_snapshot)" || fail "Cannot read the preconditions"
  while [[ "$(field "$snapshot" LIVE)" != "0" || "$(field "$snapshot" LEASE)" == "true" ]] && ((waited < PRECONDITION_WAIT_SECONDS)); do
    sleep "$POLL_SECONDS"
    waited=$((waited + POLL_SECONDS))
    snapshot="$(precondition_snapshot)" || fail "Cannot read the preconditions"
  done
  DELAY="$(field "$snapshot" DELAY)"
  [[ "$(field "$snapshot" WATCHERS)" == "0" ]] || { REASON="a Watcher is scheduled"; return 1; }
  [[ "$(field "$snapshot" LIVE)" == "0" ]] || { REASON="an executor is alive"; return 1; }
  [[ "$(field "$snapshot" LEASE)" != "true" ]] || { REASON="the lease is held"; return 1; }
  [[ "$(field "$snapshot" RUNNABLE)" == "0" ]] || { REASON="a request is runnable"; return 1; }
  [[ "$DELAY" =~ ^[1-9][0-9]*$ ]] || { REASON="the idle delay is ${DELAY} (nothing to prove)"; return 1; }
}

# Main's exact submit(d) options, minus its catch of DuplicateMessageException.
stand_in() {
  local out
  out="$(run_apex "
AsyncOptions options = new AsyncOptions();
options.MinimumQueueableDelayInMinutes = ${DELAY};
options.DuplicateSignature = QueueableDuplicateSignature.Builder().addInteger(${DELAY}).addString('AsyncApexJobExecutor').build();
System.debug(LoggingLevel.ERROR, '${MARKER} BEFORE ' + System.now().getTime());
Id e;
try {
  e = System.enqueueJob(new AsyncApexJobExecutor(), options);
} catch (System.DuplicateMessageException ex) {
  e = null;
}
System.debug(LoggingLevel.ERROR, '${MARKER} AFTER ' + System.now().getTime());
System.debug(LoggingLevel.ERROR, '${MARKER} STANDIN ' + e);")" || fail "Cannot enqueue the stand-in"
  T_BEFORE="$(field "$out" BEFORE)"
  T_AFTER="$(field "$out" AFTER)"
  STAND_IN_ID="$(field "$out" STANDIN)"
  is_number "$T_BEFORE" || fail "Cannot read the stand-in enqueue time: '${out}'"
  is_number "$T_AFTER" || fail "Cannot read the stand-in enqueue time: '${out}'"
  [[ "$STAND_IN_ID" != "null" ]] || { T_AFTER=""; REASON="the idle-delay signature is still held by an earlier run"; return 1; }
}

abort_and_check() {
  local status
  abort_job "$STAND_IN_ID"
  status="$(job_status "$STAND_IN_ID")"
  [[ "$status" == "Aborted" ]] || { REASON="the stand-in is ${status}, not Aborted"; return 1; }
}

# Prints NOW and HELD|FREE; the enqueue is rolled back so the check leaves no executor behind.
hold_check() {
  run_apex "
Savepoint sp = Database.setSavepoint();
AsyncOptions options = new AsyncOptions();
options.MinimumQueueableDelayInMinutes = ${DELAY};
options.DuplicateSignature = QueueableDuplicateSignature.Builder().addInteger(${DELAY}).addString('AsyncApexJobExecutor').build();
String held = 'FREE';
try {
  System.enqueueJob(new AsyncApexJobExecutor(), options);
} catch (System.DuplicateMessageException ex) {
  held = 'HELD';
}
Database.rollback(sp);
System.debug(LoggingLevel.ERROR, '${MARKER} NOW ' + System.now().getTime());
System.debug(LoggingLevel.ERROR, '${MARKER} HOLD ' + held);"
}

# The hold ends at enqueue time + DELAY minutes, so a late check proves nothing.
timing_guard() {
  local out="$1" now
  [[ "$(field "$out" HOLD)" == "HELD" ]] || { REASON="the aborted signature is not held"; return 1; }
  now="$(field "$out" NOW)"
  is_number "$now" || fail "Cannot read the hold check time: '${out}'"
  ((now < T_BEFORE + DELAY * 60000 - HOLD_MARGIN_SECONDS * 1000)) || { REASON="the hold check ran too close to the end of the hold"; return 1; }
}

hold_established() {
  local out
  out="$(hold_check)" || fail "Cannot check the hold"
  timing_guard "$out"
}

subject_watcher() {
  run_apex "new ApexJobWatcher().execute(null);" >/dev/null || fail "Cannot run the Watcher"
  LIVE_AFTER="$(live_count)"
}

# Sets REASON and returns 1 when the idle executor does not complete in time.
subject_idle() {
  local out id waited=0 status=""
  out="$(run_apex "System.debug(LoggingLevel.ERROR, '${MARKER} IDLE ' + new JobExecutorQueueableSpawner().enqueue(0));")" || fail "Cannot enqueue the idle executor"
  id="$(field "$out" IDLE)"
  [[ "$id" =~ ^[a-zA-Z0-9]{15,18}$ ]] || { REASON="the idle executor was not enqueued"; return 1; }
  while [[ "$status" != "Completed" ]] && ((waited < FINALIZER_WAIT_SECONDS)); do
    sleep "$POLL_SECONDS"
    waited=$((waited + POLL_SECONDS))
    status="$(job_status "$id")"
  done
  [[ "$status" == "Completed" ]] || { REASON="the idle executor is ${status} after ${FINALIZER_WAIT_SECONDS}s"; return 1; }
}

wait_for_restart() {
  local waited=0
  LIVE_AFTER="$(live_count)"
  while [[ "$LIVE_AFTER" == "0" ]] && ((waited < FINALIZER_WAIT_SECONDS)); do
    sleep "$POLL_SECONDS"
    waited=$((waited + POLL_SECONDS))
    LIVE_AFTER="$(live_count)"
  done
}

report() {
  echo "RUN $1 $2 $3 $4"
  echo "$3" >>"$VERDICTS_FILE"
}

verdict() {
  is_number "$LIVE_AFTER" || fail "Cannot count the live executors: '${LIVE_AFTER}'"
  if ((LIVE_AFTER > 0)); then
    report "$1" "$2" GREEN "${LIVE_AFTER} executor(s) alive after the subject"
  else
    report "$1" "$2" RED "no executor alive after the subject"
  fi
}

# Aborts what the scenario started, then waits out the stand-in's hold so the next one can be enqueued.
cleanup_scenario() {
  local remaining_seconds now
  abort_live_executors || fail "Cannot abort the live executors"
  [[ -n "$T_AFTER" ]] || return 0
  now="$(server_now_ms)"
  is_number "$now" || fail "Cannot read the server time: '${now}'"
  remaining_seconds=$(((T_AFTER + DELAY * 60000 + HOLD_END_MARGIN_SECONDS * 1000 - now) / 1000))
  ((remaining_seconds <= 0)) || sleep "$remaining_seconds"
}

# Steps 0 to 3 and the timing guard; sets REASON on failure.
prepare_scenario() {
  T_AFTER=""
  preconditions || return 1
  stand_in || return 1
  abort_and_check || return 1
  hold_established
}

run_subject() {
  case "$1" in
    A) subject_watcher ;;
    B) subject_idle && wait_for_restart ;;
  esac
}

scenario() {
  local run="$1" kind="$2"
  if ! prepare_scenario || ! run_subject "$kind"; then
    report "$run" "$kind" INCONCLUSIVE "$REASON"
  else
    verdict "$run" "$kind"
  fi
  cleanup_scenario
}

assign_permission_set
enable_engine
for run in $(seq 1 "$RUNS"); do
  scenario "$run" A
  scenario "$run" B
done

# The last command decides the exit status: 1 any RED, 3 no RED and some INCONCLUSIVE, 0 otherwise.
finish() {
  ! grep -q RED "$VERDICTS_FILE" || return 1
  ! grep -q INCONCLUSIVE "$VERDICTS_FILE" || return 3
}
finish
