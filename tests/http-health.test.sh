# http-health: status, body, latency and reachability, with the URL and headers kept out of argv.
. "$(dirname "$0")/lib.sh"
export CURL_LOG=$T/curl
fake curl <<'EOF'
#!/usr/bin/env bash
L=$CURL_LOG
printf '%s\n' "$*" >>"$L.argv"
printf '%s' "$1" >"$L.first"
o='' w='' k=0
while [ $# -gt 0 ]; do
  case $1 in
    -o) o=$2; shift 2 ;;
    -w) w=$2; shift 2 ;;
    -K) [ "$2" = - ] && k=1; shift 2 ;;
    --max-time) echo "$2" >"$L.maxtime"; shift 2 ;;
    *) shift ;;
  esac
done
[ $k = 1 ] && cat >"$L.conf"
code=$(cat "$L.code" 2>/dev/null || echo 200)
time=$(cat "$L.time" 2>/dev/null || echo 0.084000)
rc=$(cat "$L.rc" 2>/dev/null || echo 0)
if [ "$rc" != 0 ]; then cat "$L.err" >&2; printf '000 %s' "$time"; exit "$rc"; fi
if [ -n "$o" ] && [ -f "$L.body" ]; then cat "$L.body" >"$o"; fi
printf '%s' "$w" | sed "s/%{http_code}/$code/; s/%{time_total}/$time/"
EOF
reset() { rm -f "$CURL_LOG".* "$T/metrics"; }
U=https://example.com/healthz
H=$S/http-health

CASE="healthy: quiet, URL only in the stdin config, metrics recorded"
reset
QW_METRICS=$T/metrics run "$H" --url "$U"
eq "$rc" 0; eq "$out" ""
has "$(cat "$CURL_LOG.conf")" "url = \"$U\""
lacks "$(cat "$CURL_LOG.argv")" "$U"
has "$(cat "$CURL_LOG.argv")" "-K -"
eq "$(cat "$CURL_LOG.first")" "-q"
eq "$(cat "$CURL_LOG.maxtime")" 10
eq "$(cat "$T/metrics")" "http_status 200
http_ms 84"

CASE="wrong status is an event"
reset; echo 502 >"$CURL_LOG.code"
run "$H" --url "$U"
eq "$rc" 0; eq "$out" "$U answered 502 (expected 200)"

CASE="several --expect codes"
reset; echo 204 >"$CURL_LOG.code"
run "$H" --url "$U" --expect 200 --expect 204
eq "$rc" 0; eq "$out" ""
echo 500 >"$CURL_LOG.code"
run "$H" --url "$U" --expect 200 --expect 204
eq "$out" "$U answered 500 (expected 200 or 204)"

CASE="--contains"
reset; echo '{"status":"ok"}' >"$CURL_LOG.body"
run "$H" --url "$U" --contains '"status":"ok"'
eq "$rc" 0; eq "$out" ""
run "$H" --url "$U" --contains 'healthy'
eq "$out" "$U body lacks \"healthy\""
rm -f "$CURL_LOG.body"
run "$H" --url "$U" --contains 'healthy'
eq "$out" "$U body lacks \"healthy\""

CASE="--max-ms, seconds with a leading zero are not octal"
reset; echo 0.312400 >"$CURL_LOG.time"
run "$H" --url "$U" --max-ms 200
eq "$out" "$U took 312 ms (max 200)"
echo 1.5 >"$CURL_LOG.time"
QW_METRICS=$T/metrics run "$H" --url "$U" --max-ms 2000
eq "$out" ""; has "$(cat "$T/metrics")" "http_ms 1500"

CASE="every problem gets a line"
reset; echo 503 >"$CURL_LOG.code"; echo 2.000 >"$CURL_LOG.time"
run "$H" --url "$U" --contains ok --max-ms 500
eq "$out" "$U answered 503 (expected 200)
$U body lacks \"ok\"
$U took 2000 ms (max 500)"

CASE="unreachable is an event, not a failure"
reset; echo 7 >"$CURL_LOG.rc"
echo "curl: (7) Failed to connect to example.com port 443 after 3 ms: Couldn't connect to server" >"$CURL_LOG.err"
QW_METRICS=$T/metrics run "$H" --url "$U"
eq "$rc" 0
eq "$out" "$U unreachable: (7) Failed to connect to example.com port 443 after 3 ms: Couldn't connect to server"
eq "$(cat "$T/metrics")" "http_status 0"

CASE="--url-env: the URL is a secret, lines carry only scheme and host"
reset; echo 502 >"$CURL_LOG.code"
export HEALTH_URL='https://user:pw@example.com:8443/hz?token=s3cr3tTOKEN'
run "$H" --url-env HEALTH_URL
eq "$rc" 0; eq "$out" "https://example.com:8443 answered 502 (expected 200)"
lacks "$(cat "$CURL_LOG.argv")" s3cr3tTOKEN
has "$(cat "$CURL_LOG.conf")" "url = \"$HEALTH_URL\""
reset; echo 6 >"$CURL_LOG.rc"; echo "curl: (6) bad thing at $HEALTH_URL" >"$CURL_LOG.err"
run "$H" --url-env HEALTH_URL
eq "$out" "https://example.com:8443 unreachable: (6) bad thing at https://example.com:8443"
lacks "$out$err" s3cr3tTOKEN

CASE="header values travel in the config, escaped"
reset
export API_TOKEN='Bearer t0k"en\x'
run "$H" --url "$U" --header Authorization --value-env API_TOKEN --header X-Trace --value-env HEALTH_URL
eq "$rc" 0
has "$(cat "$CURL_LOG.conf")" 'header = "Authorization: Bearer t0k\"en\\x"'
has "$(cat "$CURL_LOG.conf")" 'header = "X-Trace: https://user:pw@example.com:8443/hz?token=s3cr3tTOKEN"'
lacks "$(cat "$CURL_LOG.argv")" t0k
lacks "$(cat "$CURL_LOG.argv")" s3cr3tTOKEN

CASE="a header value with a line break is refused"
reset
export BAD_HDR=$'a\r\nX-Injected: 1'
run "$H" --url "$U" --header X-A --value-env BAD_HDR
eq "$rc" 64; lacks "$err" Injected
[ ! -e "$CURL_LOG.argv" ] && ok || bad "curl ran"

CASE="--timeout reaches --max-time"
reset
run "$H" --url "$U" --timeout 3
eq "$(cat "$CURL_LOG.maxtime")" 3

CASE="usage errors exit 64"
run "$H"; eq "$rc" 64
run "$H" --url "$U" --expect abc; eq "$rc" 64
run "$H" --url "$U" --header X-A; eq "$rc" 64
run "$H" --url "$U" --header 'X A' --value-env API_TOKEN; eq "$rc" 64
run "$H" --url "$U" --max-ms; eq "$rc" 64
run "$H" --url-env NOPE_UNSET_VAR; eq "$rc" 64
run "$H" --url "$U" --bogus; eq "$rc" 64
run "$H" --url "$U" --timeout 0; eq "$rc" 64

CASE="curl rejecting the URL is a failure, not an event"
reset; echo 3 >"$CURL_LOG.rc"; echo "curl: (3) URL using bad/illegal format" >"$CURL_LOG.err"
run "$H" --url "$U"
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""

CASE="missing curl is a failure"
nc=$T/nocurl
mkdir -p "$nc"
[ -z "${BASH_BIN-}" ] || ln -s "$BASH_BIN" "$nc/bash"
for f in /usr/bin/* /bin/*; do n=${f##*/}; [ "$n" = curl ] || [ -e "$nc/$n" ] || ln -s "$f" "$nc/$n"; done
PATH=$nc run "$H" --url "$U"
[ "$rc" -ne 0 ] && ok || bad "exit 0"; has "$err" "curl not found"

finish
