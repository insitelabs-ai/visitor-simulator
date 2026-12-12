#!/usr/bin/env bash
# Visitor Simulator: runs a suite and waits for its verdict, for CI (the GitHub Action of this repository uses it; it also runs
# on its own in any CI with bash, curl and jq).
# Exit code: 0 the suite passed, 1 it failed or is incomplete, 2 it could not be run or the wait timed out.
# Settings (environment):
#   VS_API_KEY          API key with "Read and start tests" access (keep it in the CI secrets)
#   VS_SITE_ID          site id (GET /v1/sites, or the address of the site's page in the Insite AI portal)
#   VS_SUITE_ID         suite id (GET /v1/sites/{siteId}/suites)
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
[ -n "${VS_SUITE_ID:-}" ] || fail "Set VS_SUITE_ID (the suite-id input)."
timeout_minutes="${VS_TIMEOUT_MINUTES:-30}"
auth=(-H "Authorization: Bearer ${VS_API_KEY}")

out() { if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "$1=$2" >> "$GITHUB_OUTPUT"; fi; }

# Start the suite. A suite runs once at a time: 409 means it is running already, so wait for that run.
response=$(curl -sS -X POST "${auth[@]}" -w $'\n%{http_code}' "${api}/v1/sites/${VS_SITE_ID}/suites/${VS_SUITE_ID}/runs")
status_code=${response##*$'\n'}
body=${response%$'\n'*}
case "$status_code" in
  202)
    run_id=$(jq -r '.id' <<<"$body")
    echo "Suite run ${run_id} started: $(jq -r '.testsStarted' <<<"$body") tests, $(jq -r '.testsNotStarted' <<<"$body") not started."
    ;;
  409)
    run_id=$(curl -sS "${auth[@]}" "${api}/v1/sites/${VS_SITE_ID}/suites/${VS_SUITE_ID}/runs?limit=1" | jq -r '.runs[0].id')
    echo "The suite is running already; waiting for run ${run_id}."
    ;;
  *)
    fail "The suite was not started (HTTP ${status_code}): $(jq -r '.error.message // .' <<<"$body" 2>/dev/null || echo "$body")"
    ;;
esac
out run-id "$run_id"

# Wait for the verdict. Each request waits on the server up to 30 seconds.
deadline=$(( $(date +%s) + timeout_minutes * 60 ))
while true; do
  run=$(curl -sS "${auth[@]}" "${api}/v1/sites/${VS_SITE_ID}/suite-runs/${run_id}?wait=30" || true)
  status=$(jq -r '.status // empty' <<<"$run" 2>/dev/null || true)
  if [ "$status" = "completed" ]; then break; fi
  if [ "$(date +%s)" -ge "$deadline" ]; then
    fail "No verdict after ${timeout_minutes} minutes."
  fi
  # Not running (an error answer): do not ask in a tight loop.
  if [ "$status" != "running" ]; then sleep 10; fi
done

passed=$(jq -r '.passed' <<<"$run")
verdict=$(jq -r '.verdict' <<<"$run")
report_url=$(jq -r '.reportUrl // empty' <<<"$run")
echo "Suite \"$(jq -r '.suiteName' <<<"$run")\": ${verdict}"
jq -r '.tests[] | "  \(.verdict)\t\(.name)\(if (.reasons | length) > 0 then " (" + (.reasons | join(", ")) + ")" else "" end)\(if .reportUrl then "\n    " + .reportUrl else "" end)"' <<<"$run"
echo "Runs in the app: ${report_url}"

# A Markdown summary: the job summary in GitHub Actions, and the body of the pull request comment.
summary_file="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/visitor-simulator-summary.md"
{
  echo "### Visitor Simulator: $(jq -r '.suiteName' <<<"$run")"
  echo
  if [ "$passed" = "true" ]; then echo "**Passed**"; else echo "**Not passed** (${verdict})"; fi
  echo
  echo "| Result | Test | Why | Report |"
  echo "|---|---|---|---|"
  jq -r '.tests[] | "| \(.verdict) | \(.name | gsub("\\|"; "\\|")) | \((.reasons // []) | join(", ") | gsub("\\|"; "\\|")) | \(if .reportUrl then "[Open](" + .reportUrl + ")" else "" end) |"' <<<"$run"
  if [ -n "$report_url" ]; then echo; echo "[All runs in the app](${report_url})"; fi
} > "$summary_file"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$summary_file" >> "$GITHUB_STEP_SUMMARY"; fi
out passed "$passed"
out verdict "$verdict"
out report-url "$report_url"
out summary-file "$summary_file"

if [ "$passed" = "true" ]; then
  annotate notice "Suite passed. Report: ${report_url}"
  exit 0
fi
annotate error "Suite not passed (${verdict}). Report: ${report_url}"
exit 1
