#!/usr/bin/env bash
# Probe: does a duplicate signature outlive an abort of the job that carried it.
# Usage: abort-signature.sh <org>
set -euo pipefail

readonly WATCHER_DELAY_MINUTES=5
readonly FIRST_CONTROL_DELAY_MINUTES=4
readonly RUNS="${RUNS:-3}"
readonly RETRY_EVERY_SECONDS="${RETRY_EVERY_SECONDS:-30}"
readonly RETRY_FOR_SECONDS="${RETRY_FOR_SECONDS:-600}"
readonly PROOF_THRESHOLD=2
readonly MARKER="ABORT_PROBE"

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
trap 'rm -rf "$WORK"' EXIT

# try_enqueue runs in command substitutions (subshells), so created ids go to a file, not an array
CREATED_IDS_FILE="$WORK/created.ids"
readonly CREATED_IDS_FILE
: >"$CREATED_IDS_FILE"

# Same signature construction as the spawner's submit, minus its catch of
# DuplicateMessageException: the probe must observe the exception.
enqueue_apex() {
  cat <<APEX
AsyncOptions options = new AsyncOptions();
options.MinimumQueueableDelayInMinutes = $1;
options.DuplicateSignature = QueueableDuplicateSignature.Builder().addInteger($1).addString('AsyncApexJobExecutor').build();
try {
  Id jobId = System.enqueueJob(new AsyncApexJobExecutor(), options);
  System.debug(LoggingLevel.ERROR, '${MARKER} ENQUEUED ' + jobId);
} catch (System.DuplicateMessageException e) {
  System.debug(LoggingLevel.ERROR, '${MARKER} DUPLICATE');
}
APEX
}

run_apex() {
  local file="$WORK/step.apex" out="$WORK/step.out"
  printf '%s\n' "$1" >"$file"
  sf apex run -o "$ORG" -f "$file" >"$out"
  # the output echoes the source too: read the marker from the USER_DEBUG line only
  grep 'USER_DEBUG' "$out" | grep -o "${MARKER} .*" || true
}

# Prints "ENQUEUED <id>" or "DUPLICATE"; records the id for the final abort.
try_enqueue() {
  local result
  result="$(run_apex "$(enqueue_apex "$1")")"
  case "$result" in
    "${MARKER} ENQUEUED "*) echo "${result##* }" >>"$CREATED_IDS_FILE"; echo "ENQUEUED ${result##* }" ;;
    "${MARKER} DUPLICATE") echo "DUPLICATE" ;;
    *) echo "Unexpected probe output: '${result}'" >&2; exit 1 ;;
  esac
}

abort_job() {
  [[ "$1" =~ ^[a-zA-Z0-9]{15,18}$ ]] || { echo "Invalid job id: $1" >&2; exit 1; }
  run_apex "System.abortJob('$1');" >/dev/null
}

job_status() {
  sf data query -o "$ORG" --json -q "SELECT Status FROM AsyncApexJob WHERE Id = '$1'" |
    node -e 'console.log((JSON.parse(require("fs").readFileSync(0, "utf8")).result.records[0] || {}).Status)'
}

# Retries the Watcher signature until it is accepted; prints the seconds waited.
wait_for_signature_release() {
  local waited=0 result
  while ((waited <= RETRY_FOR_SECONDS)); do
    result="$(try_enqueue "$WATCHER_DELAY_MINUTES")"
    if [[ "$result" == ENQUEUED* ]]; then
      echo "$waited"
      return 0
    fi
    sleep "$RETRY_EVERY_SECONDS"
    waited=$((waited + RETRY_EVERY_SECONDS))
  done
  echo "never"
}

abort_created_jobs() {
  local id
  while read -r id; do
    abort_job "$id"
  done <"$CREATED_IDS_FILE"
  : >"$CREATED_IDS_FILE"
}

THREW_RUNS=0
CONTROL_OK_RUNS=0
for run in $(seq 1 "$RUNS"); do
  echo "== Run ${run}/${RUNS}"
  echo "Step 1: waiting for the Watcher signature to be free"
  released_after="$(wait_for_signature_release)"
  [[ "$released_after" != "never" ]] || { echo "Signature never freed before the run: not a clean start" >&2; exit 1; }
  first_id="$(tail -n 1 "$CREATED_IDS_FILE")"
  echo "Step 1: enqueued ${first_id} (signature free after ${released_after}s)"

  abort_job "$first_id"
  status="$(job_status "$first_id")"
  echo "Step 2: ${first_id} status after abort: ${status}"
  [[ "$status" == "Aborted" ]] || echo "Step 2: expected Aborted" >&2

  second="$(try_enqueue "$WATCHER_DELAY_MINUTES")"
  echo "Step 3: immediate enqueue with the same signature: ${second}"
  if [[ "$second" == "DUPLICATE" ]]; then
    THREW_RUNS=$((THREW_RUNS + 1))
    echo "Step 3: first success after $(wait_for_signature_release)s"
  fi

  control_delay=$((FIRST_CONTROL_DELAY_MINUTES - run + 1))
  control="$(try_enqueue "$control_delay")"
  echo "Step 4: control with delay ${control_delay}: ${control}"
  [[ "$control" == ENQUEUED* ]] && CONTROL_OK_RUNS=$((CONTROL_OK_RUNS + 1))

  abort_created_jobs
  echo "Step 5: jobs created by the run aborted"
done

echo "Step 3 threw in ${THREW_RUNS}/${RUNS} runs; control succeeded in ${CONTROL_OK_RUNS}/${RUNS} runs"
if ((THREW_RUNS >= PROOF_THRESHOLD && CONTROL_OK_RUNS == RUNS)); then
  echo "PROVEN"
else
  echo "NOT PROVEN"
fi
