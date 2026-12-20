# deploy-window: several checks per poll, prefixed events, a snapshot of counters and metrics.
. "$(dirname "$0")/lib.sh"
export DW=$T/dw
mkdir -p "$DW"
chk='#!/usr/bin/env bash
id=$1
printf "%s\n" "${QW_METRICS-unset}" >"$DW/$id.qwm"
[ ! -f "$DW/$id.metrics" ] || cat "$DW/$id.metrics" >>"$QW_METRICS"
[ ! -f "$DW/$id.out" ] || cat "$DW/$id.out"
[ ! -f "$DW/$id.err" ] || cat "$DW/$id.err" >&2
exit "$(cat "$DW/$id.rc" 2>/dev/null || echo 0)"'
fake chk-a <<<"$chk"
fake chk-b <<<"$chk"
W=$S/deploy-window
SN=$T/home/deploy/snapshot.json
reset() { rm -f "$DW"/*; }
win() { run "$W" --snapshot "$SN" --label "${LABEL:-abc1234}" -- chk-a a1 ::: chk-b b1 "$@"; }
j() { jq -c "$1" "$SN"; }

CASE="a quiet poll: no output, snapshot written"
reset; printf 'http_status 200\nhttp_ms 84\nstate ok\n' >"$DW/a1.metrics"; echo 'new_classes 0' >"$DW/b1.metrics"
win
eq "$rc" 0; eq "$out" ""; eq "$err" ""
eq "$(j '[.label, .polls, (.started == .last)]')" '["abc1234",1,true]'
eq "$(j '.checks | keys_unsorted')" '["chk-a","chk-b"]'
eq "$(j '.checks["chk-a"] | [.polls, .events, .failures, .last_exit]')" '[1,0,0,0]'
eq "$(j '.checks["chk-a"].metrics')" '{"http_status":{"last":200,"min":200,"max":200},"http_ms":{"last":84,"min":84,"max":84},"state":{"last":"ok"}}'
eq "$(ls "$(dirname "$SN")")" "snapshot.json"

CASE="each check gets its own QW_METRICS"
qa=$(cat "$DW/a1.qwm"); qb=$(cat "$DW/b1.qwm")
[ "$qa" != unset ] && [ "$qa" != "$qb" ] && ok || bad "QW_METRICS [$qa] [$qb]"

CASE="the same label keeps started and the counters; min and max track"
jq '.started = "2026-01-01T00:00:00Z"' "$SN" >"$T/s" && mv "$T/s" "$SN"
printf 'http_status 200\nhttp_ms 312\n' >"$DW/a1.metrics"
win
eq "$(j '[.polls, .started]')" '[2,"2026-01-01T00:00:00Z"]'
eq "$(j '.checks["chk-a"].metrics.http_ms')" '{"last":312,"min":84,"max":312}'
eq "$(j '.checks["chk-a"].polls')" 2

CASE="events are prefixed with the check name"
reset; printf 'healthz 502\nslow\n' >"$DW/b1.out"
win
eq "$rc" 0
eq "$out" "[chk-b] healthz 502
[chk-b] slow"
eq "$(j '.checks["chk-b"].events')" 2

CASE="events win over a failed check; a failed check's stdout is not an event"
reset; echo noise >"$DW/a1.out"; echo 2 >"$DW/a1.rc"; echo 'auth failed' >"$DW/a1.err"
echo 'new error class (1 line): boom' >"$DW/b1.out"
win
eq "$rc" 0
eq "$out" "[chk-b] new error class (1 line): boom"
has "$err" "deploy-window: failed: chk-a (exit 2)"
eq "$(j '.checks["chk-a"] | [.failures, .last_exit]')" '[1,2]'

CASE="failures alone fail the poll, after writing the snapshot"
reset; echo 2 >"$DW/a1.rc"; echo 'auth failed' >"$DW/a1.err"
before=$(j .polls)
win
eq "$rc" 1; eq "$out" ""
has "$err" "[chk-a] auth failed"
eq "$(printf '%s\n' "$err" | tail -1)" "deploy-window: failed: chk-a (exit 2)"
eq "$(j .polls)" "$((before + 1))"

CASE="duplicate checks are numbered"
reset; echo hi >"$DW/a2.out"
win ::: chk-a a2
eq "$out" "[chk-a#2] hi"
eq "$(j '.checks | keys_unsorted')" '["chk-a","chk-b","chk-a#2"]'

CASE="a new label starts a fresh window"
reset
LABEL=def5678 win
eq "$(j '[.label, .polls, (.checks | length)]')" '["def5678",1,2]'

CASE="a bare name finds a sibling check in the scripts directory"
run "$W" --snapshot "$T/s2.json" --label x -- dns-record --help
eq "$rc" 0; has "$out" "[dns-record] usage: dns-record"

CASE="--summary"
reset; printf 'http_status 200\nhttp_ms 84\n' >"$DW/a1.metrics"; echo 'new_classes 0' >"$DW/b1.metrics"
rm -f "$SN"; win
printf 'http_status 200\nhttp_ms 312\n' >"$DW/a1.metrics"; win
jq '.started = "2026-12-18T05:00:00Z" | .last = "2026-12-18T05:34:10Z"' "$SN" >"$T/s" && mv "$T/s" "$SN"
run "$W" --summary "$SN"
eq "$rc" 0
eq "$out" "abc1234: 2 polls over 34m; chk-a: http_status 200, http_ms max 312; chk-b: new_classes 0"
echo 1 >"$DW/a1.rc"; win; rm -f "$DW/a1.rc"
run "$W" --summary "$SN"
has "$out" "chk-a: 1 failed poll, http_status 200"
run "$W" --summary "$T/missing.json"
[ "$rc" -ne 0 ] && ok || bad "exit 0"

CASE="a snapshot jq cannot read is left as it was"
printf 'garbage{' >"$SN"
win
[ "$rc" -ne 0 ] && ok || bad "exit 0"; eq "$(cat "$SN")" "garbage{"
rm -f "$SN"

CASE="usage errors exit 64 and run nothing"
reset
run "$W" --snapshot "$SN" -- chk-a a1; eq "$rc" 64
run "$W" --snapshot "$SN" --label x; eq "$rc" 64
run "$W" --snapshot "$SN" --label x -- chk-a a1 ::: ::: chk-b b1; eq "$rc" 64
run "$W" --snapshot "$SN" --label x -- chk-a a1 :::; eq "$rc" 64
[ ! -e "$DW/a1.qwm" ] && ok || bad "a check ran"

finish
