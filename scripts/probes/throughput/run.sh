#!/usr/bin/env bash
# Probe: engine throughput (items per minute) against the per-item run time of a job description,
# every point starting from a fresh description at its cold defaults.
# Usage: run.sh <org> | run.sh --check <org>
# Exit: 0 every point passed, 1 a point failed (a request not READY or a kill), 2 usage, refused org or a
#       script error, 3 inconclusive or the org is not clean at the start, 130 interrupted.
set -euo pipefail

readonly POLL_SECONDS="${POLL_SECONDS:-5}"
readonly EXIT_WAIT_SECONDS="${EXIT_WAIT_SECONDS:-90}"
readonly API_VERSION="68.0"
readonly MARKER="THROUGHPUT_PROBE"
readonly PROCESSOR="ThroughputProbeProcessor"
readonly PERMISSION_SET="AdminAsyncJob"
readonly EXECUTOR_FILTER="JobType = 'Queueable' AND ApexClass.Name = 'AsyncApexJobExecutor'"
readonly WAITING_STATUSES="'Queued','Holding'"
readonly BUSY_STATUSES="'Preparing','Processing'"
readonly INTERRUPTED_STATUS=130
readonly UNMET_PRECONDITION_STATUS=3

usage() {
  echo "Usage: $0 [--check] <org>" >&2
  exit 2
}

is_number() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

is_positive_integer() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]]
}

CHECK_ONLY=""
if [[ "${1:-}" == "--check" ]]; then
  CHECK_ONLY="yes"
  shift
fi
[[ $# -eq 1 ]] || usage
is_positive_integer "$POLL_SECONDS" || usage
is_positive_integer "$EXIT_WAIT_SECONDS" || usage
readonly CHECK_ONLY
readonly ORG="$1"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HERE
# shellcheck source-path=SCRIPTDIR source=../finalizer-overlap/scratch-org-guard.sh
source "$HERE/../finalizer-overlap/scratch-org-guard.sh"
require_scratch_org "$ORG"

WORK="$(mktemp -d)"
readonly WORK
readonly VERDICTS_FILE="$WORK/verdicts"
trap on_exit EXIT
trap 'exit $INTERRUPTED_STATUS' INT TERM
: >"$VERDICTS_FILE"

# State set by the steps, always in the main shell (never inside a command substitution).
ORIGINAL_ENABLED=""
START_MS=""
DEPLOYED=""

# A script error must never read as a failed point (exit 1): it exits 2.
fail() {
  echo "$1" >&2
  exit 2
}

write_meta() {
  local kind="$1" target="$2"
  cat >"$target" <<META
<?xml version="1.0" encoding="UTF-8"?>
<${kind} xmlns="http://soap.sforce.com/2006/04/metadata">
    <apiVersion>${API_VERSION}</apiVersion>
    <status>Active</status>
</${kind}>
META
}

build_project() {
  local classes="$WORK/force-app/main/default/classes"
  mkdir -p "$classes"
  cat >"$WORK/sfdx-project.json" <<JSON
{
  "packageDirectories": [{ "path": "force-app", "default": true }],
  "sourceApiVersion": "${API_VERSION}"
}
JSON
  cp "$HERE/${PROCESSOR}.cls" "$classes/"
  write_meta ApexClass "$classes/${PROCESSOR}.cls-meta.xml"
}

deploy_probe() {
  (cd "$WORK" && sf project deploy start "$@" -d force-app -o "$ORG" -w 20 --ignore-conflicts) || return 1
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
  user_id="$(sf org display user -o "$ORG" --json | json_get id)" || fail "Cannot read the running user"
  assigned="$(query_count "SELECT Id FROM PermissionSetAssignment WHERE AssigneeId = '${user_id}' AND PermissionSet.Name = '${PERMISSION_SET}'")" || fail "Cannot read the permission set assignment"
  [[ "$assigned" -gt 0 ]] && return 0
  sf org assign permset -n "$PERMISSION_SET" -o "$ORG" >/dev/null || fail "Cannot assign ${PERMISSION_SET}"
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

read_preconditions() {
  run_apex "
Id none = null;
System.debug(LoggingLevel.ERROR, '${MARKER} WATCHERS ' + [SELECT COUNT() FROM CronTrigger WHERE CronJobDetail.Name LIKE 'Async Job Watcher%' WITH USER_MODE]);
System.debug(LoggingLevel.ERROR, '${MARKER} LIVE ' + [SELECT COUNT() FROM AsyncApexJob WHERE ${EXECUTOR_FILTER} AND Status IN (${WAITING_STATUSES},${BUSY_STATUSES}) WITH USER_MODE]);
System.debug(LoggingLevel.ERROR, '${MARKER} LEASE ' + new ExecutorLeaseImpl().isHeldByOtherThan(none));
System.debug(LoggingLevel.ERROR, '${MARKER} REQUESTS ' + [SELECT COUNT() FROM JobRequest__c WITH USER_MODE]);" || return 1
}

# One line per unmet precondition on stdout.
unmet_preconditions() {
  local out="$1"
  [[ "$(field "$out" REQUESTS)" == "0" ]] || echo "delete every JobRequest__c row first, or use a fresh org"
  [[ "$(field "$out" WATCHERS)" == "0" ]] || echo "a Watcher is scheduled"
  [[ "$(field "$out" LIVE)" == "0" ]] || echo "an executor is alive"
  [[ "$(field "$out" LEASE)" == "false" ]] || echo "the lease is held"
}

preconditions() {
  local out unmet
  out="$(read_preconditions)" || fail "Cannot read the preconditions"
  local key
  for key in REQUESTS WATCHERS LIVE; do
    is_number "$(field "$out" "$key")" || fail "Cannot read the preconditions: '${out}'"
  done
  unmet="$(unmet_preconditions "$out")"
  [[ -z "$unmet" ]] && return 0
  echo "$unmet" >&2
  exit "$UNMET_PRECONDITION_STATUS"
}

executors_since_start() {
  echo "SELECT Id FROM AsyncApexJob WHERE ${EXECUTOR_FILTER} AND Status IN ($1) AND CreatedDate >= :DateTime.newInstance(${START_MS}L) WITH USER_MODE"
}

disable_engine() {
  run_apex "
update as user new ApexJobConfig__c(Id = ApexJobConfig__c.getOrgDefaults().Id, Enabled__c = false);
System.debug(LoggingLevel.ERROR, '${MARKER} DISABLED ' + 'done');" >/dev/null || return 1
}

delete_probe_requests() {
  run_apex "
final String p = '${PROCESSOR}';
final List<JobRequest__c> rows = [SELECT Id FROM JobRequest__c WHERE JobDescription__r.ProcessorName__c = :p WITH USER_MODE];
delete as user rows;
System.debug(LoggingLevel.ERROR, '${MARKER} REQUESTS_DELETED ' + rows.size());" >/dev/null || return 1
}

busy_executors() {
  local out
  out="$(run_apex "System.debug(LoggingLevel.ERROR, '${MARKER} BUSY ' + [$(executors_since_start "$BUSY_STATUSES")].size());")" || return 1
  field "$out" BUSY
}

# One Queueable runs up to 60 s of CPU: wait for the busy ones to end before aborting the waiting ones.
wait_no_busy_executor() {
  local deadline=$((SECONDS + EXIT_WAIT_SECONDS)) busy
  while true; do
    busy="$(busy_executors)" || return 1
    [[ "$busy" == "0" ]] && return 0
    ((SECONDS < deadline)) || return 1
    sleep "$POLL_SECONDS"
  done
}

abort_waiting_executors() {
  run_apex "
Integer aborted = 0;
for (AsyncApexJob j : [$(executors_since_start "$WAITING_STATUSES")]) {
  System.abortJob(j.Id);
  aborted++;
}
System.debug(LoggingLevel.ERROR, '${MARKER} ABORTED ' + aborted);" >/dev/null || return 1
}

delete_probe_description() {
  run_apex "
final String p = '${PROCESSOR}';
final List<JobDescription__c> rows = [SELECT Id FROM JobDescription__c WHERE ProcessorName__c = :p WITH USER_MODE];
delete as user rows;
System.debug(LoggingLevel.ERROR, '${MARKER} DESCRIPTION_DELETED ' + rows.size());" >/dev/null || return 1
}

restore_org() {
  if [[ "$ORIGINAL_ENABLED" == "ABSENT" ]]; then
    run_apex "
delete as user [SELECT Id FROM ApexJobConfig__c WHERE SetupOwnerId = :UserInfo.getOrganizationId() WITH USER_MODE];
System.debug(LoggingLevel.ERROR, '${MARKER} RESTORED ' + 'ABSENT');" >/dev/null || return 1
  else
    run_apex "
update as user new ApexJobConfig__c(Id = ApexJobConfig__c.getOrgDefaults().Id, Enabled__c = ${ORIGINAL_ENABLED});
System.debug(LoggingLevel.ERROR, '${MARKER} RESTORED ' + ${ORIGINAL_ENABLED});" >/dev/null || return 1
  fi
}

delete_probe_class() {
  (cd "$WORK" && sf project delete source -o "$ORG" --no-prompt -m "ApexClass:${PROCESSOR}" -w 20 >/dev/null) || return 1
}

# Runs one cleanup step when its state exists; a failure names what to clean by hand and the trap goes on.
cleanup_step() {
  local state="$1" by_hand="$2"
  shift 2
  [[ -n "$state" ]] || return 0
  "$@" || echo "Cleanup: ${by_hand} or delete the throwaway org" >&2
}

# The requests go before the class: a running Queueable keeps looping until it finds no candidate.
on_exit() {
  cleanup_step "$ORIGINAL_ENABLED" "disabling the engine failed, set ApexJobConfig__c.Enabled__c to false by hand" disable_engine
  cleanup_step "$ORIGINAL_ENABLED" "deleting the probe requests failed, delete the ${PROCESSOR} JobRequest__c rows by hand" delete_probe_requests
  cleanup_step "$START_MS" "waiting for the busy executors failed, check the running executors by hand" wait_no_busy_executor
  cleanup_step "$START_MS" "aborting the waiting executors failed, abort them by hand" abort_waiting_executors
  cleanup_step "$ORIGINAL_ENABLED" "deleting the probe description failed, delete the ${PROCESSOR} JobDescription__c by hand" delete_probe_description
  cleanup_step "$ORIGINAL_ENABLED" "restoring the engine switch failed (was ${ORIGINAL_ENABLED}), restore ApexJobConfig__c.Enabled__c by hand" restore_org
  cleanup_step "$DEPLOYED" "deleting the ${PROCESSOR} class failed, delete it by hand" delete_probe_class
  rm -rf "$WORK"
}

# The last command decides the exit status: 1 any RED, 3 no RED and some INCONCLUSIVE, 0 otherwise.
finish() {
  ! grep -q RED "$VERDICTS_FILE" || return 1
  ! grep -q INCONCLUSIVE "$VERDICTS_FILE" || return 3
}

build_project
if [[ -n "$CHECK_ONLY" ]]; then
  deploy_probe --dry-run || fail "Cannot deploy the probe class (dry run)"
  exit 0
fi
deploy_probe || fail "Cannot deploy the probe class"
DEPLOYED="yes"
assign_permission_set
enable_engine
preconditions
finish
