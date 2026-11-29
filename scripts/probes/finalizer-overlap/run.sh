#!/usr/bin/env bash
# Probe: a second executor started while a Finalizer is pending.
# Usage: run.sh <org> | run.sh --check <org>
set -euo pipefail

readonly API_VERSION="68.0"
readonly WAKE_UP_AFTER_SECONDS="${WAKE_UP_AFTER_SECONDS:-1}"
readonly LOG_CHECK_AFTER_SECONDS="${LOG_CHECK_AFTER_SECONDS:-45}"
readonly RUN_SECONDS="${RUN_SECONDS:-180}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HERE
readonly MARKER="OverlapProbe:"
RUN_ID="$(date +%s)"
readonly RUN_ID
readonly RUN_MARKER="${MARKER}probe-${RUN_ID}-"
readonly INCONCLUSIVE_STATUS=3
# shellcheck source=scratch-org-guard.sh
source "$HERE/scratch-org-guard.sh"

usage() {
  echo "Usage: $0 [--check] <org>" >&2
  exit 2
}

CHECK_ONLY=""
if [[ "${1:-}" == "--check" ]]; then
  CHECK_ONLY="yes"
  shift
fi
[[ $# -eq 1 ]] || usage
readonly ORG="$1"
readonly CHECK_ONLY

WORK="$(mktemp -d)"
readonly WORK
trap 'rm -rf "$WORK"' EXIT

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
  local triggers="$WORK/force-app/main/default/triggers"
  mkdir -p "$classes" "$triggers"
  cat >"$WORK/sfdx-project.json" <<JSON
{
  "packageDirectories": [{ "path": "force-app", "default": true }],
  "sourceApiVersion": "${API_VERSION}"
}
JSON
  cp "$HERE/OverlapProbeProcessor.cls" "$classes/"
  cp "$HERE/OverlapProbeSlowFinalizer.trigger" "$triggers/"
  write_meta ApexClass "$classes/OverlapProbeProcessor.cls-meta.xml"
  write_meta ApexTrigger "$triggers/OverlapProbeSlowFinalizer.trigger-meta.xml"
}

soql() {
  sf data query -o "$ORG" --json -q "$1"
}

apex_inline() {
  local file="$WORK/inline.apex"
  printf '%s\n' "$1" >"$file"
  sf apex run -o "$ORG" -f "$file" >/dev/null
}

log_sum() {
  soql "SELECT RateLog__c FROM JobDescription__c WHERE ProcessorName__c = 'OverlapProbeProcessor'" |
    node -e '
      const r = JSON.parse(require("fs").readFileSync(0, "utf8")).result.records[0] || {};
      const log = r.RateLog__c || "";
      const sum = log.split(";").filter(Boolean).reduce((s, e) => s + Number(e.split(":")[1]), 0);
      console.log(sum);'
}

account_count() {
  soql "SELECT COUNT() FROM Account WHERE Name LIKE '${RUN_MARKER}%'" |
    node -e 'console.log(JSON.parse(require("fs").readFileSync(0, "utf8")).result.totalSize)'
}

duplicated_arguments() {
  soql "SELECT Name FROM Account WHERE Name LIKE '${RUN_MARKER}%'" |
    node -e '
      const records = JSON.parse(require("fs").readFileSync(0, "utf8")).result.records;
      const counts = {};
      for (const r of records) {
        const arg = r.Name.split(":")[1];
        counts[arg] = (counts[arg] || 0) + 1;
      }
      for (const [arg, n] of Object.entries(counts)) if (n > 1) console.log(arg + " x" + n);'
}

CLEANED=""
cleanup_org() {
  [[ -z "$CLEANED" ]] || return 0
  CLEANED="yes"
  apex_inline "ApexJobConfig__c orgConfig = ApexJobConfig__c.getOrgDefaults();
update as user new ApexJobConfig__c(Id = orgConfig.Id, Enabled__c = false);" \
    || echo "Could not disable the engine: disable it by hand or delete the throwaway org." >&2
  (cd "$WORK" && sf project delete source -o "$ORG" --no-prompt -m ApexTrigger:OverlapProbeSlowFinalizer -m ApexClass:OverlapProbeProcessor -w 20 >/dev/null 2>&1) \
    || echo "Could not remove the probe metadata: delete the throwaway org." >&2
}

# The lease fields exist only once the executor lease has landed; on older code the sample is skipped.
lease_supported() {
  sf sobject describe -o "$ORG" -s ApexJobConfig__c --json |
    node -e 'const d = JSON.parse(require("fs").readFileSync(0, "utf8")).result; process.exit(d.fields.some((f) => f.name === "ExecutorLeaseJobId__c") ? 0 : 1);'
}

# Inserts the wake-up request and, when the lease exists, samples it in the same transaction.
wake_up() {
  local file="$WORK/wake.apex" sample=""
  if lease_supported; then
    sample="System.debug(LoggingLevel.ERROR, 'LEASE_AT_WAKE=' + ApexJobConfig__c.getOrgDefaults().ExecutorLeaseJobId__c);"
  fi
  printf '%s\n' "ApexJobManager.request().forProcessor('OverlapProbeProcessor').payload('probe-${RUN_ID}-wake').save();" "$sample" >"$file"
  # the output echoes the source too: read the value from the USER_DEBUG line only
  sf apex run -o "$ORG" -f "$file" | grep 'USER_DEBUG' | grep -o 'LEASE_AT_WAKE=[^|]*' | head -1 || true
}

deploy_probe() {
  (cd "$WORK" && sf project deploy start "$@" -d force-app -o "$ORG" -w 20 --ignore-conflicts)
}

require_scratch_org "$ORG"
build_project

if [[ -n "$CHECK_ONLY" ]]; then
  deploy_probe --dry-run
  exit 0
fi

deploy_probe
# anonymous Apex runs as the user: without the admin permission set the engine fields are invisible
sf org assign permset -n AdminAsyncJob -o "$ORG" >/dev/null 2>&1 || echo "AdminAsyncJob not assigned (already assigned?)" >&2
trap 'cleanup_org; rm -rf "$WORK"' EXIT
sed "s/__RUN_ID__/${RUN_ID}/" "$HERE/setup.apex" >"$WORK/setup.apex"
sf apex run -o "$ORG" -f "$WORK/setup.apex" >/dev/null
sleep "$WAKE_UP_AFTER_SECONDS"
LEASE_AT_WAKE="$(wake_up)"
echo "Wake-up sample: ${LEASE_AT_WAKE:-no lease field (code before the executor lease)}"

sleep "$LOG_CHECK_AFTER_SECONDS"
LOGGED_ITEMS="$(log_sum)"
ACCOUNTS_AT_CHECK="$(account_count)"
echo "At ${LOG_CHECK_AFTER_SECONDS}s: logged items=${LOGGED_ITEMS}, accounts=${ACCOUNTS_AT_CHECK}"

sleep $((RUN_SECONDS - LOG_CHECK_AFTER_SECONDS))
echo "Executor jobs:"
soql "SELECT Id, Status, CreatedDate, CompletedDate FROM AsyncApexJob WHERE ApexClass.Name = 'AsyncApexJobExecutor' ORDER BY CreatedDate" |
  node -e 'for (const r of JSON.parse(require("fs").readFileSync(0, "utf8")).result.records) console.log([r.Id, r.Status, r.CreatedDate, r.CompletedDate].join(" "))'
DUPLICATES="$(duplicated_arguments)"
echo "Duplicated arguments: ${DUPLICATES:-none}"

cleanup_org

STATUS=0
if [[ "$LOGGED_ITEMS" != "$ACCOUNTS_AT_CHECK" ]]; then
  echo "RED: a rate-log entry was lost"
  STATUS=1
fi
if [[ -n "$DUPLICATES" ]]; then
  echo "RED: a request ran more than once"
  STATUS=1
fi
if [[ "$STATUS" -eq 0 && "$LEASE_AT_WAKE" == "LEASE_AT_WAKE=null" ]]; then
  echo "INCONCLUSIVE: no lease was held at the wake-up, so it missed the Finalizer window; run again"
  STATUS="$INCONCLUSIVE_STATUS"
fi
exit "$STATUS"
