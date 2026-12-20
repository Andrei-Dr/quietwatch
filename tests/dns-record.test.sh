# dns-record: sorted answers for --diff, a one-shot line with --expect, resolver failures fail.
. "$(dirname "$0")/lib.sh"
export DIG_LOG=$T/dig
fake dig <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$DIG_LOG.argv"
cat "$DIG_LOG.out" 2>/dev/null
exit "$(cat "$DIG_LOG.rc" 2>/dev/null || echo 0)"
EOF
reset() { rm -f "$DIG_LOG".*; }
# reply STATUS RECORD...: what `dig +noall +comments +answer` prints.
reply() {
  local st=$1
  shift
  {
    echo ';; Got answer:'
    echo ";; ->>HEADER<<- opcode: QUERY, status: $st, id: 4242"
    echo ";; flags: qr rd ra; QUERY: 1, ANSWER: $#, AUTHORITY: 0, ADDITIONAL: 1"
    echo
    echo ';; OPT PSEUDOSECTION:'
    echo '; EDNS: version: 0, flags:; udp: 1232'
    [ $# -eq 0 ] || echo ';; ANSWER SECTION:'
    for r in "$@"; do printf '%s\n' "$r"; done
    echo
  } >"$DIG_LOG.out"
}
D=$S/dns-record

CASE="no --expect: sorted answers, one per line, bounded query"
reset; reply NOERROR $'example.com.\t\t300\tIN\tA\t192.0.2.9' $'example.com.\t\t300\tIN\tA\t192.0.2.10'
run "$D" --name example.com
eq "$rc" 0
eq "$out" "192.0.2.10
192.0.2.9"
has "$(cat "$DIG_LOG.argv")" "+time=3 +tries=2"
has "$(cat "$DIG_LOG.argv")" "example.com A"

CASE="--expect: quiet until the answer set holds VALUE"
reset; reply NOERROR $'example.com.\t300\tIN\tA\t192.0.2.9'
run "$D" --name example.com --expect 192.0.2.7
eq "$rc" 0; eq "$out" ""
reply NOERROR $'example.com.\t300\tIN\tA\t192.0.2.9' $'example.com.\t300\tIN\tA\t192.0.2.7'
run "$D" --name example.com --expect 192.0.2.7
eq "$out" "example.com A now 192.0.2.7"

CASE="--expect matches whole answers, not prefixes"
reset; reply NOERROR $'example.com.\t300\tIN\tA\t192.0.2.77'
run "$D" --name example.com --expect 192.0.2.7
eq "$out" ""

CASE="a CNAME chain lists the target too; a trailing dot is optional"
reset; reply NOERROR $'www.example.com.\t300\tIN\tCNAME\tedge.example.net.' $'edge.example.net.\t60\tIN\tA\t192.0.2.7'
run "$D" --name www.example.com
eq "$out" "192.0.2.7
edge.example.net."
run "$D" --name www.example.com --type cname --expect edge.example.net
eq "$out" "www.example.com CNAME now edge.example.net"
has "$(tail -1 "$DIG_LOG.argv")" "www.example.com CNAME"

CASE="TXT keeps its quotes and inner spacing"
reset; reply NOERROR $'example.com.\t300\tIN\tTXT\t"v=spf1  include:_spf.example.com -all"'
run "$D" --name example.com --type TXT
eq "$out" '"v=spf1  include:_spf.example.com -all"'

CASE="--server"
reset; reply NOERROR
run "$D" --name example.com --server 192.0.2.53
has "$(cat "$DIG_LOG.argv")" "@192.0.2.53"

CASE="NXDOMAIN is an empty answer, not a failure"
reset; reply NXDOMAIN
run "$D" --name gone.example.com
eq "$rc" 0; eq "$out" ""

CASE="SERVFAIL is a failure (it must not look like a deleted record)"
reset; reply SERVFAIL
run "$D" --name example.com
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""; has "$err" SERVFAIL

CASE="dig timing out is a failure"
reset; echo ';; connection timed out; no servers could be reached' >"$DIG_LOG.out"; echo 9 >"$DIG_LOG.rc"
run "$D" --name example.com
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""; has "$err" "timed out"

CASE="a reply with no status is a failure"
reset; echo ';; something odd' >"$DIG_LOG.out"
run "$D" --name example.com
[ "$rc" -ne 0 ] && ok || bad "exit 0"

CASE="usage errors exit 64"
run "$D"; eq "$rc" 64
run "$D" --name -x; eq "$rc" 64
run "$D" --name example.com --type 'A;'; eq "$rc" 64
run "$D" --name example.com --server; eq "$rc" 64

finish
