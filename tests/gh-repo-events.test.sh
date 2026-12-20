# gh-repo-events: unchanged lines and state keys, your own moves silent, closed_by, --branch,
# the --ack protocol and several repos.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/fake-gh.sh"
G=$S/gh-repo-events
R=o/r
ST=$T/s.json
Z=0000000000000000000000000000000000000000

sha() { printf '%s%033d' "$1" 0; }
A1=$(sha 1a00001) A2=$(sha 1a00002) A3=$(sha 1a00003) A2X=$(sha 1a0002f)
B1=$(sha 2b00001) C1=$(sha 3c00001) C2=$(sha 3c00002) D1=$(sha 9d00001) E1=$(sha 9e00001)
M1=$(sha 4d00001) M2=$(sha 4d00002) M3=$(sha 4d00003) M3X=$(sha 4d0003f) M4=$(sha 4d00004) M5=$(sha 4d00005)
R1=$(sha 5e00001) R2=$(sha 5e00002) G1=$(sha 6f00001) N1=$(sha 7a00001) X1=$(sha 8b00001)

# pr N HEAD AUTHOR [HEADREF [HEADOWNER [UPDATED]]]: one entry of `gh pr list --json`.
pr() {
  printf '{"number":%s,"headRefOid":"%s","headRefName":"%s","headRepositoryOwner":{"login":"%s"},"title":"PR %s","author":{"login":"%s"},"updatedAt":"%s"}' \
    "$1" "$2" "${4:-b$1}" "${5:-o}" "$1" "$3" "${6:-2026-02-01T00:00:00Z}"
}
prs() { local IFS=,; ghfix "pr list $R" "[$*]"; }
ref() { ghfix "api repos/$R/git/matching-refs/heads/$1" "[{\"ref\":\"refs/heads/$1\",\"object\":{\"sha\":\"$2\"}}]"; }
# act BRANCH "ACTOR BEFORE AFTER"...: the branch's activity feed, newest first.
act() {
  local b=$1 j="" a who bef aft
  shift
  for a in "$@"; do
    read -r who bef aft <<<"$a"
    j="$j${j:+,}{\"activity_type\":\"push\",\"actor\":{\"login\":\"$who\"},\"before\":\"$bef\",\"after\":\"$aft\"}"
  done
  ghfix "api repos/$R/activity?ref=refs/heads/$b&per_page=100" "[$j]"
}
feeds() {
  ghfix "api repos/$R/issues" '[]'
  ghfix "api repos/$R/issues/comments" '[]'
  ghfix "api repos/$R/pulls/comments" '[]'
  for n in "$@"; do ghfix "api repos/$R/pulls/$n/reviews" '[]'; done
}
closer() { ghfix "api repos/$R/issues/$1" "{\"closed_by\":{\"login\":\"$2\"}}"; }
base() {
  ghreset
  ghfix 'api user' '{"login":"me"}'
  ghfix "api repos/$R" '{"default_branch":"main"}'
  prs "$(pr 1 "$A1" bob feat-a)" "$(pr 2 "$B1" carol)"
  ref main "$M1"
  feeds 1 2
}
state0() {
  cat >"$ST" <<EOF
{"prs": {"1": {"head": "$A1", "last_comment_at": "2026-01-01T00:00:00Z"}, "2": {"head": "$B1"}},
 "main": "$M1", "last_check": "2026-01-01T00:00:00Z", "pending_watch": {"pr": 1}, "issues": {"5": "open"}}
EOF
}
js() { jq -r "$1" "$2"; }
nopending() { if [ -e "$ST.pending" ]; then bad "$ST.pending exists"; else ok; fi; }

CASE="usage errors exit 64"
run "$G" --repo
eq "$rc" 64
run "$G" --repo $R
eq "$rc" 64
run "$G" --repo $R --state "$ST" --init --ack
eq "$rc" 64

CASE="a quiet poll writes the state, keeps unknown keys and PR fields, drops a stale pending"
base
state0
echo '{"stale": true}' >"$ST.pending"
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" ""
nopending
eq "$(js '.prs["1"].last_comment_at' "$ST")" "2026-01-01T00:00:00Z"
eq "$(js '.pending_watch.pr' "$ST")" 1
eq "$(js '.issues["5"]' "$ST")" open
eq "$(js .main "$ST")" "$M1"
eq "$(js 'has("branches")' "$ST")" false
[ "$(js .last_check "$ST")" != "2026-01-01T00:00:00Z" ] && ok || bad "last_check did not move"

CASE="someone else's new PR and main move: same lines, the new state goes to .pending"
base
state0
cp "$ST" "$T/before"
prs "$(pr 1 "$A1" bob feat-a)" "$(pr 2 "$B1" carol)" "$(pr 3 "$C1" dave)"
feeds 1 2 3
ref main "$M2"
act main "dave $M1 $M2"
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" "new PR #3 3c00001: PR 3
main moved to 4d00002"
cmp -s "$ST" "$T/before" && ok || bad "the state changed on an event poll"
eq "$(js '.prs | keys | join(",")' "$ST.pending")" "1,2,3"
eq "$(js .main "$ST.pending")" "$M2"
eq "$(js '.prs["1"].last_comment_at' "$ST.pending")" "2026-01-01T00:00:00Z"
eq "$(js '.pending_watch.pr' "$ST.pending")" 1
[ "$(js .last_check "$ST.pending")" != "2026-01-01T00:00:00Z" ] && ok || bad "last_check did not move"

CASE="--ack applies the pending state without calling gh"
ghreset
run "$G" --repo $R --state "$ST" --ack
eq "$rc" 0
nopending
eq "$(js .main "$ST")" "$M2"
eq "$(js '.prs["3"].head' "$ST")" "$C1"
eq "$(ghcalls)" ""

CASE="your own push, merge and close are silent"
base
prs "$(pr 1 "$A2" bob feat-a)" "$(pr 3 "$C1" dave)"
feeds 1 3
ref main "$M3"
act main "me $M2 $M3"
act feat-a "me $A1 $A2"
closer 2 me
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" ""
nopending
eq "$(js .main "$ST")" "$M3"
eq "$(js '.prs["1"].head' "$ST")" "$A2"
eq "$(js '.prs["1"].last_comment_at' "$ST")" "2026-01-01T00:00:00Z"
eq "$(js '.prs | has("2")' "$ST")" false

CASE="someone else in the chain, a lagging feed, and a fork head all report"
base
prs "$(pr 1 "$A3" bob feat-a)" "$(pr 3 "$C2" dave dave-x forker)"
feeds 1 3
ref main "$M4"
act main "me $M3 $M3X"
act feat-a "me $A2X $A3" "bob $A2 $A2X"
run "$G" --repo $R --state "$ST"
eq "$out" "PR #1 new head 1a00003
PR #3 new head 3c00002
main moved to 4d00004"
lacks "$(ghcalls)" "dave-x"
rm -f "$ST.pending"

CASE="a PR closed by someone else reports, with one closed_by call"
base
prs "$(pr 3 "$C1" dave)"
feeds 3
ref main "$M3"
closer 1 erin
run "$G" --repo $R --state "$ST"
eq "$out" "PR #1 closed or merged"
eq "$(ghcalls | grep -c "repos/$R/issues/1 ")" 1
rm -f "$ST.pending"

CASE="a 403 on the closed_by lookup fails the poll and says why"
gh403 "api repos/$R/issues/1"
run "$G" --repo $R --state "$ST"
[ "$rc" -ne 0 ] && ok || bad "exit 0 on 403"
has "$err" "HTTP 403"
nopending

CASE="a PR GitHub deleted (410) reports as closed instead of failing the poll"
ghfix "api repos/$R/issues/1" '{"message":"This issue was deleted"}' 1 "gh: This issue was deleted (HTTP 410)"
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" "PR #1 closed or merged"
rm -f "$ST.pending"

CASE="the default branch is read from the repo"
base
ghfix "api repos/$R" '{"default_branch":"trunk"}'
prs "$(pr 1 "$A2" bob feat-a)" "$(pr 3 "$C1" dave)"
feeds 1 3
ref trunk "$M5"
act trunk "erin $M3 $M5"
run "$G" --repo $R --state "$ST"
eq "$out" "trunk moved to 4d00005"
eq "$(js .main "$ST.pending")" "$M5"
rm -f "$ST.pending"

CASE="--branch: a move and a deletion report, a first sight is a silent baseline"
base
prs
feeds
printf '{"prs": {}, "main": "%s", "branches": {"rel": "%s", "gone": "%s"}, "last_check": "2026-01-01T00:00:00Z"}\n' \
  "$M1" "$R1" "$G1" >"$ST"
ref rel "$R2"
act rel "erin $R1 $R2"
ghfix "api repos/$R/git/matching-refs/heads/gone" "[{\"ref\":\"refs/heads/gone-old\",\"object\":{\"sha\":\"$X1\"}}]"
act gone "erin $G1 $Z"
ref new "$N1"
run "$G" --repo $R --state "$ST" --branch rel --branch gone --branch new
eq "$out" "rel moved to 5e00002
gone deleted"
eq "$(js .branches.rel "$ST.pending")" "$R2"
eq "$(js .branches.gone "$ST.pending")" ""
eq "$(js .branches.new "$ST.pending")" "$N1"
"$G" --repo $R --state "$ST" --ack 2>/dev/null

CASE="--branch: your own deletion is silent"
ghfix "api repos/$R/git/matching-refs/heads/rel" '[]'
act rel "me $R2 $Z"
run "$G" --repo $R --state "$ST" --branch rel --branch gone --branch new
eq "$out" ""
eq "$(js .branches.rel "$ST")" ""
nopending

CASE="issue, comment, review comment and review lines are unchanged"
base
state0
ghfix "api repos/$R/issues" '[
 {"number":9,"title":"Bug","user":{"login":"erin"},"created_at":"2026-02-01T00:00:00Z"},
 {"number":10,"title":"Old","user":{"login":"erin"},"created_at":"2025-12-01T00:00:00Z"},
 {"number":11,"title":"Mine","user":{"login":"me"},"created_at":"2026-02-01T00:00:00Z"},
 {"number":12,"title":"A PR","pull_request":{},"user":{"login":"erin"},"created_at":"2026-02-01T00:00:00Z"}]'
ghfix "api repos/$R/issues/comments" '[
 {"id":71,"issue_url":"https://api.github.com/repos/o/r/issues/9","user":{"login":"erin"},"updated_at":"2026-02-02T00:00:00Z"},
 {"id":72,"issue_url":"https://api.github.com/repos/o/r/issues/9","user":{"login":"me"},"updated_at":"2026-02-02T00:00:00Z"},
 {"id":73,"issue_url":"https://api.github.com/repos/o/r/issues/9","user":{"login":"helper[bot]"},"updated_at":"2026-02-02T00:00:00Z"}]'
ghfix "api repos/$R/pulls/comments" '[{"id":81,"pull_request_url":"https://api.github.com/repos/o/r/pulls/1","user":{"login":"erin"},"updated_at":"2026-02-02T00:00:00Z"}]'
ghfix "api repos/$R/pulls/1/reviews" '[
 {"id":91,"user":{"login":"erin"},"state":"APPROVED","submitted_at":"2026-02-03T00:00:00Z"},
 {"id":92,"user":{"login":"erin"},"state":"COMMENTED","submitted_at":"2025-12-03T00:00:00Z"}]'
run "$G" --repo $R --state "$ST"
eq "$out" "new issue #9 by erin: Bug
comment on #9 by erin at 2026-02-02T00:00:00Z
review comment on PR #1 by erin
review on PR #1 by erin: APPROVED"
rm -f "$ST.pending"

CASE="reviews: only PRs updated since last_check, paginated, bot PRs included, reviewer filtered"
base
state0
prs "$(pr 1 "$A1" bob feat-a)" "$(pr 2 "$B1" carol b2 o 2025-12-15T00:00:00Z)" "$(pr 4 "$D1" app/dependabot)"
feeds 1
ghfix "api repos/$R/pulls/4/reviews" '[
 {"id":93,"user":{"login":"erin"},"state":"APPROVED","submitted_at":"2026-02-03T00:00:00Z"},
 {"id":94,"user":{"login":"ci[bot]"},"state":"COMMENTED","submitted_at":"2026-02-03T00:00:00Z"}]'
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" "review on PR #4 by erin: APPROVED"
lacks "$(ghcalls)" "pulls/2/reviews"
has "$(ghcalls | grep 'pulls/1/reviews')" "--paginate"
eq "$(js '.prs | has("4")' "$ST.pending")" false
rm -f "$ST.pending"

CASE="last_check is GitHub's Date header minus 120 s"
base
state0
# user DATE: `gh api -i user` answering at DATE.
user() { ghfix 'api user' "$(printf 'HTTP/2.0 200 OK\r\nDate: %s\r\nContent-Type: application/json\r\n\r\n{"login":"me"}' "$1")"; }
user "Mon, 02 Feb 2026 03:04:05 GMT"
run env -u LC_ALL LC_TIME="$(foreign_locale)" "$G" --repo $R --state "$ST" # any LC_TIME
eq "$rc" 0
eq "$out" ""
eq "$(js .last_check "$ST")" "2026-02-02T03:02:05Z"
has "$(ghcalls | head -1)" "api -i user"

CASE="an event that shows up late inside the 120 s window reports; one already reported does not"
base
state0
user "Mon, 02 Feb 2026 03:04:05 GMT"
cmt() { printf '{"id":%s,"issue_url":"https://api.github.com/repos/o/r/issues/9","user":{"login":"erin"},"updated_at":"%s"}' "$1" "$2"; }
ghfix "api repos/$R/issues" '[{"number":9,"title":"Bug","user":{"login":"erin"},"created_at":"2026-02-02T03:03:00Z"}]'
ghfix "api repos/$R/issues/comments" "[$(cmt 7 2026-02-02T03:03:30Z)]"
run "$G" --repo $R --state "$ST"
eq "$out" "new issue #9 by erin: Bug
comment on #9 by erin at 2026-02-02T03:03:30Z"
eq "$(js '.seen | keys | join(" ")' "$ST.pending")" "comment:7:2026-02-02T03:03:30Z issue:9"
"$G" --repo $R --state "$ST" --ack 2>/dev/null
# the next poll: comment 8, stamped before the last Date header, only now shows up
user "Mon, 02 Feb 2026 03:05:05 GMT"
ghfix "api repos/$R/issues/comments" "[$(cmt 7 2026-02-02T03:03:30Z),$(cmt 8 2026-02-02T03:04:00Z)]"
run "$G" --repo $R --state "$ST"
eq "$out" "comment on #9 by erin at 2026-02-02T03:04:00Z"
"$G" --repo $R --state "$ST" --ack 2>/dev/null
run "$G" --repo $R --state "$ST"
eq "$out" ""
# keys older than the cursor are pruned
user "Mon, 02 Feb 2026 03:10:00 GMT"
ghfix "api repos/$R/issues" '[]'
ghfix "api repos/$R/issues/comments" '[]'
run "$G" --repo $R --state "$ST"
eq "$out" ""
eq "$(js '.seen | length' "$ST")" 0
eq "$(js .last_check "$ST")" "2026-02-02T03:08:00Z"

CASE="a state without seen is read as an empty seen"
base
state0
ghfix "api repos/$R/issues" '[{"number":9,"title":"Bug","user":{"login":"erin"},"created_at":"2026-02-01T00:00:00Z"}]'
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" "new issue #9 by erin: Bug"
rm -f "$ST.pending"

CASE="branch names are URL-encoded in the refs and activity calls"
base
prs
feeds
printf '{"prs": {}, "main": "%s", "branches": {"feat/a#1": "%s"}, "last_check": "2026-01-01T00:00:00Z"}\n' "$M1" "$R1" >"$ST"
ghfix "api repos/$R/git/matching-refs/heads/feat/a%231" "[{\"ref\":\"refs/heads/feat/a#1\",\"object\":{\"sha\":\"$R2\"}}]"
ghfix "api repos/$R/activity?ref=refs/heads/feat/a%231&per_page=100" \
  "[{\"activity_type\":\"push\",\"actor\":{\"login\":\"erin\"},\"before\":\"$R1\",\"after\":\"$R2\"}]"
run "$G" --repo $R --state "$ST" --branch "feat/a#1"
eq "$rc" 0
eq "$out" "feat/a#1 moved to 5e00002"
has "$(ghcalls)" "matching-refs/heads/feat/a%231"
has "$(ghcalls)" "ref=refs/heads/feat/a%231&"
rm -f "$ST.pending"

CASE="a bot's PR is skipped and never stored; a PR you opened is stored silently"
base
state0
prs "$(pr 1 "$A1" bob feat-a)" "$(pr 2 "$B1" carol)" "$(pr 4 "$D1" app/dependabot)" "$(pr 5 "$E1" me)"
feeds 1 2 4 5
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" ""
eq "$(js '.prs | keys | join(",")' "$ST")" "1,2,5"

CASE="--init keeps other keys and PR fields, and drops a stale pending"
base
state0
echo '{}' >"$ST.pending"
prs "$(pr 1 "$A2" bob feat-a)"
ref main "$M2"
run "$G" --repo $R --state "$ST" --init
eq "$rc" 0
eq "$out" ""
has "$err" "initialized"
nopending
eq "$(js '.prs | keys | join(",")' "$ST")" "1"
eq "$(js '.prs["1"].head' "$ST")" "$A2"
eq "$(js '.prs["1"].last_comment_at' "$ST")" "2026-01-01T00:00:00Z"
eq "$(js .main "$ST")" "$M2"
eq "$(js '.pending_watch.pr' "$ST")" 1

CASE="a missing state file is initialized silently"
base
rm -f "$ST"
run "$G" --repo $R --state "$ST"
eq "$rc" 0
eq "$out" ""
eq "$(js .main "$ST")" "$M1"

CASE="several repos: one state file each, prefixed lines, --init and --ack for all"
D=$T/multi
ghreset
ghfix 'api user' '{"login":"me"}'
for R in o/r o/s; do
  ghfix "api repos/$R" '{"default_branch":"main"}'
  prs "$(pr 1 "$A1" bob)"
  ref main "$M1"
  feeds 1
done
run "$G" --repo o/r --repo o/s --state "$D" --init
eq "$rc" 0
[ -s "$D/o_r.json" ] && [ -s "$D/o_s.json" ] && ok || bad "state files missing"
R=o/s
prs "$(pr 1 "$A1" bob)" "$(pr 2 "$B1" erin)"
feeds 1 2
run "$G" --repo o/r --repo o/s --state "$D"
eq "$rc" 0
eq "$out" "[o/s] new PR #2 2b00001: PR 2"
[ -e "$D/o_r.json.pending" ] && bad "a quiet repo got a pending state" || ok
run "$G" --repo o/r --repo o/s --state "$D" --ack
eq "$rc" 0
eq "$(js '.prs | keys | join(",")' "$D/o_s.json")" "1,2"
[ -e "$D/o_s.json.pending" ] && bad "pending left" || ok

CASE="several repos: a gh failure exits non-zero and leaves that repo's state alone"
cp "$D/o_s.json" "$T/os.before"
prs "$(pr 1 "$A1" bob)" "$(pr 2 "$B1" erin)" "$(pr 3 "$C1" erin)"
feeds 1 2 3
ghfix "api repos/o/s/pulls/comments" '' 1 "gh: Server Error (HTTP 502)"
run "$G" --repo o/r --repo o/s --state "$D"
[ "$rc" -ne 0 ] && ok || bad "exit 0 on a gh failure"
cmp -s "$D/o_s.json" "$T/os.before" && ok || bad "o/s state written"
[ -e "$D/o_s.json.pending" ] && bad "o/s pending written" || ok
R=o/r

finish
