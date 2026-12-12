#!/usr/bin/env bash
# Visitor Simulator: runs a test again and waits for its result, for CI (the GitHub Action of this repository uses it with
# test-id; it also runs on its own in any CI with bash, curl and jq). Works on every plan: suites need Pro, a test does not.
# The test runs again with the same goal, visitors, device and start page, and spends one visit per visitor.
# Exit code: 0 passed, 1 not passed, 2 it could not be run or the wait timed out.
# Settings (environment):
#   VS_API_KEY          API key with "Read and start tests" access (keep it in the CI secrets)
#   VS_SITE_ID          site id (GET /v1/sites, or the address of the site's page in the Insite AI portal)
#   VS_TEST_ID          a finished test of the site to run again (GET /v1/sites/{siteId}/tests, or the test's report address)
#   VS_MIN_REACHED      optional: how many visitors must reach the goal; default all of them
#   VS_API_URL          optional, default https://vs-api.insiteai.app
#   VS_TIMEOUT_MINUTES  optional, default 30
# In GitHub Actions it also writes the outputs passed, verdict, run-id, report-url and summary-file, and a job summary.
set -euo pipefail

# In GitHub Actions the reason also goes to the run's annotations, so it shows on the run page and in the pull request checks.
annotate() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    local m="${2//\%/%25}"; m="${m//$'\r'/%0D}"; m="${m//$'\n'/%0A}"
    echo "::$1 title=Visitor Simulator::$m"
  fi
}
fail() { echo "$1" >&2; annotate error "$1"; exit 2; }

api="${VS_API_URL:-https://vs-api.insiteai.app}"
[ -n "${VS_API_KEY:-}" ] || fail "Set VS_API_KEY (the api-key input): an API key with \"Read and start tests\" access."
[ -n "${VS_SITE_ID:-}" ] || fail "Set VS_SITE_ID (the site-id input)."
[ -n "${VS_TEST_ID:-}" ] || fail "Set VS_TEST_ID (the test-id input)."
timeout_minutes="${VS_TIMEOUT_MINUTES:-30}"
min_reached="${VS_MIN_REACHED:-}"
if [ -n "$min_reached" ] && ! [[ "$min_reached" =~ ^[0-9]+$ ]]; then
  fail "min-reached must be a whole number."
fi
auth=(-H "Authorization: Bearer ${VS_API_KEY}")
# A GitHub job that is run again gets a new attempt number, so it starts a new test; within one attempt the test starts once.
idempotency=()
if [ -n "${GITHUB_RUN_ID:-}" ]; then
  idempotency=(-H "Idempotency-Key: gh-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT:-1}-${VS_TEST_ID}")
fi

out() { if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "$1=$2" >> "$GITHUB_OUTPUT"; fi; }

# Start the test again.
# ${idempotency[@]+...}: an empty array under set -u (bash 3.2 on macOS).
response=$(curl -sS -X POST "${auth[@]}" ${idempotency[@]+"${idempotency[@]}"} -w $'\n%{http_code}' "${api}/v1/sites/${VS_SITE_ID}/tests/${VS_TEST_ID}/repeat")
status_code=${response##*$'\n'}
body=${response%$'\n'*}
if [ "$status_code" != "202" ]; then
  fail "The test was not started (HTTP ${status_code}): $(jq -r '.error.message // .' <<<"$body" 2>/dev/null || echo "$body")"
fi
test_id=$(jq -r '.id' <<<"$body")
report_url=$(jq -r '.reportUrl // empty' <<<"$body")
echo "Test ${test_id} started: $(jq -r '.visitIds | length' <<<"$body") visitors."
out run-id "$test_id"
out report-url "$report_url"

# Wait for the result. Each request waits on the server up to 30 seconds.
deadline=$(( $(date +%s) + timeout_minutes * 60 ))
while true; do
  test=$(curl -sS "${auth[@]}" "${api}/v1/sites/${VS_SITE_ID}/tests/${test_id}?wait=30" || true)
  status=$(jq -r '.status // empty' <<<"$test" 2>/dev/null || true)
  if [ "$status" = "completed" ]; then break; fi
  if [ "$(date +%s)" -ge "$deadline" ]; then
    fail "No result after ${timeout_minutes} minutes. The test goes on; its report: ${report_url}"
  fi
  # Not queued or running (an error answer): do not ask in a tight loop.
  if [ "$status" != "running" ] && [ "$status" != "queued" ]; then sleep 10; fi
done

visits=$(jq -r '.summary.visits' <<<"$test")
reached=$(jq -r '.summary.reached' <<<"$test")
technical=$(jq -r '(.summary.technical // 0) + (.summary.cancelled // 0)' <<<"$test")
needed="${min_reached:-$visits}"
if [ "$needed" -gt "$visits" ]; then needed="$visits"; fi
# Incomplete: not passed, but visitors that ended for a technical reason (or were cancelled) could have made the difference.
if [ "$reached" -ge "$needed" ]; then verdict="passed"; passed="true"
elif [ $(( reached + technical )) -ge "$needed" ]; then verdict="incomplete"; passed="false"
else verdict="failed"; passed="false"; fi
report_url=$(jq -r '.reportUrl // empty' <<<"$test")
goal=$(jq -r '.goal.description' <<<"$test")

echo "Test \"${goal}\": ${verdict}, ${reached} of ${visits} visitors reached the goal (needed ${needed})."
jq -r '.visits[] | "  \(if .reached then "reached" else (.outcome // .state) end)\t\(.visitorName) (\(.device))\(if .ease then ", ease \(.ease.value) of \(.ease.of)" else "" end)"' <<<"$test"
echo "Report: ${report_url}"

# A Markdown summary: the job summary in GitHub Actions, and the body of the pull request comment.
summary_file="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/visitor-simulator-summary.md"
{
  echo "### Visitor Simulator: $(jq -r '.goal.description | gsub("\n"; " ")' <<<"$test")"
  echo
  if [ "$passed" = "true" ]; then echo "**Passed**"; else echo "**Not passed** (${verdict})"; fi
  echo
  echo "${reached} of ${visits} visitors reached the goal (needed ${needed})."
  echo
  echo "| Visitor | Device | Result | Ease | Summary |"
  echo "|---|---|---|---|---|"
  jq -r '.visits[] | "| \(.visitorName | gsub("\\|"; "\\|")) | \(.device) | \(if .reached then "reached" else (.outcome // .state) end) | \(if .ease then "\(.ease.value) of \(.ease.of)" else "" end) | \((.summary // "") | gsub("\n"; " ") | gsub("\\|"; "\\|") | if length > 200 then .[0:200] + "…" else . end) |"' <<<"$test"
  if [ -n "$report_url" ]; then echo; echo "[Report with every step and screenshot](${report_url})"; fi
} > "$summary_file"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$summary_file" >> "$GITHUB_STEP_SUMMARY"; fi
out passed "$passed"
out verdict "$verdict"
out report-url "$report_url"
out summary-file "$summary_file"

if [ "$passed" = "true" ]; then
  annotate notice "Passed: ${reached} of ${visits} visitors reached the goal. Report: ${report_url}"
  exit 0
fi
annotate error "Not passed (${verdict}): ${reached} of ${visits} visitors reached the goal, ${needed} needed. Report: ${report_url}"
exit 1
