#!/usr/bin/env bash
# Jira gate for the API regression workflow.
#
# 1. Fails if JIRA_EMAIL / JIRA_API_TOKEN are missing.
# 2. Verifies a real (non-anonymous) login via GET /rest/api/3/myself.
#    Jira can answer searches anonymously with 200 and 0 issues, so a search
#    result alone never proves the credentials work.
# 3. Searches GET /rest/api/3/search/jql with JIRA_JQL (all pages).
# 4. Writes the tickets with links to the run summary and sets outputs:
#      ticket_count=<n>   should_run=true|false
#
# Required env: JIRA_BASE_URL, JIRA_JQL, JIRA_EMAIL, JIRA_API_TOKEN
# Optional env: GITHUB_STEP_SUMMARY, GITHUB_OUTPUT (default: stdout / discarded)
set -euo pipefail

SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/stdout}"
OUTPUT="${GITHUB_OUTPUT:-/dev/null}"
BASE_URL="${JIRA_BASE_URL%/}"

fail() {
  echo "::error title=Jira gate::$1"
  {
    echo "### ❌ Jira gate failed"
    echo
    echo "$1"
  } >> "$SUMMARY"
  exit 1
}

[[ -n "${JIRA_BASE_URL:-}" ]] || fail "JIRA_BASE_URL is not set in the workflow."
[[ -n "${JIRA_JQL:-}" ]] || fail "JIRA_JQL is not set in the workflow."
[[ -n "${JIRA_EMAIL:-}" ]] || fail "Repository secret JIRA_EMAIL is not set (Settings → Secrets and variables → Actions)."
[[ -n "${JIRA_API_TOKEN:-}" ]] || fail "Repository secret JIRA_API_TOKEN is not set (Settings → Secrets and variables → Actions)."

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Credentials go to curl through a config file, not the command line.
auth="$(printf '%s:%s' "$JIRA_EMAIL" "$JIRA_API_TOKEN" | base64 | tr -d '\n')"
echo "::add-mask::$auth"
printf 'header = "Authorization: Basic %s"\n' "$auth" > "$tmp/auth.cfg"
chmod 600 "$tmp/auth.cfg"

# jira_get <path> <outfile> [curl args...]; prints the HTTP status (000 on network error).
jira_get() {
  local path="$1" out="$2"
  shift 2
  curl -sS --max-time 30 -K "$tmp/auth.cfg" -H 'Accept: application/json' \
    -o "$out" -w '%{http_code}' "$@" "$BASE_URL$path" 2>"$tmp/curl.err" || true
}

jira_errors() {
  jq -r '[.errorMessages[]?, (.errors // {} | to_entries[] | "\(.key): \(.value)"), .message?]
         | map(select(. != null and . != "")) | join("; ")' "$1" 2>/dev/null || true
}

# --- 1. Real login check -----------------------------------------------------
code="$(jira_get /rest/api/3/myself "$tmp/myself.json")"
case "$code" in
  200) ;;
  000) fail "Cannot reach Jira at $BASE_URL: $(cat "$tmp/curl.err")" ;;
  401|403) fail "Jira rejected the credentials (HTTP $code on /rest/api/3/myself). Check that JIRA_EMAIL is the email of the account that owns JIRA_API_TOKEN and that the token is valid. $(jira_errors "$tmp/myself.json")" ;;
  *) fail "Unexpected HTTP $code from /rest/api/3/myself. $(jira_errors "$tmp/myself.json")" ;;
esac

jq -e 'type == "object"' "$tmp/myself.json" >/dev/null 2>&1 \
  || fail "/rest/api/3/myself returned HTTP 200 but not a JSON user object; this is not an authenticated Jira session."

account_id="$(jq -r '.accountId // empty' "$tmp/myself.json")"
account_type="$(jq -r '.accountType // empty' "$tmp/myself.json")"
active="$(jq -r '.active // empty' "$tmp/myself.json")"
display_name="$(jq -r '.displayName // empty' "$tmp/myself.json")"
email="$(jq -r '.emailAddress // empty' "$tmp/myself.json")"

[[ -n "$account_id" ]] \
  || fail "Jira answered /rest/api/3/myself without an accountId: the request was treated as anonymous, not as a real login."
[[ "$account_type" == "atlassian" ]] \
  || fail "Jira login is not a regular user account (accountType='${account_type:-none}'). Use an API token of a normal Atlassian account."
[[ "$active" == "true" ]] \
  || fail "Jira account $account_id is not active."
if [[ -n "$email" && "${email,,}" != "${JIRA_EMAIL,,}" ]]; then
  fail "JIRA_EMAIL does not match the account Jira authenticated (got a different email). Use the email of the token owner."
fi
echo "Authenticated to Jira as $display_name ($account_id)."

# --- 2. Search (all pages) ---------------------------------------------------
: > "$tmp/issues.jsonl"
next_token=""
for page in $(seq 1 50); do
  args=(--get
    --data-urlencode "jql=$JIRA_JQL"
    --data-urlencode "fields=summary,status"
    --data-urlencode "maxResults=100")
  [[ -n "$next_token" ]] && args+=(--data-urlencode "nextPageToken=$next_token")

  code="$(jira_get /rest/api/3/search/jql "$tmp/page.json" "${args[@]}")"
  [[ "$code" == "200" ]] || fail "Jira search failed (HTTP $code on /rest/api/3/search/jql). $(jira_errors "$tmp/page.json")"
  jq -e '.issues | type == "array"' "$tmp/page.json" >/dev/null 2>&1 \
    || fail "Jira search returned HTTP 200 without an issues array."

  jq -c '.issues[]' "$tmp/page.json" >> "$tmp/issues.jsonl"
  next_token="$(jq -r 'if .isLast == true then "" else (.nextPageToken // "") end' "$tmp/page.json")"
  [[ -z "$next_token" ]] && break
  [[ "$page" == 50 ]] && fail "Jira search returned more than 50 pages; narrow JIRA_JQL."
done

count="$(wc -l < "$tmp/issues.jsonl" | tr -d ' ')"

# --- 3. Run summary and outputs ----------------------------------------------
{
  echo "### Jira gate"
  echo
  echo "Authenticated as **${display_name:-$account_id}**."
  echo
  echo '```'
  echo "$JIRA_JQL"
  echo '```'
  echo
  if [[ "$count" -gt 0 ]]; then
    echo "Found **$count** ticket(s), so the regression runs:"
    echo
    echo "| Ticket | Summary | Status |"
    echo "|---|---|---|"
    jq -r --arg base "$BASE_URL" '
      def cell: tostring | gsub("[\r\n]+"; " ") | gsub("\\|"; "\\|");
      "| [\(.key)](\($base)/browse/\(.key)) | \(.fields.summary // "" | cell) | \(.fields.status.name // "" | cell) |"
    ' "$tmp/issues.jsonl"
  else
    echo "No tickets found, so the regression is **skipped** for this run."
  fi
} >> "$SUMMARY"

echo "ticket_count=$count" >> "$OUTPUT"
if [[ "$count" -gt 0 ]]; then
  echo "should_run=true" >> "$OUTPUT"
else
  echo "should_run=false" >> "$OUTPUT"
fi
echo "Jira gate: $count ticket(s) found."
