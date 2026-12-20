# shellcheck shell=bash
# registry.sh: the quietwatch --name registry (NAME/.run), its ls and stop commands, and the
# process checks they share. Sourced by quietwatch after qw.sh; it uses $ROOT.

rd() { cat "$1" 2>/dev/null; }
valid_name() { case $1 in '' | [![:lower:][:digit:]]* | *[![:lower:][:digit:]._-]*) return 1 ;; esac; }
alive() { case $1 in '' | *[!0-9]*) return 1 ;; esac; ps -p "$1" >/dev/null 2>&1; }
# pstart PID: when PID started, as a token that never changes. Where /proc exists: field 22 of
# /proc/PID/stat (start time in clock ticks since boot), read from the fields after the last ")"
# because the process name can hold spaces and parens; procps derives lstart from btime, so its
# text shifts when the clock is stepped. Elsewhere (macOS): ps lstart in the C locale and UTC.
pstart() {
  if [ -r "/proc/$1/stat" ]; then
    awk '{ sub(/^.*\) /, ""); print $20 }' "/proc/$1/stat" 2>/dev/null
  else
    LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null
  fi
}
# is_qw NAME PID [START]: PID is alive, runs quietwatch --name NAME, and started at START
# (when recorded), so a recycled pid or another process never passes.
is_qw() {
  alive "$2" || return 1
  case $(ps -ww -o command= -p "$2" 2>/dev/null) in
    *quietwatch*" --name $1 "* | *quietwatch*" --name $1") ;;
    *) return 1 ;;
  esac
  [ -z "${3-}" ] || [ "$(pstart "$2")" = "$3" ]
}
# clear_stale RUN PID: move a stale lock aside (rename is atomic, to a name not in use, so mv never
# nests it), then delete it. A lock that no longer holds PID changed hands meanwhile: it is put
# back. If another starter took RUN in between, it stays aside and is reported on stderr, never
# hidden. Returns 0 when RUN is cleared.
clear_stale() {
  local n=0 aside held w=${1%/.run}
  while aside=$1.stale.$$.$n && [ -e "$aside" ]; do n=$((n + 1)); done
  mv "$1" "$aside" 2>/dev/null || return 0
  held=$(rd "$aside/pid")
  if [ "$held" = "$2" ]; then rm -rf "$aside"; return 0; fi
  [ -e "$1" ] || mv "$aside" "$1" 2>/dev/null
  [ ! -d "$1/${aside##*/}" ] || mv "$1/${aside##*/}" "$aside" # it nested in a new RUN: back out
  [ ! -e "$aside" ] ||
    echo "quietwatch: ${w##*/}: the lock of pid ${held:-unknown} could not be put back; it is in $aside, and two watches may run under this name (see quietwatch ls)" >&2
  return 1
}
row() { printf '%-24s %-11s %-7s %-21s %-6s %s\n' "$@"; }

cmd_ls() {
  local d n st pid at every cmd owner first rows=0
  for d in "$ROOT"/*/; do
    d=${d%/}
    n=${d##*/}
    if [ -d "$d/.run" ]; then
      pid=$(rd "$d/.run/pid") at=$(rd "$d/.run/started") every=$(rd "$d/.run/every")
      cmd=$(rd "$d/.run/cmd") owner=$(rd "$d/.run/owner_pid")
      if ! is_qw "$n" "$pid" "$(rd "$d/.run/start")"; then st=dead
      elif [ -n "$owner" ] && ! alive "$owner"; then st=orphaned
      else st=live; fi
    elif [ -f "$d/last" ]; then
      first=$(sed -n 1p "$d/last")
      st="exited $(printf '%s\n' "$first" | sed -n 's/^exit=\([0-9]*\) .*/\1/p')"
      at=$(printf '%s\n' "$first" | sed -n 's/^exit=[0-9]* at=\([^ ]*\).*/\1/p')
      pid=- every=$(sed -n 's/^every=//p' "$d/last") cmd=$(sed -n 's/^cmd=//p' "$d/last")
    else
      continue
    fi
    [ $rows -gt 0 ] || row NAME STATUS PID SINCE/AT EVERY CMD
    rows=$((rows + 1))
    [ ${#cmd} -le 80 ] || cmd="${cmd:0:77}..."
    row "$n" "$st" "${pid:--}" "${at:--}" "${every:--}" "$cmd"
  done
  [ $rows -gt 0 ] || echo "quietwatch: no watches in $ROOT"
}

cmd_stop() {
  valid_name "${1-}" || qw_usage "usage: quietwatch stop NAME"
  local run=$ROOT/$1/.run pid ls i=0
  pid=$(rd "$run/pid") ls=$(rd "$run/start")
  if ! is_qw "$1" "$pid" "$ls"; then
    if [ -n "$pid" ] && [ -d "$run" ] && clear_stale "$run" "$pid"; then
      echo "quietwatch: $1 is not running (removed the stale lock of pid $pid)"
    else
      echo "quietwatch: $1 is not running"
    fi
    exit 1
  fi
  kill -TERM "$pid" 2>/dev/null
  while is_qw "$1" "$pid" "$ls" && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  if is_qw "$1" "$pid" "$ls"; then echo "quietwatch: $1 (pid $pid) is still running 5 s after TERM"; exit 1; fi
  echo "quietwatch: stopped $1 (pid $pid)"
}

# age PATH: seconds since PATH changed (GNU stat -c, else BSD stat -f); large when it is gone.
age() {
  local m
  m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || m=0
  echo $(($(date +%s) - ${m:-0}))
}
