# shellcheck shell=bash
# github.sh: helpers shared by the gh-* checks. Source it after lib/qw.sh; don't run it.
# Portable to bash 3.2 and to both BSD and GNU tools.

# gh_get ARGS...: run `gh api ARGS` and print the response. Returns 44 on HTTP 404 or 410
# (not found, or deleted; gh's message is dropped, so the caller decides), 43 on HTTP 403,
# else gh's own exit status. Every failure but 404/410 leaves gh's message on stderr.
# gh prints an error body on stdout; that is never printed.
gh_get() {
  local e out rc=0
  e=$(mktemp "${TMPDIR:-/tmp}/qwgh.XXXXXX") || return 1
  out=$(gh api "$@" 2>"$e") || rc=$?
  if [ $rc -ne 0 ]; then
    if grep -Eq '\(HTTP (404|410)\)' "$e"; then
      rc=44
    else
      cat "$e" >&2
      if grep -q '(HTTP 403)' "$e"; then rc=43; fi
    fi
  fi
  rm -f "$e"
  [ $rc -ne 0 ] || printf '%s\n' "$out"
  return $rc
}

# gh_moved_by_me REPO BRANCH FROM TO LOGIN: returns 0 when the repo activity feed shows that
# every move of BRANCH from sha FROM to sha TO was made by LOGIN. Returns 1 when someone else
# moved it, or when the feed can't vouch for the whole move: its newest entry is not TO yet
# (the feed lags), or FROM is not among its last 100 entries. Returns 2 on a gh failure.
# An empty FROM or TO means the branch did not exist (the feed's all-zero sha).
gh_moved_by_me() {
  local z=0000000000000000000000000000000000000000 feed
  feed=$(gh api "repos/$1/activity?ref=$(gh_enc "refs/heads/$2")&per_page=100") || return 2
  jq -e --arg from "${3:-$z}" --arg to "${4:-$z}" --arg me "$5" '
    length > 0 and .[0].after == $to and
    (reduce .[] as $a ({ok: true, done: false};
      if .done then .
      elif $a.actor.login != $me then {ok: false, done: true}
      elif $a.before == $from then {ok: true, done: true}
      else . end) | .ok and .done)' <<<"$feed" >/dev/null || return 1
}

# gh_enc NAME: NAME with each /-separated part URL-encoded, for a branch in a path or query.
gh_enc() { jq -rn --arg s "$1" '$s | split("/") | map(@uri) | join("/")'; }

# gh_dated RAW FALLBACK: split a `gh api -i` response (one header block per page with
# --paginate). Sets gh_body to the bodies and gh_date to the first Date header as a UTC
# timestamp: GitHub's clock, so a cursor never depends on the local one. FALLBACK when
# there is no usable Date header. The header (IMF-fixdate, "Mon, 02 Feb 2026 03:04:05 GMT")
# is parsed by hand: jq's strptime follows LC_TIME, and fails on non-English month names.
gh_dated() {
  local r d
  r=$(tr -d '\r' <<<"$1")
  d=$(awk 'tolower($0) ~ /^date: / { sub(/^[^:]*: */, ""); print; exit }' <<<"$r")
  gh_date=$(jq -rn --arg d "$d" '$d
    | capture("^[A-Z][a-z]{2}, (?<d>[0-9]{2}) (?<m>[A-Z][a-z]{2}) (?<y>[0-9]{4}) (?<t>[0-9]{2}:[0-9]{2}:[0-9]{2}) GMT$")
    | {Jan: "01", Feb: "02", Mar: "03", Apr: "04", May: "05", Jun: "06",
       Jul: "07", Aug: "08", Sep: "09", Oct: "10", Nov: "11", Dec: "12"}[.m] as $m
    | select($m != null) | "\(.y)-\($m)-\(.d)T\(.t)Z"' 2>/dev/null) || gh_date=""
  [ -n "$gh_date" ] || gh_date=$2
  # shellcheck disable=SC2034 # gh_date and gh_body are its outputs
  gh_body=$(awk '/^HTTP\/[0-9.]+ [0-9]+/ { h = 1; next } h && /^$/ { h = 0; next } !h' <<<"$r")
}
