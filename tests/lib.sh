# tests/lib.sh: a tiny offline harness. Source it from a tests/*.test.sh file.
#
#   fake gh <<'EOF'          # put a fake command first on PATH for this test file
#   case "$*" in "api user --jq .login") echo me ;; *) echo "unexpected: $*" >&2; exit 1 ;; esac
#   EOF
#   CASE="quiet poll prints nothing"; run "$S/gh-repo-events" --repo o/r --state "$T/s.json"
#   eq "$rc" 0; eq "$out" ""; has "$err" "initialized"
#   ...
#   finish
#
# $S is the scripts dir, $T a scratch dir removed on exit, QUIETWATCH_HOME points into $T.
# BASH_BIN=/bin/bash makes every `#!/usr/bin/env bash` script run under that bash (3.2 checks).
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$ROOT/skills/quietwatch/scripts
T=$(mktemp -d "${TMPDIR:-/tmp}/qwtest.XXXXXX")
trap 'rm -rf "$T"' EXIT
FAKE=$T/bin
mkdir -p "$FAKE" "$T/home"
[ -z "${BASH_BIN-}" ] || ln -s "$BASH_BIN" "$FAKE/bash"
PATH=$FAKE:$PATH
export QUIETWATCH_HOME=$T/home
unset QW_METRICS
pass=0
fail=0
CASE=""

fake() {
  cat >"$FAKE/$1"
  chmod +x "$FAKE/$1"
}

# run CMD...: sets $out (stdout), $err (stderr) and $rc.
run() {
  "$@" >"$T/.out" 2>"$T/.err"
  rc=$?
  out=$(cat "$T/.out")
  err=$(cat "$T/.err")
}

ok() { pass=$((pass + 1)); }
bad() {
  fail=$((fail + 1))
  printf 'FAIL [%s] %s\n' "$CASE" "$1"
}
eq() { if [ "$1" = "$2" ]; then ok; else bad "expected [$2], got [$1]"; fi; }
has() { case $1 in *"$2"*) ok ;; *) bad "[$2] not in [$1]" ;; esac; }
lacks() { case $1 in *"$2"*) bad "[$2] should not be in [$1]" ;; *) ok ;; esac; }

finish() {
  printf '%s: %d passed, %d failed\n' "$(basename "$0")" "$pass" "$fail"
  [ "$fail" -eq 0 ]
}
