#!/usr/bin/env bash
# Sourced by the probes: refuse any org that is not a scratch org.
# A scratch org reports IsSandbox true with a trial expiration; a real sandbox has no trial
# expiration, and production and trial orgs are not sandboxes.

require_scratch_org() {
  local org="$1"
  sf data query -o "$org" --json -q "SELECT IsSandbox, TrialExpirationDate FROM Organization" |
    node -e '
      const org = JSON.parse(require("fs").readFileSync(0, "utf8")).result.records[0] || {};
      process.exit(org.TrialExpirationDate && org.IsSandbox ? 0 : 1);' || {
    echo "Refusing to run: '${org}' is not a scratch org. Use a throwaway scratch org." >&2
    exit 2
  }
}
