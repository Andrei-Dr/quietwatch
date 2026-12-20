# quietwatch: poll loop, exit codes, --confirm, the --name registry, ls and stop.
. "$(dirname "$0")/lib.sh"
QW=$S/quietwatch
H=$QUIETWATCH_HOME
# Cleanup kills only pids this file started and recorded: $bg ($! of each job) and the
# spawner's child pid file. Never by pattern: live watchers on this machine match any.
bg=""
reap() {
  local c
  kill $bg 2>/dev/null
  c=$(cat "$T/child" 2>/dev/null)
  [ -z "$c" ] || [ "$(ps -o command= -p "$c" 2>/dev/null)" != "sleep 30" ] || kill "$c"
  rm -rf "$T"
}
trap reap EXIT

# $T/seq DIR: poll N prints line N of DIR/plan ("out TEXT", "quiet" or "fail").
cat >"$T/seq" <<'EOF'
#!/usr/bin/env bash
n=$(($(cat "$1/n" 2>/dev/null || echo 0) + 1))
echo "$n" >"$1/n"
l=$(sed -n "${n}p" "$1/plan")
case $l in "out "*) echo "${l#out }" ;; fail*) echo "boom $n" >&2; exit 1 ;; esac
exit 0
EOF
chmod +x "$T/seq"
plan() { rm -f "$T/n"; printf '%s\n' "$@" >"$T/plan"; }
polls() { cat "$T/n"; }
waitfor() { i=0; while [ ! -s "$1" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done; }
waitgone() { i=0; while [ -e "$1" ] && [ $i -lt 60 ]; do sleep 0.1; i=$((i + 1)); done; }
row() { printf '%s\n' "$1" | grep "^$2 "; }
deadpid() { (exit 0) & d=$!; wait $d; echo $d; }

CASE="event mode, old style without --"
plan quiet "out hello"
run "$QW" --every 0.1 "$T/seq" "$T"
eq "$rc" 0
has "$(printf '%s\n' "$out" | head -1)" "quietwatch: change found by the poll started at 20"
eq "$(printf '%s\n' "$out" | tail -1)" hello
eq "$(polls)" 2

CASE="--fails ends the watch with exit 2"
plan fail fail
run "$QW" --every 0.1 --fails 2 -- "$T/seq" "$T"
eq "$rc" 2
has "$out" "quietwatch: 2 failed poll(s) in a row, last exit 1:"
has "$out" "boom 2"

CASE="deadline ends the watch with exit 3"
plan quiet
run "$QW" --every 0.1 --for 0s -- "$T/seq" "$T"
eq "$rc" 3
eq "$out" "quietwatch: deadline (0s) reached with no change"

CASE="--once prints no changes"
plan quiet
run "$QW" --once -- "$T/seq" "$T"
eq "$rc" 0
eq "$out" "no changes"

CASE="a check named ls runs after --"
mkdir "$T/empty"
run "$QW" --once -- ls "$T/empty"
eq "$out" "no changes"

CASE="--confirm 3: a quiet poll resets, a failed poll neither counts nor resets"
plan "out a" quiet "out b" fail "out c" "out d"
run "$QW" --every 0.1 --confirm 3 -- "$T/seq" "$T"
eq "$rc" 0
eq "$(printf '%s\n' "$out" | sed 1d)" d
eq "$(polls)" 6

CASE="--confirm 2 --diff: back to baseline resets, a new output restarts the count"
plan "out base" "out x" "out base" "out y" "out z" fail "out z"
run "$QW" --every 0.1 --diff --confirm 2 -- "$T/seq" "$T"
eq "$rc" 0
has "$out" "> z"
has "$out" "< base"
eq "$(polls)" 7

CASE="--confirm: a report still unconfirmed at the deadline is exit 0, marked unconfirmed"
run "$QW" --every 0.5 --for 2 --confirm 20 -- echo x
eq "$rc" 0
first=$(printf '%s\n' "$out" | head -1)
has "$first" "quietwatch: change found by the poll started at 20"
has "$first" "Z, unconfirmed ("
has "$first" " of 20 polls) when the deadline came"
eq "$(printf '%s\n' "$out" | sed 1d)" x

CASE="--confirm --diff: a change still unconfirmed at the deadline is exit 0 with its diff"
rm -f "$T/mark"
run "$QW" --every 0.5 --for 2 --diff --confirm 20 -- bash -c '[ -e "$0" ] && echo y || { : >"$0"; echo base; }' "$T/mark"
eq "$rc" 0
has "$(printf '%s\n' "$out" | head -1)" " of 20 polls) when the deadline came"
has "$out" "< base"
has "$out" "> y"

CASE="--confirm: a report that cleared before the deadline is gone: exit 3"
plan "out x" quiet
run "$QW" --every 0.5 --for 2 --confirm 2 -- "$T/seq" "$T"
eq "$rc" 3
eq "$out" "quietwatch: deadline (2) reached with no change"

CASE="--confirm: a final poll the deadline cuts off leaves the report unconfirmed: exit 0"
rm -f "$T/mark"
run "$QW" --every 1 --for 3 --confirm 2 -- bash -c '[ -e "$0" ] && exec sleep 10; : >"$0"; echo x' "$T/mark"
eq "$rc" 0
has "$(printf '%s\n' "$out" | head -1)" ", unconfirmed (1 of 2 polls) when the deadline came"
eq "$(printf '%s\n' "$out" | sed 1d)" x

CASE="the watchdog dies with every poll: 100 quick --once polls, none waits out --timeout"
slow=0
for _ in $(seq 1 100); do
  s0=$(date +%s)
  "$QW" --once --timeout 5 -- true >/dev/null 2>&1
  [ $(($(date +%s) - s0)) -lt 3 ] || slow=$((slow + 1))
done
eq "$slow" 0

CASE="bad arguments exit 64"
run "$QW" --name Bad_Name -- true
eq "$rc" 64
run "$QW" --name ".hidden" -- true
eq "$rc" 64
run "$QW" --for soon -- true
eq "$rc" 64
run "$QW" --every
eq "$rc" 64
run "$QW" --confirm 0 -- true
eq "$rc" 64

CASE="--every must be a positive number, --timeout a positive integer"
for v in 0 0.0 . -1 abc 1.2.3; do
  run "$QW" --once --every "$v" -- true
  eq "$rc" 64
done
for v in 0 -5 1.5 x; do
  run "$QW" --once --timeout "$v" -- true
  eq "$rc" 64
done

# $T/spawner DIR: starts a grandchild sleep, records its pid, and blocks on it.
printf '#!/usr/bin/env bash\nsleep 30 &\necho $! >"$1/child"\nwait\n' >"$T/spawner"
chmod +x "$T/spawner"
elapsed() { echo $(($(date +%s) - t0)); }

CASE="the deadline caps a poll: --for 2 -- sleep 8 ends in about 2 s, exit 2 when no poll finished"
t0=$(date +%s)
run "$QW" --for 2 -- bash -c "echo stuck >&2; exec sleep 8"
eq "$rc" 2
has "$out" "quietwatch: deadline (2) reached before any poll finished (the last one was cut off at the deadline):"
has "$out" "stuck"
[ "$(elapsed)" -le 4 ] && ok || bad "took $(elapsed) s"

# $T/late DIR CODE: the first run exits CODE at once (with "boom" on stderr when non-zero),
# later runs hang, so the deadline cuts them off.
printf '#!/usr/bin/env bash\n[ -e "$1/late.mark" ] && exec sleep 10\n: >"$1/late.mark"\n[ "$2" = 0 ] || echo boom >&2\nexit "$2"\n' >"$T/late"
chmod +x "$T/late"

CASE="a poll cut off by the deadline is inconclusive: a quiet poll before it still ends in exit 3"
rm -f "$T/late.mark"
t0=$(date +%s)
run "$QW" --for 3 --every 1 -- "$T/late" "$T" 0
eq "$rc" 3
eq "$out" "quietwatch: deadline (3) reached with no change"
[ "$(elapsed)" -le 5 ] && ok || bad "took $(elapsed) s"

CASE="a poll cut off by the deadline is inconclusive: a failed poll before it ends in exit 2, with its stderr"
rm -f "$T/late.mark"
run "$QW" --for 3 --every 1 -- "$T/late" "$T" 7
eq "$rc" 2
has "$out" "quietwatch: deadline (3) reached while polls were failing: 1 failed poll(s) in a row, last exit 7:
boom"

CASE="a failed last poll ends in exit 2 at the deadline; the interval stops at the deadline"
t0=$(date +%s)
run "$QW" --for 2 --every 300 -- bash -c "exit 7"
eq "$rc" 2
has "$out" "quietwatch: deadline (2) reached while polls were failing: 1 failed poll(s) in a row, last exit 7:"
[ "$(elapsed)" -le 4 ] && ok || bad "took $(elapsed) s"

CASE="a quiet last poll ends in exit 3, with no poll after the deadline"
plan quiet quiet quiet
t0=$(date +%s)
run "$QW" --for 2 --every 300 -- "$T/seq" "$T"
eq "$rc" 3
eq "$(polls)" 1
[ "$(elapsed)" -le 4 ] && ok || bad "took $(elapsed) s"

CASE="a poll that outlives --timeout is killed with its process group: exit 2"
rm -f "$T/child"
t0=$(date +%s)
run "$QW" --timeout 1 --fails 1 --every 0.1 -- "$T/spawner" "$T"
eq "$rc" 2
has "$out" "quietwatch: 1 failed poll(s) in a row, last one outlived --timeout (1s):"
[ "$(elapsed)" -le 4 ] && ok || bad "took $(elapsed) s"
sleep 0.3
ps -p "$(cat "$T/child")" >/dev/null 2>&1 && bad "the grandchild outlived the poll" || ok
lacks "$out$err" "Terminated"

CASE="a timed-out poll is a failed poll: a later good poll resets the count"
plan quiet "out done"
cat >"$T/slow-once" <<'EOF'
#!/usr/bin/env bash
[ -e "$1/slow-done" ] || { : >"$1/slow-done"; sleep 8; }
exec "$1/seq" "$1"
EOF
chmod +x "$T/slow-once"
rm -f "$T/slow-done"
run "$QW" --timeout 1 --fails 2 --every 0.1 -- "$T/slow-once" "$T"
eq "$rc" 0
eq "$(printf '%s\n' "$out" | sed 1d)" done

CASE="a fast check: a helper process killed right after its fork never runs the exit cleanup"
for _ in 1 2; do
  run "$QW" --name w12 --every 0.05 --for 1 -- true </dev/null
  eq "$rc" 3
  eq "$err" ""
  has "$(head -1 "$H/w12/last")" "exit=3 "
done

CASE="--name registers the watch in .run"
plan quiet
CLAUDE_CODE_SESSION_ID=sess-1 CLAUDE_PID=$$ "$QW" --name w1 --every 300 -- "$T/seq" "$T" >"$T/w1.out" 2>&1 &
w1=$!
bg="$bg $w1"
waitfor "$H/w1/.run/pid"
eq "$(cat "$H/w1/.run/pid")" "$w1"
eq "$(cat "$H/w1/.run/every")" 300
eq "$(cat "$H/w1/.run/session")" sess-1
eq "$(cat "$H/w1/.run/owner_pid")" "$$"
has "$(cat "$H/w1/.run/cmd")" "seq"
eq "$(cat "$H/w1/.run/cwd")" "$PWD"
case $(cat "$H/w1/.run/started")/$(cat "$H/w1/.run/deadline") in
  20[0-9][0-9]-*T*Z/20[0-9][0-9]-*T*Z) ok ;;
  *) bad "started/deadline not UTC" ;;
esac

CASE="a second watch with the same name exits 75"
run "$QW" --name w1 --every 0.1 -- "$T/seq" "$T"
eq "$rc" 75
has "$out" "quietwatch: w1 is already running (pid $w1 since 20"
[ -d "$H/w1/.run" ] && ok || bad "the running watch lost its lock"

CASE="--once skips the registry while the watch runs"
run "$QW" --once --name w1 -- "$T/seq" "$T"
eq "$rc" 0
run "$QW" --once --name w4 -- true
[ -e "$H/w4" ] && bad "--once created a watch dir" || ok

CASE="ls shows a live watch"
run "$QW" ls
eq "$rc" 0
has "$out" "NAME"
has "$(row "$out" w1)" " live "
has "$(row "$out" w1)" "$w1"

CASE="stop TERMs a watch sleeping a long --every, which records exit 143"
run "$QW" stop w1
eq "$rc" 0
has "$out" "stopped w1"
waitgone "$H/w1/.run"
[ -e "$H/w1/.run" ] && bad ".run left behind" || ok
has "$(head -1 "$H/w1/last")" "exit=143 at=20"
lacks "$(cat "$T/w1.out")" "Terminated"
has "$(row "$("$QW" ls)" w1)" "exited 143"

CASE="stop on a watch that is not running exits 1"
run "$QW" stop w1
eq "$rc" 1
has "$out" "not running"
run "$QW" stop nosuch
eq "$rc" 1

CASE="a stale lock is taken over and noted on stderr"
sleep 30 &
sp=$!
bg="$bg $sp"
mkdir -p "$H/w2/.run"
echo "$sp" >"$H/w2/.run/pid"
plan quiet
run "$QW" --name w2 --every 0.1 --for 0s -- "$T/seq" "$T"
eq "$rc" 3
has "$err" "stale"
[ -e "$H/w2/.run" ] && bad ".run left behind" || ok
has "$(head -1 "$H/w2/last")" "exit=3 "
kill "$sp" 2>/dev/null; wait "$sp" 2>/dev/null

CASE="exit 0 records the first event line in last"
plan "out the event"
run "$QW" --name w5 --every 0.1 -- "$T/seq" "$T"
eq "$rc" 0
has "$(head -1 "$H/w5/last")" "line=the event"

CASE="ls: dead and orphaned"
mkdir -p "$H/w3/.run"
deadpid >"$H/w3/.run/pid"
plan quiet
CLAUDE_PID=$(deadpid) "$QW" --name w6 --every 300 -- "$T/seq" "$T" >/dev/null 2>&1 &
w6=$!
bg="$bg $w6"
waitfor "$H/w6/.run/pid"
run "$QW" ls
has "$(row "$out" w3)" " dead "
has "$(row "$out" w6)" " orphaned "
has "$(row "$out" w5)" "exited 0"
run "$QW" stop w3
eq "$rc" 1
[ -e "$H/w3/.run" ] && bad "stop left the stale lock" || ok
"$QW" stop w6 >/dev/null

CASE=".run/start records when the pid started: /proc starttime ticks on Linux, else ps lstart"
plan quiet
"$QW" --name w10 --every 300 -- "$T/seq" "$T" >/dev/null 2>&1 &
w10=$!
bg="$bg $w10"
waitfor "$H/w10/.run/start"
if [ -r "/proc/$w10/stat" ]; then # the fields after the last ")": field 22 is $20
  eq "$(cat "$H/w10/.run/start")" "$(awk '{ sub(/^.*\) /, ""); print $20 }' "/proc/$w10/stat")"
else
  eq "$(cat "$H/w10/.run/start")" "$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$w10")"
fi
has "$(row "$(TZ=Asia/Tokyo LC_ALL=C "$QW" ls)" w10)" " live "
"$QW" stop w10 >/dev/null

CASE="stop kills the running check's whole process group"
rm -f "$T/child"
"$QW" --name w11 --every 300 -- "$T/spawner" "$T" >/dev/null 2>&1 &
bg="$bg $!"
waitfor "$T/child"
run "$QW" stop w11
eq "$rc" 0
sleep 0.3
ps -p "$(cat "$T/child")" >/dev/null 2>&1 && bad "the check's child outlived stop" || ok

CASE="stop never TERMs a decoy: no --name NAME on its command line, or another start time"
# The decoy stays a bash process (its command line is the point) and takes its sleep with it on TERM.
printf '#!/usr/bin/env bash\ntrap '"'"'kill "$c"; exit 0'"'"' TERM\nsleep 30 &\nc=$!\nwait "$c"\n' >"$T/quietwatch-decoy"
chmod +x "$T/quietwatch-decoy"
"$T/quietwatch-decoy" --state "$H/w7/state.json" >/dev/null 2>&1 &
d1=$!
"$T/quietwatch-decoy" --name w8 >/dev/null 2>&1 &
d2=$!
bg="$bg $d1 $d2"
sleep 0.2
mkdir -p "$H/w7/.run" "$H/w8/.run"
echo "$d1" >"$H/w7/.run/pid"
echo "$d2" >"$H/w8/.run/pid"
echo 1 >"$H/w8/.run/start"
has "$(row "$("$QW" ls)" w8)" " dead "
run "$QW" stop w7
eq "$rc" 1
run "$QW" stop w8
eq "$rc" 1
ps -p "$d1" >/dev/null && ok || bad "stop killed decoy 1"
ps -p "$d2" >/dev/null && ok || bad "stop killed decoy 2"
[ -e "$H/w7/.run" ] && bad "the stale lock stayed" || ok
kill "$d1" "$d2" 2>/dev/null
wait "$d1" "$d2" 2>/dev/null

CASE="an empty .run younger than 5 s is a watch starting up: wait for its pid"
"$T/quietwatch-decoy" --name w15 >/dev/null 2>&1 &
d3=$!
bg="$bg $d3"
mkdir -p "$H/w15/.run"
(sleep 2; echo "$d3" >"$H/w15/.run/pid") &
bg="$bg $!"
t0=$(date +%s)
run "$QW" --name w15 --every 0.1 --for 0s -- true
eq "$rc" 75
[ "$(elapsed)" -le 4 ] && ok || bad "took $(elapsed) s"
kill "$d3" 2>/dev/null
wait "$d3" 2>/dev/null

CASE="an empty .run is stale once it is 5 s old"
mkdir -p "$H/w16/.run"
touch -t 202001010000 "$H/w16/.run"
t0=$(date +%s)
run "$QW" --name w16 --every 0.1 --for 0s -- true
eq "$rc" 3
has "$err" "stale"
[ "$(elapsed)" -le 3 ] && ok || bad "took $(elapsed) s (the grace is 5 s)"
mkdir -p "$H/w17/.run"
t0=$(date +%s)
run "$QW" --name w17 --every 0.1 --for 0s -- true
eq "$rc" 3
[ "$(elapsed)" -ge 4 ] && ok || bad "took only $(elapsed) s"

CASE="a starter that stalls past the grace never writes its pid over the new owner's"
# A fake mkdir, on PATH for this run only: right after this starter makes .run, another starter
# takes it over (as after a stall of over 5 s) and writes its pid first.
mkdir -p "$T/mkbin"
cat >"$T/mkbin/mkdir" <<EOF
#!/usr/bin/env bash
$(command -v mkdir) "\$@" || exit
case "\$1" in */.run) echo 454545 >"\$1/pid" ;; esac
EOF
chmod +x "$T/mkbin/mkdir"
PATH=$T/mkbin:$PATH run "$QW" --name w19 --every 0.1 --for 0s -- true
eq "$rc" 75
has "$out" "w19: another watch took the lock while this one started"
eq "$(cat "$H/w19/.run/pid")" 454545
[ -e "$H/w19/.run/start" ] && bad "start written into the new owner's lock" || ok
rm -rf "$H/w19/.run"

CASE="a lock that changed hands during a takeover and cannot be given back is reported"
# A fake mv, on PATH for this run only: on the first swap of .run aside, the lock changes hands
# just before it, and a third starter takes the name just after.
mkdir -p "$T/mvbin" "$H/w18/.run"
cat >"$T/mvbin/mv" <<EOF
#!/usr/bin/env bash
case "\$1|\$2" in
  */.run\|*/.run.stale.*)
    if [ ! -e "$T/mv-once" ]; then
      : >"$T/mv-once"
      echo 424242 >"\$1/pid"
      $(command -v mv) "\$1" "\$2" || exit
      mkdir "\$1" && echo 434343 >"\$1/pid"
      exit 0
    fi ;;
esac
exec $(command -v mv) "\$@"
EOF
chmod +x "$T/mvbin/mv"
deadpid >"$H/w18/.run/pid"
PATH=$T/mvbin:$PATH run "$QW" --name w18 --every 0.1 --for 0s -- true
eq "$rc" 3
has "$err" "w18: the lock of pid 424242 could not be put back; it is in $H/w18/.run.stale."
ls -d "$H"/w18/.run.stale.* >/dev/null 2>&1 && ok || bad "the moved lock is gone"
eq "$(cat "$H"/w18/.run.stale.*/pid)" 424242
rm -rf "$H"/w18/.run.stale.*

CASE="a stale lock is moved aside and nothing is left behind"
ls -a "$H/w2" | grep -q stale && bad "a stale lock dir was left" || ok

finish
