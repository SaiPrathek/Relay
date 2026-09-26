#!/bin/bash
# Dev-only test fixture: redraws a terminal screen that looks like a long-running
# Claude Code agent task, in timed phases, so Relay can be pointed at this window
# and its tracking checked against a known ground-truth sequence of headline/status
# changes. Not part of the shipped app. See docs/research/LOG.md for the run this
# produced.

set -o pipefail

TASK="Refactor auth module"
START=$(date +%s)

declare -a PHASES=(
  "Reading codebase|Step 1/6|files scanned: 0"
  "Reading codebase|Step 1/6|files scanned: 42"
  "Planning changes|Step 2/6|plan: 3 files, 2 tests"
  "Editing files|Step 3/6|files changed: 1"
  "Editing files|Step 3/6|files changed: 3"
  "Running tests|Step 4/6|12 passed, 2 failed"
  "Fixing failures|Step 5/6|files changed: 4"
  "Running tests|Step 4/6 (retry)|14 passed, 0 failed"
  "Done|Step 6/6|all tests passing"
)

declare -a CHATTER=(
  "> reading Sources/Auth/TokenStore.swift"
  "> reading Sources/Auth/SessionManager.swift"
  "> grep -r \"legacyToken\" Sources/"
  "> editing Sources/Auth/TokenStore.swift"
  "> editing Tests/AuthTests/TokenStoreTests.swift"
  "> swift test --filter AuthTests"
  "  FAIL: testExpiredTokenIsRejected"
  "  FAIL: testRefreshTokenRotates"
  "> editing Sources/Auth/TokenStore.swift"
  "> swift test --filter AuthTests"
  "  PASS: testExpiredTokenIsRejected"
  "  PASS: testRefreshTokenRotates"
)

PHASE_SECONDS=28
CHATTER_EVERY=3

draw_header() {
  local headline="$1" step="$2" fact="$3"
  local elapsed=$(( $(date +%s) - START ))
  clear
  echo "Claude Code — ${TASK}"
  echo "=================================================================="
  printf "Status: %-28s %s\n" "$headline" "$step"
  printf "        %-28s elapsed: %ds\n" "$fact" "$elapsed"
  echo "=================================================================="
  echo
}

chatter_idx=0
phase_idx=0
total_phases=${#PHASES[@]}

for entry in "${PHASES[@]}"; do
  IFS='|' read -r headline step fact <<< "$entry"
  phase_idx=$((phase_idx + 1))
  phase_end=$(( $(date +%s) + PHASE_SECONDS ))
  log=()
  while [ "$(date +%s)" -lt "$phase_end" ]; do
    draw_header "$headline" "$step" "$fact"
    for line in "${log[@]}"; do echo "$line"; done
    sleep "$CHATTER_EVERY"
    if [ $chatter_idx -lt ${#CHATTER[@]} ] && [ $((RANDOM % 2)) -eq 0 ]; then
      log+=("${CHATTER[$chatter_idx]}")
      chatter_idx=$((chatter_idx + 1))
      if [ ${#log[@]} -gt 8 ]; then log=("${log[@]:1}"); fi
    fi
  done
done

draw_header "Done" "Step 6/6" "all tests passing"
echo "Task finished in $(( $(date +%s) - START ))s."
echo
echo "Ground truth phase sequence (for comparing against Relay's timeline):"
for entry in "${PHASES[@]}"; do echo "  - $entry"; done
