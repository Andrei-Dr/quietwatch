# gh-mentions: notifications that ask for you, the --ack protocol, and a refused token.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/fake-gh.sh"
M=$S/gh-mentions
ST=$T/m.json
T0=2026-01-01T00:00:00Z

n() { # n REASON REPO TYPE URL-TAIL TITLE [UPDATED]: one notification thread (its id from the rest)
  local u=null id
  [ -z "$4" ] || u="\"https://api.github.com/repos/$2/$4\""
  id=$(printf "%s" "$1$2$4$5" | cksum | cut -d" " -f1)
  printf '{"id":"%s","reason":"%s","repository":{"full_name":"%s"},"subject":{"type":"%s","url":%s,"title":"%s"},"updated_at":"%s"}' \
    "$id" "$1" "$2" "$3" "$u" "$5" "${6:-2026-01-02T00:00:00Z}"
}
feed() { local IFS=,; ghfix "api notifications" "[$*]"; }
state0() { printf '{"last_check": "%s", "other": 1}\n' "$T0" >"$ST"; }
js() { jq -r "$1" "$2"; }

CASE="usage: --state is required"
run "$M"
eq "$rc" 64

CASE="the first run checks the token, then initializes the state silently"
gh403 "api notifications"
run "$M" --state "$ST"
[ "$rc" -ne 0 ] && ok || bad "exit 0 on 403"
[ -e "$ST" ] && bad "state written on 403" || ok
feed "$(n mention o/r PullRequest pulls/11 'Fix the parser')"
run "$M" --state "$ST"
eq "$rc" 0
eq "$out" ""
[ -n "$(js .last_check "$ST")" ] && ok || bad "no last_check"
has "$(ghcalls)" "notifications?all=true&participating=true"

CASE="mentions, review requests, team mentions and assignments, one line each"
state0
cp "$ST" "$T/before"
feed "$(n mention o/r PullRequest pulls/11 'Fix the parser')" \
  "$(n review_requested o/r PullRequest pulls/12 'Add a flag')" \
  "$(n comment o/r Issue issues/13 'Chatter')" \
  "$(n team_mention o/s Discussion '' 'Roadmap')" \
  "$(n assign o/s Issue issues/14 'Crash on start')" \
  "$(n mention o/s Commit commits/abc123 'Bump')"
run "$M" --state "$ST"
eq "$rc" 0
eq "$out" "mention o/r #11: Fix the parser
review_requested o/r #12: Add a flag
team_mention o/s Discussion: Roadmap
assign o/s #14: Crash on start
mention o/s Commit: Bump"
has "$(ghcalls)" "notifications?all=true&participating=true&since=$T0"
cmp -s "$ST" "$T/before" && ok || bad "the state changed on an event poll"
eq "$(js .other "$ST.pending")" 1
[ "$(js .last_check "$ST.pending")" != "$T0" ] && ok || bad "last_check did not move"

CASE="--repo and --reason narrow the lines"
run "$M" --state "$ST" --repo o/s
eq "$out" "team_mention o/s Discussion: Roadmap
assign o/s #14: Crash on start
mention o/s Commit: Bump"
run "$M" --state "$ST" --reason comment --repo o/r
eq "$out" "comment o/r #13: Chatter"

CASE="--ack applies the pending state"
run "$M" --state "$ST" --ack
eq "$rc" 0
[ -e "$ST.pending" ] && bad "pending left" || ok
[ "$(js .last_check "$ST")" != "$T0" ] && ok || bad "last_check did not move"

CASE="a quiet poll writes the state and drops a stale pending"
state0
echo '{"stale": true}' >"$ST.pending"
feed "$(n comment o/r Issue issues/13 'Chatter')"
run "$M" --state "$ST"
eq "$out" ""
[ -e "$ST.pending" ] && bad "stale pending kept" || ok
[ "$(js .last_check "$ST")" != "$T0" ] && ok || bad "last_check did not move"
eq "$(js .other "$ST")" 1

CASE="a refused token (403 or 404) exits non-zero with a clear message"
state0
gh403 "api notifications"
run "$M" --state "$ST"
[ "$rc" -ne 0 ] && ok || bad "exit 0 on 403"
has "$err" "notifications"
has "$err" "scope"
gh404 "api notifications"
run "$M" --state "$ST"
[ "$rc" -ne 0 ] && ok || bad "exit 0 on 404"
eq "$(js .last_check "$ST")" "$T0"

CASE="last_check is the first page's Date header minus 120 s; every page is read"
state0
# page DATE BODY: one page of `gh api -i` output.
page() { printf "HTTP/2.0 200 OK\r\nDate: %s\r\nContent-Type: application/json\r\n\r\n%s" "$1" "$2"; }
ghfix "api notifications" "$(page "Mon, 02 Feb 2026 03:04:05 GMT" "[$(n mention o/r Issue issues/1 One)]")
$(page "Mon, 02 Feb 2026 03:04:06 GMT" "[$(n assign o/r Issue issues/2 Two)]")"
run env -u LC_ALL LC_TIME="$(foreign_locale)" "$M" --state "$ST" # any LC_TIME
eq "$rc" 0
eq "$out" "mention o/r #1: One
assign o/r #2: Two"
eq "$(js .last_check "$ST.pending")" "2026-02-02T03:02:05Z"
has "$(ghcalls)" "api -i --paginate notifications?"
rm -f "$ST.pending"

CASE="a thread already reported inside the 120 s window is skipped; a newer update reports"
state0
feedat() { ghfix "api notifications" "$(page "$1" "[$2]")"; }
feedat "Mon, 02 Feb 2026 03:04:05 GMT" "$(n team_mention o/r Issue issues/5 Five 2026-02-02T03:03:00Z)"
run "$M" --state "$ST"
eq "$out" "team_mention o/r #5: Five"
eq "$(js ".seen | length" "$ST.pending")" 1
"$M" --state "$ST" --ack 2>/dev/null
feedat "Mon, 02 Feb 2026 03:05:05 GMT" "$(n team_mention o/r Issue issues/5 Five 2026-02-02T03:03:00Z)"
run "$M" --state "$ST"
eq "$out" ""
feedat "Mon, 02 Feb 2026 03:05:35 GMT" "$(n team_mention o/r Issue issues/5 Five 2026-02-02T03:05:00Z)"
run "$M" --state "$ST"
eq "$out" "team_mention o/r #5: Five"
"$M" --state "$ST" --ack 2>/dev/null
feedat "Mon, 02 Feb 2026 03:10:00 GMT" ""
run "$M" --state "$ST"
eq "$out" ""
eq "$(js ".seen | length" "$ST")" 0
eq "$(js .last_check "$ST")" "2026-02-02T03:08:00Z"

finish
