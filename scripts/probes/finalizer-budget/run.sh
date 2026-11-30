#!/usr/bin/env bash
# Probe: a trigger spends the Finalizer's DML budget; are the results still recorded?
# Usage: run.sh <org> | run.sh --check <org>
set -euo pipefail

readonly API_VERSION="68.0"
readonly HOP_SECONDS="${HOP_SECONDS:-50}"
readonly REQUEST_COUNT=10
readonly CONTROL_LEFT_STATEMENTS=2
readonly STARVED_LEFT_STATEMENTS=1
readonly INCONCLUSIVE_STATUS=3
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HERE
# shellcheck source-path=SCRIPTDIR source=../finalizer-overlap/scratch-org-guard.sh
source "$HERE/../finalizer-overlap/scratch-org-guard.sh"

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
  for class in BudgetProbe BudgetProbeProcessor; do
    cp "$HERE/$class.cls" "$classes/"
    write_meta ApexClass "$classes/$class.cls-meta.xml"
  done
  cp "$HERE/BudgetProbeEater.trigger" "$triggers/"
  write_meta ApexTrigger "$triggers/BudgetProbeEater.trigger-meta.xml"
}

deploy_probe() {
  (cd "$WORK" && sf project deploy start "$@" -d force-app -o "$ORG" -w 20 --ignore-conflicts)
}

apex_inline() {
  local file="$WORK/inline.apex"
  printf '%s\n' "$1" >"$file"
  sf apex run -o "$ORG" -f "$file" >/dev/null
}

CLEANED=""
cleanup_org() {
  [[ -z "$CLEANED" ]] || return 0
  CLEANED="yes"
  apex_inline "ApexJobConfig__c orgConfig = ApexJobConfig__c.getOrgDefaults();
update as user new ApexJobConfig__c(Id = orgConfig.Id, Enabled__c = false);" \
    || echo "Could not disable the engine: disable it by hand or delete the throwaway org." >&2
  (cd "$WORK" && sf project delete source -o "$ORG" --no-prompt -m ApexTrigger:BudgetProbeEater -m ApexClass:BudgetProbe -m ApexClass:BudgetProbeProcessor -w 20 >/dev/null 2>&1) \
    || echo "Could not remove the probe metadata: delete the throwaway org." >&2
}

# left = DML statements the trigger leaves to the engine inside the Finalizer
start_scenario() {
  local run="$1" left="$2"
  apex_inline "delete as user [SELECT Id FROM JobRequest__c WHERE JobDescription__r.ProcessorName__c = 'BudgetProbeProcessor' WITH USER_MODE];
List<Account> anchors = [SELECT Id FROM Account WHERE Name = 'BudgetProbe:anchor' WITH USER_MODE];
Account anchor = anchors.isEmpty() ? new Account(Name = 'BudgetProbe:anchor') : anchors[0];
anchor.NumberOfEmployees = ${left};
upsert as user anchor;
upsert as user new JobDescription__c(ProcessorName__c = 'BudgetProbeProcessor', Name = 'BudgetProbe', Enabled__c = true, MaxExecutionsPerMinute__c = 0, MaxChunkSize__c = -1, ConsecutiveFailures__c = 0, KillBackoffUntil__c = null, RateLog__c = null) JobDescription__c.ProcessorName__c;
ApexJobConfig__c current = ApexJobConfig__c.getOrgDefaults();
ApexJobConfig__c engineSwitch = current.Id == null ? new ApexJobConfig__c(SetupOwnerId = UserInfo.getOrganizationId()) : new ApexJobConfig__c(Id = current.Id);
engineSwitch.Enabled__c = true;
upsert as user engineSwitch;
for (Integer i = 0; i < ${REQUEST_COUNT}; i++) { ApexJobManager.request().forProcessor('BudgetProbeProcessor').payload('${run}-' + i).save(); }"
}

stop_engine() {
  apex_inline "update as user new ApexJobConfig__c(Id = ApexJobConfig__c.getOrgDefaults().Id, Enabled__c = false);"
}

records_json() {
  sf data query -o "$ORG" --json -q "$1" >"$WORK/$2.json"
}

# Prints "<side effects> <unrecorded> <duplicates>": unrecorded = a request that produced its side effect
# but is still READY at attempt 0 (requests no hop has reached yet are not counted).
outcome() {
  local run="$1"
  records_json "SELECT Name FROM Account WHERE Name LIKE 'BudgetProbe:${run}-%'" accounts
  records_json "SELECT Argument__c, AttemptNumber__c FROM JobRequest__c WHERE JobDescription__r.ProcessorName__c = 'BudgetProbeProcessor' AND Status__c = 'READY'" requests
  node -e '
    const read = (f) => JSON.parse(require("fs").readFileSync(f, "utf8")).result.records;
    const ran = read(process.argv[1]).map((a) => a.Name.slice("BudgetProbe:".length));
    const ranOnce = new Set(ran);
    const unrecorded = read(process.argv[2]).filter((r) => !r.AttemptNumber__c && ranOnce.has(JSON.parse(r.Argument__c)));
    console.log(ran.length + " " + unrecorded.length + " " + (ran.length - ranOnce.size));' "$WORK/accounts.json" "$WORK/requests.json"
}

run_scenario() {
  local left="$1" run
  run="budget-$(date +%s)"
  start_scenario "$run" "$left"
  sleep "$HOP_SECONDS"
  outcome "$run"
  stop_engine
  sleep 20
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

read -r CONTROL_EFFECTS CONTROL_UNRECORDED CONTROL_DUPLICATES <<<"$(run_scenario "$CONTROL_LEFT_STATEMENTS")"
echo "Control (${CONTROL_LEFT_STATEMENTS} statements left): side effects=${CONTROL_EFFECTS}, unrecorded=${CONTROL_UNRECORDED}, duplicates=${CONTROL_DUPLICATES}"
read -r STARVED_EFFECTS STARVED_UNRECORDED STARVED_DUPLICATES <<<"$(run_scenario "$STARVED_LEFT_STATEMENTS")"
echo "Starved (${STARVED_LEFT_STATEMENTS} statement left): side effects=${STARVED_EFFECTS}, unrecorded=${STARVED_UNRECORDED}, duplicates=${STARVED_DUPLICATES}"

cleanup_org

if [[ "$CONTROL_EFFECTS" == "0" || "$CONTROL_UNRECORDED" != "0" || "$CONTROL_DUPLICATES" != "0" || "$STARVED_EFFECTS" == "0" ]]; then
  echo "INCONCLUSIVE: a scenario ran nothing, or the control lost results; run again"
  exit "$INCONCLUSIVE_STATUS"
fi
if [[ "$STARVED_UNRECORDED" != "0" || "$STARVED_DUPLICATES" != "0" ]]; then
  echo "RED: the starved Finalizer rolled back; requests that ran stay READY at attempt 0 and re-run"
  exit 1
fi
echo "GREEN: the starved Finalizer kept its results"
