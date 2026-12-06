#!/usr/bin/env bash
# Local mutation testing: mutates one engine class on a local aer server with apex-mutation-testing.
# Usage: run.sh <Class> <TestClass[,TestClass...]> | run.sh --all | run.sh --tests <TestClass>
# MUTATION_LINES=<from>-<to> mutates only that line range (a class that does not finish inside one free-plan server);
# --all reads it from an optional third column of targets.conf.
# MUTATION_ORG=<alias> runs the plugin against that scratch org instead of a local aer server (no server, login, Apex Mockery or parity copy).
# MUTATION_CONFIG=<file> replaces scripts/mutation/mutation.config.json, the plugin config whose skipPatterns leave logging and constant lines unmutated.
# A class whose every line is skipped by those patterns scores "n/a".
# MUTATION_GROUPING=1 passes --mutation-grouping to the plugin: one async test run per group of mutants with disjoint covering tests instead of one per mutant.
# MUTATION_TARGETS=<file> makes --all read that file instead of scripts/mutation/targets.conf.
# Every target ends with one status line: SCORE <label> <n|n/a>, REFUSED <label>: <msg> or FAILED <label>: <msg>.
# Exit: 0 run complete (survivors are listed, not a failure), 1 the baseline (or --tests) has a failing test on aer or on the MUTATION_ORG org,
#       2 usage, a missing tool, a setup error or a FAILED target (2 wins over 1 under --all), 130 interrupted.
set -euo pipefail

readonly AER_PORT="${AER_PORT:-8787}"
readonly BASELINE_ATTEMPTS="${BASELINE_ATTEMPTS:-2}"
readonly SERVER_READY_SECONDS="${SERVER_READY_SECONDS:-120}"
readonly MOCKERY_DIR="${MOCKERY_DIR:-}"
readonly OUT_DIR="${OUT_DIR:-}"
readonly MUTATION_LINES="${MUTATION_LINES:-}"
readonly MUTATION_ORG="${MUTATION_ORG:-}"
readonly MUTATION_GROUPING="${MUTATION_GROUPING:-}"
readonly MUTATION_CONFIG_OVERRIDE="${MUTATION_CONFIG:-}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
readonly HERE REPO_ROOT
readonly HARNESS="$HERE/harness.mjs"
readonly PARITY_CONF="$HERE/parity-gaps.conf"
readonly MUTATION_CONFIG="${MUTATION_CONFIG_OVERRIDE:-$HERE/mutation.config.json}"
readonly TARGETS_CONF="${MUTATION_TARGETS:-$HERE/targets.conf}"
readonly SEED_TOKEN='00D000000000000!local'
# sf keys a login by username: a username of its own keeps a concurrent aer server of another project from taking over this one's login.
readonly AER_USERNAME="async-processor-${AER_PORT}@aer.local"
readonly API_VERSION="68.0"
readonly PERMISSION_SET="AdminAsyncJob"
readonly MOCKERY_TAG="v3.0.0"
readonly MOCKERY_URL="https://github.com/scolladon/apex-mockery.git"
readonly REFUSAL="Original tests failed! Cannot proceed with mutation testing."
readonly READY_MARKER="listening on"
readonly ALL_SKIPPED="were excluded by --skip-patterns"
readonly NO_MUTABLE="but no mutable patterns found"
readonly USAGE_EXIT=2
readonly SCRATCH_GUARD="$REPO_ROOT/scripts/probes/finalizer-overlap/scratch-org-guard.sh"

SERVER_PID=""
SERVER_LOG=""
SERVED_DIR=""
MOCKERY_SRC=""
PROJECT_DIR=""
FAILURE_REASON=""
TEMP_DIRS=()
MADE_DIR=""

usage() {
  cat >&2 <<'USAGE'
Usage: run.sh <Class> <TestClass[,TestClass...]>
       run.sh --all
       run.sh --tests <TestClass>
Knobs: AER_PORT (8787), BASELINE_ATTEMPTS (2), SERVER_READY_SECONDS (120), MOCKERY_DIR (clone when unset), OUT_DIR (temp when unset)
       MUTATION_LINES (<from>-<to>: mutate only these lines; --all reads an optional third column of targets.conf)
       MUTATION_ORG (<alias>: a scratch org to mutate against; no aer server is started)
       MUTATION_GROUPING (1: pass --mutation-grouping to the plugin)
       MUTATION_CONFIG (<file>: the plugin config instead of scripts/mutation/mutation.config.json)
       MUTATION_TARGETS (<file>: the targets file --all reads instead of targets.conf)
USAGE
}

fail() {
  echo "run.sh: $*" >&2
  exit "$USAGE_EXIT"
}

# Sets MADE_DIR instead of printing: a command substitution would register the directory in a subshell, and on_exit would never remove it.
make_temp_dir() {
  MADE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aer-mutation.XXXXXX")" || return 1
  TEMP_DIRS+=("$MADE_DIR")
}

on_exit() {
  stop_server
  if ((${#TEMP_DIRS[@]})); then
    rm -rf "${TEMP_DIRS[@]}"
  fi
}

is_positive_integer() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]]
}

is_line_range() {
  [[ "$1" =~ ^([1-9][0-9]*)-([1-9][0-9]*)$ ]] && ((BASH_REMATCH[1] <= BASH_REMATCH[2]))
}

report_name() {
  local class="$1" lines="$2"
  [[ -z "$lines" ]] && { echo "$class"; return; }
  echo "$class:$lines"
}

report_dir() {
  local class="$1" lines="$2"
  [[ -z "$lines" ]] && { echo "$class"; return; }
  echo "$class-$lines"
}

org_mode() {
  [[ -n "$MUTATION_ORG" ]]
}

target_org() {
  org_mode && echo "$MUTATION_ORG" || echo "$AER_USERNAME"
}

require_tools() {
  local tool
  for tool in aer sf node; do
    org_mode && [[ "$tool" == aer ]] && continue
    command -v "$tool" >/dev/null 2>&1 || fail "$tool is required on PATH"
  done
  if ! org_mode && [[ -z "$MOCKERY_DIR" ]]; then
    command -v git >/dev/null 2>&1 || fail "git is required on PATH to clone Apex Mockery (or set MOCKERY_DIR)"
  fi
  sf apex mutation test run --help >/dev/null 2>&1 || fail "the apex-mutation-testing plugin is not installed (sf plugins install apex-mutation-testing@2.1.0)"
}

mockery_src() {
  if [[ -n "$MOCKERY_DIR" ]]; then
    [[ -d "$MOCKERY_DIR/force-app/src" ]] || return 1
    MOCKERY_SRC="$MOCKERY_DIR/force-app/src"
    return 0
  fi
  make_temp_dir || return 1
  git clone --quiet --depth 1 --branch "$MOCKERY_TAG" "$MOCKERY_URL" "$MADE_DIR" || return 1
  MOCKERY_SRC="$MADE_DIR/force-app/src"
}

port_is_free() {
  ! (exec 3<>"/dev/tcp/127.0.0.1/$AER_PORT") 2>/dev/null
}

find_test_file() {
  find "$1/apex-job/test" -name "$2.cls" | head -n 1
}

strip_parity_gaps() {
  local copy="$1" tests="$2" testClass method file
  local gaps
  gaps="$(node "$HARNESS" parity "$PARITY_CONF" "$tests")" || return 1
  while read -r testClass method; do
    [[ -n "$testClass" ]] || continue
    file="$(find_test_file "$copy" "$testClass")"
    [[ -n "$file" ]] || return 1
    node "$HARNESS" untest "$file" "$method" || return 1
  done <<<"$gaps"
}

served_source() {
  local tests="$1" gaps copy
  gaps="$(node "$HARNESS" parity "$PARITY_CONF" "$tests")" || return 1
  if [[ -z "$gaps" ]]; then
    SERVED_DIR="$REPO_ROOT"
    return 0
  fi
  make_temp_dir || return 1
  copy="$MADE_DIR"
  cp -R "$REPO_ROOT/apex-job" "$copy/" || return 1
  strip_parity_gaps "$copy" "$tests" || return 1
  SERVED_DIR="$copy"
}

wait_for_server() {
  local deadline=$((SECONDS + SERVER_READY_SECONDS))
  while true; do
    grep -q "$READY_MARKER" "$SERVER_LOG" && return 0
    kill -0 "$SERVER_PID" 2>/dev/null || return 1
    ((SECONDS < deadline)) || return 1
    sleep 1
  done
}

start_server() {
  port_is_free || { echo "run.sh: 127.0.0.1:$AER_PORT is already in use (set AER_PORT)" >&2; return 2; }
  make_temp_dir || return 2
  SERVER_LOG="$MADE_DIR/server.log"
  AER_SEED_SESSION_TOKEN="$SEED_TOKEN" aer server "$SERVED_DIR/apex-job/src" "$SERVED_DIR/apex-job/test" "$MOCKERY_SRC" \
    --addr "127.0.0.1:$AER_PORT" --api-version "$API_VERSION" -p "$PERMISSION_SET" --username "$AER_USERNAME" >"$SERVER_LOG" 2>&1 &
  SERVER_PID=$!
  wait_for_server || { echo "run.sh: aer server not ready: $(tail -n 3 "$SERVER_LOG")" >&2; return 2; }
}

stop_server() {
  if [[ -n "$SERVER_PID" ]] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  SERVER_PID=""
}

login() {
  SF_ACCESS_TOKEN="$SEED_TOKEN" sf org login access-token -r "http://127.0.0.1:$AER_PORT" --no-prompt >/dev/null 2>&1
}

prepare_project() {
  if [[ -n "$OUT_DIR" ]]; then
    mkdir -p "$OUT_DIR" || return 1
    PROJECT_DIR="$(cd "$OUT_DIR" && pwd)"
  else
    make_temp_dir || return 1
    PROJECT_DIR="$MADE_DIR"
  fi
  mkdir -p "$PROJECT_DIR/force-app" || return 1
  printf '{"packageDirectories":[{"path":"force-app","default":true}],"sourceApiVersion":"%s"}\n' "$API_VERSION" >"$PROJECT_DIR/sfdx-project.json"
}

# Records why a target failed so mutate_class can print it on the target's FAILED line.
fail_with() {
  FAILURE_REASON="$(printf '%s' "$*" | tr '\n' ' ')"
}

# The plugin runs from the temporary project, so a relative MUTATION_CONFIG must be made absolute.
config_path() {
  echo "$(cd "$(dirname "$MUTATION_CONFIG")" && pwd)/$(basename "$MUTATION_CONFIG")"
}

plugin_run() {
  local class="$1" tests="$2" json="$3" lines="$4" status=0 dir
  local range=() grouping=()
  dir="$(report_dir "$class" "$lines")"
  [[ -z "$lines" ]] || range=(-l "$lines")
  [[ -z "$MUTATION_GROUPING" ]] || grouping=(--mutation-grouping)
  mkdir -p "$PROJECT_DIR/$dir" || return 2
  (cd "$PROJECT_DIR" && sf apex mutation test run -o "$(target_org)" -c "$class" -t "$tests" -r "$dir" --config-file "$(config_path)" ${range[@]+"${range[@]}"} ${grouping[@]+"${grouping[@]}"} --json) >"$json" 2>"$json.err" || status=$?
  [[ -s "$json" ]] || { fail_with "the plugin printed nothing (exit $status): $(tail -n 3 "$json.err")"; return 2; }
}

report_class() {
  local class="$1" score="$2" lines="$3" dir
  dir="$(report_dir "$class" "$lines")"
  echo "SCORE $(report_name "$class" "$lines") $score"
  echo "REPORT $PROJECT_DIR/$dir/index.html"
  node "$HARNESS" survivors "$PROJECT_DIR/$dir/index.html"
}

classify_failure() {
  grep -qF "$REFUSAL" "$1" && return 1
  grep -qF "$ALL_SKIPPED" "$1" && return 3
  grep -qF "$NO_MUTABLE" "$1" && return 3
  fail_with "$(cat "$1")"
  return 2
}

prepare_target() {
  org_mode && return 0
  start_server || return 2
  login || { fail_with "cannot log in to the local aer server"; return 2; }
}

report_not_applicable() {
  echo "SCORE $(report_name "$1" "$2") n/a"
}

attempt_class() {
  local class="$1" tests="$2" lines="$3" json score status=0
  prepare_target || return 2
  json="$PROJECT_DIR/$(report_dir "$class" "$lines").json"
  plugin_run "$class" "$tests" "$json" "$lines" || return 2
  stop_server
  score="$(node "$HARNESS" score "$json" 2>"$json.msg")" || {
    classify_failure "$json.msg" || status=$?
    ((status == 3)) && { report_not_applicable "$class" "$lines"; return 0; }
    return "$status"
  }
  report_class "$class" "$score" "$lines" || { fail_with "cannot read the mutation report"; return 2; }
}

refusal_message() {
  cat "$1.msg"
}

report_failure() {
  local class="$1" lines="$2" status="$3"
  ((status == USAGE_EXIT)) || return 0
  echo "FAILED $(report_name "$class" "$lines"): ${FAILURE_REASON:-exit code $status}"
}

mutate_class() {
  local class="$1" tests="$2" lines="${3:-}" attempt status=0 json
  org_mode && SERVED_DIR="$REPO_ROOT" || served_source "$tests" || fail "cannot build the served source for $tests"
  prepare_project || fail "cannot prepare the temporary project"
  for ((attempt = 1; attempt <= BASELINE_ATTEMPTS; attempt++)); do
    status=0
    FAILURE_REASON=""
    attempt_class "$class" "$tests" "$lines" || status=$?
    stop_server
    ((status == 1)) || { report_failure "$class" "$lines" "$status"; return "$status"; }
  done
  json="$PROJECT_DIR/$(report_dir "$class" "$lines").json"
  echo "REFUSED $(report_name "$class" "$lines"): $(refusal_message "$json")"
  return 1
}

run_tests() {
  local test_class="$1" json status=0
  ! org_mode || fail "--tests runs on a local aer server only; unset MUTATION_ORG"
  SERVED_DIR="$REPO_ROOT"
  prepare_project || fail "cannot prepare the temporary project"
  start_server || return 2
  login || { echo "run.sh: cannot log in to the local aer server" >&2; return 2; }
  json="$PROJECT_DIR/tests-$test_class.json"
  (cd "$PROJECT_DIR" && sf apex run test -o "$AER_USERNAME" -n "$test_class" -y -w 5 --json) >"$json" 2>/dev/null || status=$?
  stop_server
  [[ -s "$json" ]] || { echo "run.sh: the test run printed nothing (exit $status)" >&2; return 2; }
  report_failures "$json"
}

report_failures() {
  local failures
  failures="$(node "$HARNESS" failing "$1")" || return 2
  [[ -z "$failures" ]] && return 0
  echo "$failures"
  return 1
}

run_all() {
  local class tests lines status worst=0
  while read -r class tests lines; do
    [[ -z "$class" || "$class" == \#* ]] && continue
    status=0
    if [[ -n "$lines" ]] && ! is_line_range "$lines"; then
      echo "FAILED $class: bad line range $lines in $TARGETS_CONF"
      ((USAGE_EXIT > worst)) && worst=$USAGE_EXIT
      continue
    fi
    mutate_class "$class" "$tests" "$lines" || status=$?
    ((status > worst)) && worst=$status
  done <"$TARGETS_CONF"
  return "$worst"
}

validate_knobs() {
  is_positive_integer "$AER_PORT" || fail "AER_PORT must be a positive integer"
  is_positive_integer "$BASELINE_ATTEMPTS" || fail "BASELINE_ATTEMPTS must be a positive integer"
  is_positive_integer "$SERVER_READY_SECONDS" || fail "SERVER_READY_SECONDS must be a positive integer"
  [[ -z "$MUTATION_GROUPING" || "$MUTATION_GROUPING" == 1 ]] || fail "MUTATION_GROUPING must be empty or 1"
  [[ -f "$MUTATION_CONFIG" ]] || fail "MUTATION_CONFIG must be an existing file"
  [[ -f "$TARGETS_CONF" ]] || fail "MUTATION_TARGETS must be an existing file"
  [[ -z "$MUTATION_LINES" ]] || is_line_range "$MUTATION_LINES" || fail "MUTATION_LINES must be <from>-<to> with 1 <= from <= to"
}

dispatch() {
  case "${1:-}" in
    --all) run_all ;;
    --tests) run_tests "$2" ;;
    *) mutate_class "$1" "$2" "$MUTATION_LINES" ;;
  esac
}

main() {
  local mode="${1:-}"
  case "$mode" in
    --all) (($# == 1)) || { usage; exit "$USAGE_EXIT"; } ;;
    --tests) (($# == 2)) || { usage; exit "$USAGE_EXIT"; } ;;
    *) (($# == 2)) || { usage; exit "$USAGE_EXIT"; } ;;
  esac
  validate_knobs
  require_tools
  if org_mode; then
    # shellcheck source-path=SCRIPTDIR source=../probes/finalizer-overlap/scratch-org-guard.sh
    source "$SCRATCH_GUARD"
    require_scratch_org "$MUTATION_ORG"
  else
    mockery_src || fail "cannot get Apex Mockery (MOCKERY_DIR must hold force-app/src)"
  fi
  dispatch "$@"
}

trap on_exit EXIT
trap 'exit 130' INT TERM
main "$@"
