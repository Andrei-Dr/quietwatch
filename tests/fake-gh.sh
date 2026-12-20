# tests/fake-gh.sh: a fixture-driven fake gh for the gh-* check tests. Source it after lib.sh.
#
#   ghfix 'api user' '{"login":"me"}'                    # the response to a request
#   ghfix 'pr checks 7 o/r' '' 1 "no checks reported"    # ... with an exit status and stderr
#   gh404 'api repos/o/r/releases/latest'                # fail the way gh does on HTTP 404
#   ghnext 'pr view 7 o/r' '{...}'                      # served once, then the ghfix response
#
# A request is "api ENDPOINT" (tried with its query string, then without it), or
# "pr SUBCOMMAND [N] REPO" for gh pr calls. --jq is applied with jq -r. ghcalls lists requests.
GHFIX=$T/ghfix
export GHFIX
mkdir -p "$GHFIX"
ghkey() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
ghfix() {
  local k
  k=$GHFIX/$(ghkey "$1")
  printf '%s\n' "$2" >"$k"
  printf '%s' "${3:-0}" >"$k.rc"
  printf '%s' "${4-}" >"$k.err"
}
gh404() { ghfix "$1" '{"message":"Not Found","status":"404"}' 1 "gh: Not Found (HTTP 404)"; }
gh403() { ghfix "$1" '{"message":"Forbidden","status":"403"}' 1 "gh: Forbidden (HTTP 403)"; }
# foreign_locale: an installed locale with non-English day and month names, or "" when none is.
foreign_locale() { locale -a 2>/dev/null | grep -m1 -E "^(de_DE|fr_FR|ro_RO|es_ES|it_IT)\.(UTF-8|utf8)\$"; }
# ghnext REQUEST STDOUT: a one-shot response, served once before the ghfix one (which must exist).
ghnext() { printf "%s\n" "$2" >"$GHFIX/$(ghkey "$1").next"; }
ghreset() { rm -rf "$GHFIX" && mkdir -p "$GHFIX"; }
ghcalls() { cat "$GHFIX/calls" 2>/dev/null; }

fake gh <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$GHFIX/calls"
key() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_'; }
sub=$1 jqx="" repo="" pos=""
shift
while [ $# -gt 0 ]; do
  case $1 in
    --jq | -q) jqx=$2; shift 2 ;;
    -R | --repo) repo=$2; shift 2 ;;
    --json | --state | --limit) shift 2 ;;
    -*) shift ;;
    *) pos="$pos${pos:+ }$1"; shift ;;
  esac
done
if [ "$sub" = api ]; then set -- "api $pos" "api ${pos%%\?*}"; else set -- "$sub $pos $repo"; fi
for k in "$@"; do
  f=$GHFIX/$(key "$k")
  [ -f "$f" ] || continue
  rc=$(cat "$f.rc")
  [ ! -s "$f.err" ] || { cat "$f.err"; echo; } >&2
  out=$f
  if [ -f "$f.next" ]; then out=$f.used; mv "$f.next" "$out"; fi
  if [ "$rc" = 0 ] && [ -n "$jqx" ]; then jq -r "$jqx" "$out" || exit 1; else cat "$out"; fi
  exit "$rc"
done
echo "fake gh: no fixture for: $1" >&2
exit 1
EOF
