# shellcheck shell=bash
# qw.sh: shared helpers for quietwatch checks. Source it from a script in scripts/; don't run it.
# Portable to bash 3.2 and to both BSD and GNU tools.

qw_name=${0##*/}
qw_main=$$

# qw_in_main: true in the script itself, false in a forked child. A child killed between its fork
# and its trap reset runs the parent's traps with the same $$ (a watchdog killed right after a fast
# command ends can be), so a cleanup trap checks this before it removes anything. It asks the
# kernel (the PPID of a process it starts): in that window bash 5 can still report the parent's
# pid as BASHPID.
qw_in_main() { [ "$(exec sh -c 'echo "$PPID"')" = "$qw_main" ]; }

# qw_tmp: set $tmp to a new scratch dir, removed when the script exits (by the script only).
qw_tmp() {
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/$qw_name.XXXXXX") || qw_die "cannot create a scratch dir"
  trap qw_tmp_clean EXIT
}
qw_tmp_clean() { qw_in_main || return 0; rm -rf "$tmp"; }

# qw_die MSG [CODE]: print "<check>: MSG" to stderr and exit CODE (default 1).
qw_die() {
  printf '%s: %s\n' "$qw_name" "$1" >&2
  exit "${2:-1}"
}

# qw_usage TEXT: print usage to stderr and exit 64.
qw_usage() {
  printf '%s\n' "$1" >&2
  exit 64
}

# qw_now: the current UTC time, 2026-01-02T03:04:05Z.
qw_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# qw_utc EPOCH: that time in UTC, 2026-01-02T03:04:05Z (BSD date -r, else GNU date -d @).
qw_utc() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# qw_secs DUR: 90, 90s, 5m, 2h or 7d in seconds. Returns 1 on a bad duration.
qw_secs() {
  local n u
  n=${1%[smhd]}
  u=${1#"$n"}
  case $n in '' | *[!0-9]*) return 1 ;; esac
  case $u in
    '' | s) echo "$n" ;;
    m) echo $((n * 60)) ;;
    h) echo $((n * 3600)) ;;
    d) echo $((n * 86400)) ;;
  esac
}

# qw_secret NAME: print the value of environment variable NAME (capture it with $(...)).
# Secrets travel by variable name, never in argv: ps and `quietwatch ls` show argv.
qw_secret() {
  case $1 in '' | [0-9]* | *[!A-Za-z0-9_]*) qw_die "not an environment variable name: $1" 64 ;; esac
  printenv "$1" || qw_die "environment variable $1 is unset" 64
}

# qw_curl_header NAME VALUE CURL_ARGS...: run curl with one extra header, passed as a curl config
# on stdin so its value never reaches argv. -q first: ~/.curlrc must not change the result. The request body therefore can't come from stdin.
qw_curl_header() {
  local h=$1 v=$2
  shift 2
  v=$(printf '%s' "$v" | sed 's/\\/\\\\/g; s/"/\\"/g')
  printf 'header = "%s: %s"\n' "$h" "$v" | curl -q -K - "$@"
}

# qw_write FILE: write stdin to FILE atomically (a temp file in the same directory, then mv).
# An empty write is refused and FILE is left alone: in `jq ... | qw_write FILE` a failed producer
# writes nothing, and that must never truncate a state file.
qw_write() {
  local t
  mkdir -p "$(dirname "$1")"
  t=$(mktemp "$1.XXXXXX") || qw_die "cannot write $1"
  if cat >"$t" && [ -s "$t" ]; then mv "$t" "$1"; else rm -f "$t"; return 1; fi
}

# qw_json_write FILE: qw_write, but only valid JSON reaches FILE. Use it for every state file.
qw_json_write() {
  local t
  mkdir -p "$(dirname "$1")"
  t=$(mktemp "$1.XXXXXX") || qw_die "cannot write $1"
  if cat >"$t" && [ -s "$t" ] && jq empty "$t" 2>/dev/null; then mv "$t" "$1"; else rm -f "$t"; return 1; fi
}

# The --ack protocol for JSON state files (references/writing-checks.md):
# a poll that reports events writes the new state to FILE.pending and leaves FILE alone;
# qw_ack FILE applies it after the events were handled (its top-level keys replace FILE's).
qw_pending_write() { qw_json_write "$1.pending"; }

# qw_save_state FILE EVENTS: write stdin to FILE.pending when EVENTS is 1 (the poll reported
# something); otherwise to FILE, dropping a stale FILE.pending (a quiet poll moves the cursor).
qw_save_state() {
  if [ "$2" = 1 ]; then
    qw_pending_write "$1"
  else
    qw_json_write "$1" && rm -f "$1.pending"
  fi
}

qw_ack() {
  if [ ! -s "$1.pending" ]; then
    printf '%s: nothing pending for %s\n' "$qw_name" "$1" >&2
    return 0
  fi
  if [ -s "$1" ]; then
    jq -s '.[0] + .[1]' "$1" "$1.pending" | qw_json_write "$1" || qw_die "cannot apply $1.pending; both files left as they were"
  else
    qw_json_write "$1" <"$1.pending" || qw_die "$1.pending is not valid JSON; left as it was"
  fi
  rm -f "$1.pending"
  printf '%s: acked %s\n' "$qw_name" "$1" >&2
}

# qw_metric KEY VALUE: record a measurement when QW_METRICS names a file (deploy-window reads it).
qw_metric() {
  [ -z "${QW_METRICS-}" ] || printf '%s %s\n' "$1" "$2" >>"$QW_METRICS"
}
