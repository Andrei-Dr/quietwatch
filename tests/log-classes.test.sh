# log-classes: error lines folded into classes; a class not seen before is an event (--ack protocol).
. "$(dirname "$0")/lib.sh"
export LOG_DIR=$T
fake applog <<'EOF'
#!/usr/bin/env bash
cat "$LOG_DIR/log.txt"
[ ! -f "$LOG_DIR/log.err" ] || cat "$LOG_DIR/log.err" >&2
exit "$(cat "$LOG_DIR/log.rc" 2>/dev/null || echo 0)"
EOF
L=$S/log-classes
ST=$T/home/logs/state.json
M=$T/metrics
logs() { cat >"$T/log.txt"; }
poll() { rm -f "$M"; QW_METRICS=$M run "$L" --state "$ST" "$@" -- applog --since 10m; }

CASE="first poll is a silent baseline"
logs <<'EOF'
2026-12-18T05:06:00.526Z INFO started
2026-12-18T05:06:01Z ERROR request 3f2b1c9a-1111-4222-8333-444455556666 from 10.0.0.12:5432 failed after 123 ms: "user not found"
2026-12-18T05:06:02Z ERROR request 9a9a9a9a-aaaa-4bbb-8ccc-dddddddddddd from 192.168.1.1:80 failed after 9 ms: "token expired"
Dec  5 01:29:17 host app[311]: panic: worker deadbeefcafe1234 crashed
EOF
poll
eq "$rc" 0; eq "$out" ""; has "$err" "initialized"
eq "$(jq '.classes | length' "$ST")" 2
eq "$(jq -r '.classes[].first' "$ST" | head -1 | cut -c1-2)" 20
has "$(jq -r '.classes[].sample' "$ST")" "panic: worker deadbeefcafe1234 crashed"
eq "$(cat "$M")" "error_lines 3
error_classes 2
new_classes 0"

CASE="timestamps, UUIDs, IPs, hex, numbers and quoted strings don't make new classes"
logs <<'EOF'
2026-12-19T11:00:00+02:00 ERROR request 00000000-0000-4000-8000-000000000000 from 172.16.4.4:1 failed after 77777 ms: 'db down'
Jan 15 23:59:59 host app[9]: panic: worker 0123456789abcdef crashed
EOF
poll
eq "$rc" 0; eq "$out" ""
[ ! -e "$ST.pending" ] && ok || bad "pending written on a quiet poll"

CASE="a new class is an event; the state waits for --ack"
before=$(cat "$ST")
logs <<'EOF'
2026-12-19T11:00:00Z ERROR request 3f2b1c9a-1111-4222-8333-444455556666 from 10.0.0.1:1 failed after 2 ms: "x"
2026-12-19T11:00:01Z FATAL cannot open /data/42.db
2026-12-19T11:00:02Z FATAL cannot open /data/43.db
EOF
poll
eq "$rc" 0
eq "$out" "new error class (2 lines): 2026-12-19T11:00:01Z FATAL cannot open /data/42.db"
eq "$(cat "$ST")" "$before"
eq "$(jq '.classes | length' "$ST.pending")" 3
eq "$(cat "$M")" "error_lines 3
error_classes 2
new_classes 1"

CASE="until acked, the next poll reports it again"
poll
eq "$out" "new error class (2 lines): 2026-12-19T11:00:01Z FATAL cannot open /data/42.db"

CASE="--ack applies the pending state, without a command"
run "$L" --state "$ST" --ack
eq "$rc" 0; has "$err" "acked"
eq "$(jq '.classes | length' "$ST")" 3
[ ! -e "$ST.pending" ] && ok || bad "pending left behind"
poll
eq "$out" ""

CASE="a quiet poll drops a stale pending"
printf '2026-12-19T11:00:00Z ERROR brand new thing\n' | logs
poll
eq "$out" "new error class (1 line): 2026-12-19T11:00:00Z ERROR brand new thing"
: | logs
poll
eq "$out" ""; [ ! -e "$ST.pending" ] && ok || bad "stale pending kept"
run "$L" --state "$ST" --ack
eq "$rc" 0; has "$err" "nothing pending"

CASE="--ignore and a custom --match (case-sensitive)"
printf 'ERROR healthcheck flapped\nWARN disk at 91%%\nwarn lowercase\n' | logs
poll --ignore healthcheck
eq "$out" ""
poll --match WARN
eq "$out" "new error class (1 line): WARN disk at 91%"

CASE="ANSI colors and CR are stripped; stderr is read too"
rm -f "$ST" "$ST.pending"; : | logs
poll
printf '\033[31mERROR\033[0m colored failure\r\n' >"$T/log.err"
poll
eq "$out" "new error class (1 line): ERROR colored failure"
rm -f "$T/log.err"

CASE="a NUL byte in the log is dropped, not a binary-file match"
rm -f "$ST" "$ST.pending"; : | logs; poll
printf 'ERROR bad\000byte here\n' | logs
poll
eq "$out" "new error class (1 line): ERROR badbyte here"

CASE="classes are cut at 160 characters"
rm -f "$ST" "$ST.pending"; : | logs; poll
long=$(printf 'ERROR %0170d' 0 | tr 0 x)
printf '%sA\n%sB\n' "$long" "$long" | logs
poll
eq "$out" "new error class (2 lines): ${long}A"

CASE="a failing command fails the poll"
echo 'Error: No such container: app' | logs; echo 1 >"$T/log.rc"
poll
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$out" ""; has "$err" "No such container"
rm -f "$T/log.rc"

CASE="one class is \"1 class\""
rm -f "$ST" "$ST.pending"; echo 'ERROR once' | logs
poll
has "$err" "with 1 class"; lacks "$err" "1 classes"

CASE="a state file jq cannot read is left as it was"
printf 'garbage{' >"$ST"
poll
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$(cat "$ST")" "garbage{"
rm -f "$ST"

CASE="usage errors exit 64"
run "$L" -- applog; eq "$rc" 64
run "$L" --state "$ST"; eq "$rc" 64
run "$L" --state "$ST" --ack -- applog; eq "$rc" 64
run "$L" --state "$ST" --match '(' -- applog; eq "$rc" 64
run "$L" --state "$ST" --timeout 0 -- applog; eq "$rc" 64

finish
run "$L" --state "$ST" --timeout 0 -- applog; eq "$rc" 64
