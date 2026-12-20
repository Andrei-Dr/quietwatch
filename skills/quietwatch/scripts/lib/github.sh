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
  feed=$(gh api "repos/$1/activity?ref=refs/heads/$2&per_page=100") || return 2
  jq -e --arg from "${3:-$z}" --arg to "${4:-$z}" --arg me "$5" '
    length > 0 and .[0].after == $to and
    (reduce .[] as $a ({ok: true, done: false};
      if .done then .
      elif $a.actor.login != $me then {ok: false, done: true}
      elif $a.before == $from then {ok: true, done: true}
      else . end) | .ok and .done)' <<<"$feed" >/dev/null || return 1
}

# gh_save FILE EVENTS: write a poll's new state (stdin) by the --ack protocol: to FILE.pending
# when the poll reported events (EVENTS=1), else straight to FILE, dropping a stale FILE.pending.
gh_save() {
  if [ "$2" = 1 ]; then
    qw_pending_write "$1"
  else
    qw_write "$1" && rm -f "$1.pending"
  fi
}
