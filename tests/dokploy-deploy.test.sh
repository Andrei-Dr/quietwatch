# dokploy-deploy: the newest deployment of a commit, reported once it is done, failed or cancelled.
. "$(dirname "$0")/lib.sh"
export CURL_LOG=$T/curl
fake curl <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$CURL_LOG.argv"
printf '%s' "$1" >"$CURL_LOG.first"
o='' f=0 k=0
while [ $# -gt 0 ]; do
  case $1 in
    -o) o=$2; shift 2 ;;
    -f) f=1; shift ;;
    -K) [ "$2" = - ] && k=1; shift 2 ;;
    --max-time) echo "$2" >"$CURL_LOG.maxtime"; shift 2 ;;
    -*) shift ;;
    *) echo "$1" >"$CURL_LOG.url"; shift ;;
  esac
done
[ $k = 1 ] && cat >"$CURL_LOG.conf"
code=$(cat "$CURL_LOG.code" 2>/dev/null || echo 200)
if [ $f = 1 ] && [ "$code" -ge 400 ]; then u=$(sed -n 's/^url = "\(.*\)"$/\1/p' "$CURL_LOG.conf" 2>/dev/null); echo "curl: (22) The requested URL returned error: $code $u" >&2; exit 22; fi
if [ -n "$o" ]; then cat "$CURL_LOG.body" >"$o"; else cat "$CURL_LOG.body"; fi
EOF
reset() { rm -f "$CURL_LOG".* "$T/metrics"; }
body() { cat >"$CURL_LOG.body"; }
export DOKPLOY_URL=https://dokploy.example.com/ DOKPLOY_API_KEY='k3y-SECRET"x'
SHA=1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b
OTHER=ffffffffffffffffffffffffffffffffffffffff
D=$S/dokploy-deploy
dep() { # dep ID STATUS CREATED STARTED FINISHED DESCRIPTION [ERROR]
  printf '{"deploymentId":"%s","title":"Deploy","status":"%s","createdAt":"%s","startedAt":%s,"finishedAt":%s,"description":%s,"errorMessage":%s}' \
    "$1" "$2" "$3" "$4" "$5" "$6" "${7:-null}"
}

CASE="no deployment of the commit yet: quiet; key only in the stdin config"
reset
body <<EOF
[$(dep d1 done 2026-12-18T05:00:00.100Z '"2026-12-18T05:00:01.000Z"' '"2026-12-18T05:01:00.000Z"' "\"Commit: $OTHER\"")]
EOF
run "$D" --app APP_1 --sha "$SHA"
eq "$rc" 0; eq "$out" ""
has "$(cat "$CURL_LOG.conf")" 'url = "https://dokploy.example.com/api/deployment.all?applicationId=APP_1"'
lacks "$(cat "$CURL_LOG.argv")" "dokploy.example.com"
eq "$(cat "$CURL_LOG.first")" "-q"
has "$(cat "$CURL_LOG.conf")" 'header = "x-api-key: k3y-SECRET\"x"'
lacks "$(cat "$CURL_LOG.argv")" "k3y-SECRET"
has "$(cat "$CURL_LOG.argv")" "-f"
eq "$(cat "$CURL_LOG.maxtime")" 20

CASE="running is quiet"
reset
body <<EOF
[$(dep d2 running 2026-12-18T05:06:00.526Z '"2026-12-18T05:06:01.000Z"' null "\"Merge pull request #7\\n\\nCommit: $SHA\"")]
EOF
QW_METRICS=$T/metrics run "$D" --app APP_1 --sha "$SHA"
eq "$rc" 0; eq "$out" ""; eq "$(cat "$T/metrics")" "deploy_status running"

CASE="done reports the duration"
reset
body <<EOF
[$(dep d3 done 2026-12-18T05:06:00.526Z '"2026-12-18T05:06:05.100Z"' '"2026-12-18T05:07:40.900Z"' "\"Commit: $SHA\"")]
EOF
QW_METRICS=$T/metrics run "$D" --app APP_1 --sha "$SHA"
eq "$rc" 0; eq "$out" "deploy 1a2b3c4 done in 95s"
eq "$(cat "$T/metrics")" "deploy_status done
deploy_secs 95"

CASE="the newest match wins; a short or uppercase SHA matches as a prefix"
reset
body <<EOF
[$(dep new done 2026-12-18T06:00:00.000Z '"2026-12-18T06:00:00.000Z"' '"2026-12-18T06:00:30.000Z"' "\"redeploy $SHA\""),
 $(dep old error 2026-12-18T05:00:00.000Z '"2026-12-18T05:00:00.000Z"' '"2026-12-18T05:00:10.000Z"' "\"Commit: $SHA\"")]
EOF
run "$D" --app APP_1 --sha 1A2B3C4D
eq "$out" "deploy 1a2b3c4 done in 30s"

CASE="the SHA must start a 40-hex token, not sit inside a longer hex run"
reset
body <<EOF
[$(dep d4 done 2026-12-18T05:00:00.000Z null null "\"digest 00$SHA$OTHER\""),
 $(dep d5 done 2026-12-18T05:00:00.000Z null null null)]
EOF
run "$D" --app APP_1 --sha "$SHA"
eq "$rc" 0; eq "$out" ""

CASE="error, with and without a message"
reset
body <<EOF
[$(dep d6 error 2026-12-18T05:00:00.000Z null null "\"Commit: $SHA\"" '"Build failed\nexit code 1"')]
EOF
run "$D" --app APP_1 --sha "$SHA"
eq "$out" "deploy 1a2b3c4 failed: Build failed exit code 1"
reset
body <<EOF
[$(dep d7 error 2026-12-18T05:00:00.000Z null null "\"Commit: $SHA\"")]
EOF
run "$D" --app APP_1 --sha "$SHA"
eq "$out" 'deploy 1a2b3c4 failed: no message'

CASE="cancelled and unknown statuses"
reset
body <<EOF
[$(dep d8 cancelled 2026-12-18T05:00:00.000Z null null "\"Commit: $SHA\"")]
EOF
run "$D" --app APP_1 --sha "$SHA"
eq "$out" "deploy 1a2b3c4 cancelled"
reset
body <<EOF
[$(dep d9 killed 2026-12-18T05:00:00.000Z '"2026-12-18T05:00:00.000Z"' null "\"Commit: $SHA\"")]
EOF
run "$D" --app APP_1 --sha "$SHA"
eq "$out" "deploy 1a2b3c4 status killed"

CASE="HTTP and JSON errors fail the poll and never print the key"
reset; echo 401 >"$CURL_LOG.code"; echo '[]' | body
run "$D" --app APP_1 --sha "$SHA"
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""; has "$err" 401; lacks "$err" k3y-SECRET
reset; echo '{"message":"Unauthorized"}' | body
run "$D" --app APP_1 --sha "$SHA"
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""
reset; : | body
run "$D" --app APP_1 --sha "$SHA"
[ "$rc" -ne 0 ] && ok || bad "exit 0"
reset; echo '<html>' | body
run "$D" --app APP_1 --sha "$SHA"
[ "$rc" -ne 0 ] && ok || bad "exit 0"; lacks "$err" k3y-SECRET

CASE="--url-env and --key-env"
reset; echo '[]' | body
export HUB_URL=https://hub.example.com HUB_KEY=other-KEY
run "$D" --app APP_2 --sha "$SHA" --url-env HUB_URL --key-env HUB_KEY
eq "$rc" 0
has "$(cat "$CURL_LOG.conf")" 'url = "https://hub.example.com/api/deployment.all?applicationId=APP_2"'
has "$(cat "$CURL_LOG.conf")" "x-api-key: other-KEY"

CASE="a URL with credentials never reaches argv or the error text"
reset; echo 503 >"$CURL_LOG.code"; echo '[]' | body
export CRED_URL='https://u:s3cretURL@dokploy.example.com'
run "$D" --app APP_1 --sha "$SHA" --url-env CRED_URL
[ "$rc" -ne 0 ] && ok || bad "exit 0"; lacks "$(cat "$CURL_LOG.argv")" s3cretURL; lacks "$err" s3cretURL
has "$(cat "$CURL_LOG.conf")" "s3cretURL"

CASE="usage errors exit 64"
run "$D" --sha "$SHA"; eq "$rc" 64
run "$D" --app 'APP&x=1' --sha "$SHA"; eq "$rc" 64
run "$D" --app APP_1 --sha 1a2b3c; eq "$rc" 64
run "$D" --app APP_1 --sha 1a2b3c4z; eq "$rc" 64
run "$D" --app APP_1 --sha "$SHA" --key-env NOPE_UNSET_VAR; eq "$rc" 64

finish
