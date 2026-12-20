# gh-mentions: notifications that ask for you, the --ack protocol, and a refused token.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/fake-gh.sh"
M=$S/gh-mentions
ST=$T/m.json
T0=2026-01-01T00:00:00Z

# n REASON REPO TYPE URL-TAIL TITLE [UPDATED [LATEST-TAIL]]: one notification thread (its id from
# the rest). Its latest_comment_url is LATEST-TAIL, else the subject's.
n() {
  local u=null l id
  [ -z "$4" ] || u="\"https://api.github.com/repos/$2/$4\""
  l=$u
  [ -z "${7-}" ] || l="\"https://api.github.com/repos/$2/$7\""
  id=$(printf "%s" "$1$2$4$5" | cksum | cut -d" " -f1)
  printf '{"id":"%s","reason":"%s","repository":{"full_name":"%s"},"subject":{"type":"%s","url":%s,"latest_comment_url":%s,"title":"%s"},"updated_at":"%s"}' \
    "$id" "$1" "$2" "$3" "$u" "$l" "$5" "${6:-2026-01-02T00:00:00Z}"
}
feed() { local IFS=,; ghfix "api notifications" "[$*]"; }
# page DATE BODY: one page of `gh api -i` output. feedat DATE THREAD...: a one-page feed at DATE.
page() { printf "HTTP/2.0 200 OK\r\nDate: %s\r\nContent-Type: application/json\r\n\r\n%s" "$1" "$2"; }
feedat() { local d=$1 IFS=,; shift; ghfix "api notifications" "$(page "$d" "[$*]")"; }
D="Fri, 02 Jan 2026 00:01:00 GMT" # threads updated at the default 2026-01-02T00:00:00Z stay in seen
# c PATH JSON: what GitHub answers for repos/o/r/PATH.
c() { ghfix "api repos/o/r/$1" "$2"; }
ghfix 'api user' '{"login":"me"}'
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
c pulls/11 '{"body":"@me can you look?","created_at":"2026-01-02T00:00:00Z"}'
c pulls/12 '{"requested_reviewers":[{"login":"Me"}]}'
ghfix "api repos/o/s/issues/14" '{"assignees":[{"login":"me"}]}'
ghfix "api repos/o/s/commits/abc123" '{"commit":{"message":"Bump"}}'
ghfix "api repos/o/s/comments/77" '{"body":"@me this broke the build","user":{"login":"erin"}}'
feed "$(n mention o/r PullRequest pulls/11 'Fix the parser')" \
  "$(n review_requested o/r PullRequest pulls/12 'Add a flag')" \
  "$(n comment o/r Issue issues/13 'Chatter')" \
  "$(n team_mention o/s Discussion '' 'Roadmap')" \
  "$(n assign o/s Issue issues/14 'Crash on start')" \
  "$(n mention o/s Commit commits/abc123 'Bump' '' comments/77)"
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
c issues/1 '{"body":"@me","created_at":"2026-01-02T00:00:00Z"}'
c issues/2 '{"assignees":[{"login":"me"}]}'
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

CASE="mention: only a thread whose new text mentions you wakes"
state0
c issues/comments/2101 '{"body":"ping @Me, thoughts?","user":{"login":"erin"}}'
c issues/comments/2201 '{"body":"+1","user":{"login":"erin"}}'
c issues/22 '{"body":"cc @me","created_at":"2025-06-01T00:00:00Z"}'
c issues/22/comments '[]'
c issues/comments/2301 '{"body":"triage: needs info","user":{"login":"triage[bot]"}}'
c issues/23 '{"body":"it crashes","created_at":"2025-06-01T00:00:00Z"}'
c issues/23/comments '[{"body":"@me see above","user":{"login":"erin"}},{"body":"triage: needs info","user":{"login":"triage[bot]"}}]'
c issues/comments/2401 '{"body":"preview ready","user":{"login":"deploy[bot]"}}'
c pulls/24 '{"body":"@me please review","created_at":"2026-01-01T12:00:00Z"}'
c pulls/comments/2501 '{"body":"nit","user":{"login":"erin"}}'
c pulls/25 '{"body":"","created_at":"2025-06-01T00:00:00Z"}'
c issues/25/comments '[]'
c pulls/25/comments '[]'
c pulls/25/reviews '[{"body":"@me old","user":{"login":"erin"},"submitted_at":"2025-06-01T00:00:00Z"},{"body":"@me wdyt?","user":{"login":"erin"},"submitted_at":"2026-01-01T13:00:00Z"}]'
c issues/comments/2601 '{"body":"mail x@me.org, or ask @meow or @me-too","user":{"login":"erin"}}'
c issues/26 '{"body":"","created_at":"2025-06-01T00:00:00Z"}'
c issues/26/comments '[{"body":"note to self, @me","user":{"login":"me"}}]'
# issue 27 has no comment: its subject counts only when created since last_check
feedat "$D" "$(n mention o/r Issue issues/21 'Latest names me' '' issues/comments/2101)" \
  "$(n mention o/r Issue issues/22 'Chatter after an old mention' '' issues/comments/2201)" \
  "$(n mention o/r Issue issues/23 'A comment after the mention' '' issues/comments/2301)" \
  "$(n mention o/r PullRequest pulls/24 'A bot after a new PR names me' '' issues/comments/2401)" \
  "$(n mention o/r PullRequest pulls/25 'A review names me' '' pulls/comments/2501)" \
  "$(n mention o/r Issue issues/26 'Not quite me' '' issues/comments/2601)" \
  "$(n mention o/r Issue issues/27 'Closed, no comment')"
c issues/27 '{"body":"cc @me","created_at":"2025-06-01T00:00:00Z"}'
c issues/27/comments '[]'
run "$M" --state "$ST"
eq "$rc" 0
eq "$out" "mention o/r #21: Latest names me
mention o/r #23: A comment after the mention
mention o/r #24: A bot after a new PR names me
mention o/r #25: A review names me"
has "$(ghcalls)" "repos/o/r/issues/23/comments?since=$T0&per_page=100"
has "$(ghcalls)" "repos/o/r/pulls/25/comments?since=$T0&per_page=100"
eq "$(js '.seen | length' "$ST.pending")" 7
rm -f "$ST.pending"

CASE="review_requested: only while you or one of your teams is still requested"
state0
feedat "$D" "$(n review_requested o/r PullRequest pulls/31 'Still me')" \
  "$(n review_requested o/r PullRequest pulls/32 'Already reviewed')" \
  "$(n review_requested o/r PullRequest pulls/33 'My team')" \
  "$(n review_requested o/r PullRequest pulls/34 'Same slug, other org')"
c pulls/31 '{"requested_reviewers":[{"login":"erin"},{"login":"ME"}],"requested_teams":[]}'
c pulls/32 '{"requested_reviewers":[{"login":"erin"}],"requested_teams":[]}'
c pulls/33 '{"requested_reviewers":[],"requested_teams":[{"slug":"Core"}]}'
c pulls/34 '{"requested_reviewers":[],"requested_teams":[{"slug":"docs"}]}'
ghfix "api user/teams" '[{"slug":"core","organization":{"login":"o"}},{"slug":"docs","organization":{"login":"other"}}]'
run "$M" --state "$ST"
eq "$out" "review_requested o/r #31: Still me
review_requested o/r #33: My team"
eq "$(ghcalls | grep -c 'user/teams')" 1
rm -f "$ST.pending"
gh403 "api user/teams"
feedat "$D" "$(n review_requested o/r PullRequest pulls/34 'Same slug, other org')"
run "$M" --state "$ST"
eq "$out" "review_requested o/r #34: Same slug, other org"
rm -f "$ST.pending"

CASE="assign: only while you are assigned; a poll that absorbs everything writes seen"
state0
feedat "$D" "$(n assign o/r Issue issues/41 'Mine')" "$(n assign o/r Issue issues/42 'Reassigned')"
c issues/41 '{"assignees":[{"login":"me"}]}'
c issues/42 '{"assignees":[{"login":"erin"}]}'
run "$M" --state "$ST"
eq "$out" "assign o/r #41: Mine"
rm -f "$ST.pending"
feedat "$D" "$(n assign o/r Issue issues/42 'Reassigned')"
run "$M" --state "$ST"
eq "$rc" 0
eq "$out" ""
[ -e "$ST.pending" ] && bad "pending on a quiet poll" || ok
eq "$(js '.seen | length' "$ST")" 1

CASE="a subject that is gone is absorbed, one it can't read reports, any other failure fails the poll"
state0
feedat "$D" "$(n assign o/r Issue issues/61 'Deleted')" "$(n assign o/r Issue issues/62 'No access')" \
  "$(n team_mention o/r Issue issues/63 'Team')"
gh404 "api repos/o/r/issues/61"
gh403 "api repos/o/r/issues/62"
run "$M" --state "$ST"
eq "$rc" 0
eq "$out" "assign o/r #62: No access
team_mention o/r #63: Team"
lacks "$(ghcalls)" "repos/o/r/issues/63"
eq "$(js '.seen | length' "$ST.pending")" 3
rm -f "$ST.pending"
ghfix "api repos/o/r/issues/62" '' 1 "gh: Server Error (HTTP 502)"
run "$M" --state "$ST"
[ "$rc" -ne 0 ] && ok || bad "exit 0 on HTTP 502"
has "$err" "HTTP 502"
eq "$(js .last_check "$ST")" "$T0"
[ -e "$ST.pending" ] && bad "pending after a failed poll" || ok

CASE="mention: a deleted comment hides nothing; a deleted subject absorbs the thread"
state0
feedat "$D" "$(n mention o/r Issue issues/71 'Latest deleted, new body names me' '' issues/comments/7101)" \
  "$(n mention o/r PullRequest pulls/72 'Comments gone, a review names me' '' issues/comments/7201)" \
  "$(n mention o/r Issue issues/73 'Subject deleted' '' issues/comments/7301)"
gh404 "api repos/o/r/issues/comments/7101"
c issues/71 '{"body":"@me look","created_at":"2026-01-01T12:00:00Z"}'
gh404 "api repos/o/r/issues/comments/7201"
c pulls/72 '{"body":"","created_at":"2025-06-01T00:00:00Z"}'
gh404 "api repos/o/r/issues/72/comments"
c pulls/72/comments '[]'
c pulls/72/reviews '[{"body":"@me ok?","user":{"login":"erin"},"submitted_at":"2026-01-01T13:00:00Z"}]'
gh404 "api repos/o/r/issues/comments/7301"
gh404 "api repos/o/r/issues/73"
run "$M" --state "$ST"
eq "$rc" 0
eq "$out" "mention o/r #71: Latest deleted, new body names me
mention o/r #72: Comments gone, a review names me"
lacks "$(ghcalls)" "repos/o/r/issues/73/comments"
eq "$(js '.seen | length' "$ST.pending")" 3
rm -f "$ST.pending"

CASE="mention on a commit: the latest comment decides; with none, it reports unconfirmed"
state0
feedat "$D" "$(n mention o/s Commit commits/c1 'Names me' '' comments/91)" \
  "$(n mention o/s Commit commits/c2 'Chatter' '' comments/92)" \
  "$(n mention o/s Commit commits/c3 'No comment')" \
  "$(n mention o/s Commit commits/c4 'Comment deleted' '' comments/94)"
ghfix "api repos/o/s/comments/91" '{"body":"@me why?","user":{"login":"erin"}}'
ghfix "api repos/o/s/comments/92" '{"body":"lgtm","user":{"login":"erin"}}'
gh404 "api repos/o/s/comments/94"
run "$M" --state "$ST"
eq "$rc" 0
eq "$out" "mention o/s Commit: Names me
mention o/s Commit: No comment
mention o/s Commit: Comment deleted"
lacks "$(ghcalls)" "repos/o/s/commits/c"
rm -f "$ST.pending"

CASE="an answer that isn't JSON fails the poll instead of absorbing the thread"
for th in "$(n assign o/r Issue issues/81 'HTML subject')" "$(n mention o/r Issue issues/82 'HTML comment' '' issues/comments/8201)"; do
  state0
  feedat "$D" "$th"
  c issues/81 '<html>busy</html>'
  c issues/comments/8201 '<html>busy</html>'
  run "$M" --state "$ST"
  [ "$rc" -ne 0 ] && ok || bad "exit 0 on a non-JSON answer"
  eq "$out" ""
  eq "$(js .last_check "$ST")" "$T0"
  [ -e "$ST.pending" ] && bad "pending after a failed poll" || ok
done

finish
