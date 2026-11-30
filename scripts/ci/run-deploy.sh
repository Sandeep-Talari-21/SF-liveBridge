#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# run-deploy.sh — run `sf project deploy validate|start` and print a readable
# summary (status, components, Apex tests, coverage problems).
#
# Usage:  scripts/ci/run-deploy.sh <validate|start> [sf project deploy flags...]
#
# Outputs (when running in GitHub Actions):
#   deploy_id=<Salesforce deploy/validation Id>   → $GITHUB_OUTPUT
#   a summary table                                → $GITHUB_STEP_SUMMARY
# Exit code: same as the sf command (non-zero = failed).
# ─────────────────────────────────────────────────────────────────────────────
set -uo pipefail

ACTION="${1:?usage: run-deploy.sh <validate|start> [flags...]}"
shift

RESULT_FILE="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/sf-deploy-result.json"

echo "▶ sf project deploy $ACTION $*"
echo "  (this can take a few minutes while Salesforce deploys and runs Apex tests)"
sf project deploy "$ACTION" "$@" --json > "$RESULT_FILE"
RC=$?

# Successful runs put details under .result; failures put a message under .message.
DEPLOY_ID=$(jq -r '.result.id // .data.deployId // empty' "$RESULT_FILE")
STATUS=$(jq -r '.result.status // "Failed"' "$RESULT_FILE")
TESTS_RUN=$(jq -r '.result.details.runTestResult.numTestsRun // .result.numberTestsCompleted // 0' "$RESULT_FILE")
TESTS_FAILED=$(jq -r '.result.details.runTestResult.numFailures // .result.numberTestErrors // 0' "$RESULT_FILE")
COMPONENTS=$(jq -r '.result.numberComponentsDeployed // 0' "$RESULT_FILE")

echo
echo "════════════════ Result ════════════════"
echo "Status        : $STATUS"
echo "Deploy ID     : ${DEPLOY_ID:-n/a}"
echo "Components    : $COMPONENTS"
echo "Apex tests    : $TESTS_RUN run, $TESTS_FAILED failed"

# Component errors (e.g. compile errors)
jq -r '
  [.result.details.componentFailures // empty] | flatten | .[]
  | "✘ COMPONENT \(.componentType) \(.fullName): \(.problem)"' "$RESULT_FILE"

# Apex test failures
jq -r '
  [.result.details.runTestResult.failures // empty] | flatten | .[]
  | "✘ TEST \(.name).\(.methodName): \(.message)"' "$RESULT_FILE"

# Overall error message (coverage below 75%, auth problems, ...)
if [[ $RC -ne 0 ]]; then
  echo
  echo "Error: $(jq -r '.message // "unknown error"' "$RESULT_FILE")"
fi
echo "════════════════════════════════════════"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "deploy_id=$DEPLOY_ID" >> "$GITHUB_OUTPUT"
fi

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "### Salesforce \`$ACTION\` — $([[ $RC -eq 0 ]] && echo '✅ succeeded' || echo '❌ failed')"
    echo
    echo "| Item | Value |"
    echo "|---|---|"
    echo "| Status | $STATUS |"
    echo "| Deploy ID | \`${DEPLOY_ID:-n/a}\` |"
    echo "| Components | $COMPONENTS |"
    echo "| Apex tests | $TESTS_RUN run, $TESTS_FAILED failed |"
    if [[ $RC -ne 0 ]]; then
      echo
      echo '```'
      jq -r '.message // "unknown error"' "$RESULT_FILE"
      echo '```'
    fi
  } >> "$GITHUB_STEP_SUMMARY"
fi

exit $RC
