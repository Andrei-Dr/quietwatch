# shellcheck shell=bash
# ops.sh: helpers shared by the endpoint, Postgres and deploy checks. Source it after qw.sh.
# Portable to bash 3.2 and to both BSD and GNU tools.

# ops_need CMD...: exit 69 when a required tool is not on PATH. Call it after --help is handled.
ops_need() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || qw_die "$c not found on PATH" 69
  done
}

# ops_val ARGC: exit 64 with $usage unless the current option has a value. Call as: ops_val $#
ops_val() {
  [ "$1" -ge 2 ] || qw_usage "${usage:-bad arguments}"
}

# ops_uint VALUE: true when VALUE is a non-negative integer.
ops_uint() {
  case $1 in '' | *[!0-9]*) return 1 ;; esac
}

# ops_oneline VALUE: true when VALUE holds no line break (a config or header value must not).
ops_oneline() {
  case $1 in *$'\n'* | *$'\r'*) return 1 ;; esac
}

# ops_curl_conf KEY VALUE [KEY VALUE]...: print a curl config for `curl -q -K -` (-q first, so ~/.curlrc is ignored), so a URL or header
# that carries a secret never reaches argv. Check each VALUE with ops_oneline first.
ops_curl_conf() {
  while [ $# -ge 2 ]; do
    printf '%s = "%s"\n' "$1" "$(printf '%s' "$2" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    shift 2
  done
}

# ops_url_label URL: scheme://host[:port] of URL, without user info, path or query: safe to print.
ops_url_label() {
  local scheme=${1%%://*} rest=${1#*://} auth
  if [ "$scheme" = "$1" ]; then
    printf 'url'
    return
  fi
  auth=${rest%%[/?#]*}
  printf '%s://%s' "$scheme" "${auth##*@}"
}

# ops_bounded SECS CMD...: run CMD (stdin, stdout and stderr inherited) and kill it after SECS.
# Returns CMD's status: 143 when the watchdog killed it. macOS has no `timeout` binary.
ops_bounded() {
  local secs=$1 pid wd rc=0
  shift
  "$@" <&0 &
  pid=$!
  (
    s=''
    trap '[ -z "$s" ] || kill "$s" 2>/dev/null; exit 0' TERM
    sleep "$secs" &
    s=$!
    # Only while this script lives: until it reaps CMD, CMD's PID can't be reused.
    wait "$s" && kill -0 "$$" && kill -TERM "$pid" 2>/dev/null
  ) >/dev/null 2>&1 </dev/null &
  wd=$!
  wait "$pid" || rc=$?
  kill -TERM "$wd" 2>/dev/null || true
  wait "$wd" 2>/dev/null || true
  return "$rc"
}
