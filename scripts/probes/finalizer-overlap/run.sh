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
  soql "SELECT COUNT() FROM Account WHERE Name LIKE '${MARKER}%'" |
    node -e 'console.log(JSON.parse(require("fs").readFileSync(0, "utf8")).result.totalSize)'
}

duplicated_arguments() {
  soql "SELECT Name FROM Account WHERE Name LIKE '${MARKER}%'" |
    node -e '
      const records = JSON.parse(require("fs").readFileSync(0, "utf8")).result.records;
      const counts = {};
      for (const r of records) {
        const arg = r.Name.split(":")[1];
        counts[arg] = (counts[arg] || 0) + 1;
      }
      for (const [arg, n] of Object.entries(counts)) if (n > 1) console.log(arg + " x" + n);'
}

cleanup_org() {
  apex_inline "ApexJobConfig__c orgConfig = ApexJobConfig__c.getOrgDefaults();
update as user new ApexJobConfig__c(Id = orgConfig.Id, Enabled__c = false);"
  (cd "$WORK" && sf project delete source -o "$ORG" --no-prompt -d force-app -w 20 >/dev/null 2>&1) \
    || echo "Could not remove the probe metadata: delete the throwaway org." >&2
}

deploy_probe() {
  (cd "$WORK" && sf project deploy start "$@" -d force-app -o "$ORG" -w 20)
}

build_project

if [[ -n "$CHECK_ONLY" ]]; then
  deploy_probe --dry-run
  exit 0
fi

deploy_probe
sf apex run -o "$ORG" -f "$HERE/setup.apex" >/dev/null
sleep "$WAKE_UP_AFTER_SECONDS"
apex_inline "ApexJobManager.request().forProcessor('OverlapProbeProcessor').payload('probe-wake').save();"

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
exit "$STATUS"
