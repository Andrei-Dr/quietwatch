# tls-expiry: a line when the certificate is close to expiring; a failed handshake fails the poll.
. "$(dirname "$0")/lib.sh"
export SSL_LOG=$T/ssl
fake openssl <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SSL_LOG.argv"
case $1 in
  s_client)
    case $(cat "$SSL_LOG.mode" 2>/dev/null || echo ok) in
      ok) printf 'CONNECTED(00000003)\n-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n---\n' ;;
      refused) echo 'connect: Connection refused' >&2; echo 'connect:errno=61' >&2; exit 1 ;;
      nocert) echo 'CONNECTED(00000003)' ;;
      libressl) printf "CONNECTED(00000003)\n-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"; printf "depth=0 CN = t\npoll error\n" >&2; exit 1 ;;
      noisy) printf "depth=0 CN = t\nverify return:1\n4C:error:0A000410:SSL routines:ssl3_read_bytes:sslv3 alert handshake failure\n" >&2; exit 1 ;;
      hang) exec sleep 30 ;;
    esac ;;
  x509)
    in=$(cat)
    case $in in *BEGIN*) ;; *) echo 'unable to load certificate' >&2; exit 1 ;; esac
    echo 'notAfter=Jan  5 12:00:00 2027 GMT'
    n=0; while [ $# -gt 0 ]; do [ "$1" = -checkend ] && n=$2; shift; done
    [ "$n" -gt "$(cat "$SSL_LOG.left" 2>/dev/null || echo 99999999)" ] && exit 1
    exit 0 ;;
esac
EOF
reset() { rm -f "$SSL_LOG".*; }
X=$S/tls-expiry

CASE="far from expiry: quiet, SNI from the host, 14 days by default"
reset
run "$X" --host example.com
eq "$rc" 0; eq "$out" ""
has "$(cat "$SSL_LOG.argv")" "s_client -connect example.com:443 -servername example.com"
has "$(cat "$SSL_LOG.argv")" "x509 -noout -enddate -checkend 1209600"

CASE="close to expiry is an event"
reset; echo 86400 >"$SSL_LOG.left"
run "$X" --host example.com
eq "$rc" 0
eq "$out" "example.com:443 certificate expires Jan 5 12:00:00 2027 GMT (within 14 days)"

CASE="--port, --days, --servername"
reset
run "$X" --host example.com --port 8443 --days 30 --servername api.example.com
has "$(cat "$SSL_LOG.argv")" "s_client -connect example.com:8443 -servername api.example.com"
has "$(cat "$SSL_LOG.argv")" "-checkend 2592000"

CASE="IP hosts get no SNI; IPv6 is bracketed"
reset
run "$X" --host 192.0.2.10
lacks "$(cat "$SSL_LOG.argv")" "-servername"
reset
run "$X" --host 2001:db8::1
has "$(cat "$SSL_LOG.argv")" "-connect [2001:db8::1]:443"
lacks "$(cat "$SSL_LOG.argv")" "-servername"

CASE="a refused connection fails the poll"
reset; echo refused >"$SSL_LOG.mode"
run "$X" --host example.com
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""; has "$err" "Connection refused"

CASE="LibreSSL exits 1 (\"poll error\") after a good handshake: the certificate decides"
reset; echo libressl >"$SSL_LOG.mode"
run "$X" --host example.com
eq "$rc" 0; eq "$out" ""

CASE="the failure message is the error line, not the verify chatter"
reset; echo noisy >"$SSL_LOG.mode"
run "$X" --host example.com
[ "$rc" -ne 0 ] && ok || bad "exit 0"; has "$err" "handshake failure"; lacks "$err" "depth=0"

CASE="no certificate in the answer fails the poll"
reset; echo nocert >"$SSL_LOG.mode"
run "$X" --host example.com
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""; has "$err" "no certificate"

CASE="a hung handshake is killed by the watchdog"
reset; echo hang >"$SSL_LOG.mode"
t0=$SECONDS
run "$X" --host example.com --timeout 1
[ "$rc" -ne 0 ] && ok || bad "exit 0"; has "$err" "within 1s"
[ $((SECONDS - t0)) -lt 8 ] && ok || bad "took $((SECONDS - t0))s"

CASE="usage errors exit 64"
run "$X"; eq "$rc" 64
run "$X" --host example.com --days x; eq "$rc" 64
run "$X" --host example.com --port 0x; eq "$rc" 64
run "$X" --host -connect; eq "$rc" 64
run "$X" --host example.com --timeout 0; eq "$rc" 64

finish
