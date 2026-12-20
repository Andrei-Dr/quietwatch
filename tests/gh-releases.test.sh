# gh-releases: silent baselines, new tags, --prerelease, and the --ack protocol.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/fake-gh.sh"
G=$S/gh-releases
ST=$T/r.json
js() { jq -r "$1" "$2"; }
latest() { ghfix "api repos/$1/releases/latest" "{\"tag_name\":\"$2\",\"name\":\"$3\",\"draft\":false,\"prerelease\":false}"; }

CASE="usage errors exit 64"
run "$G" --repo o/r
eq "$rc" 64
run "$G" --state "$ST"
eq "$rc" 64

CASE="the first sight of a repo is a silent baseline, with or without releases"
latest o/r v1 "One"
gh404 "api repos/o/s/releases/latest"
ghfix "api repos/o/s" "{\"full_name\":\"o/s\"}"
run "$G" --repo o/r --repo o/s --state "$ST"
eq "$rc" 0
eq "$out" ""
eq "$(js '.tags["o/r"]' "$ST")" v1
eq "$(js '.tags | has("o/s")' "$ST")" true
eq "$(js '.tags["o/s"]' "$ST")" ""

CASE="a new tag, and a first-ever release, report; the state goes to .pending"
jq '.other = 1' "$ST" >"$T/x" && mv "$T/x" "$ST"
cp "$ST" "$T/before"
latest o/r v2 "Two"
latest o/s v0.1 ""
run "$G" --repo o/r --repo o/s --state "$ST"
eq "$rc" 0
eq "$out" "o/r released v2: Two
o/s released v0.1: v0.1"
cmp -s "$ST" "$T/before" && ok || bad "the state changed on an event poll"
eq "$(js '.tags["o/r"]' "$ST.pending")" v2
eq "$(js .other "$ST.pending")" 1

CASE="--ack applies the pending state"
run "$G" --repo o/r --repo o/s --state "$ST" --ack
eq "$rc" 0
[ -e "$ST.pending" ] && bad "pending left" || ok
eq "$(js '.tags["o/s"]' "$ST")" v0.1

CASE="a quiet poll writes the state, keeps other repos, drops a stale pending"
echo '{"stale": true}' >"$ST.pending"
run "$G" --repo o/r --state "$ST"
eq "$out" ""
[ -e "$ST.pending" ] && bad "stale pending kept" || ok
eq "$(js '.tags["o/s"]' "$ST")" v0.1
eq "$(js .other "$ST")" 1

CASE="--prerelease: the newest release that is not a draft"
ghfix "api repos/o/r/releases" '[
 {"tag_name":"v4-draft","name":"Draft","draft":true,"prerelease":false},
 {"tag_name":"v3-rc1","name":"Three RC","draft":false,"prerelease":true},
 {"tag_name":"v2","name":"Two","draft":false,"prerelease":false}]'
run "$G" --repo o/r --state "$ST" --prerelease
eq "$out" "o/r released v3-rc1: Three RC"
has "$(ghcalls)" "repos/o/r/releases?per_page=5"
rm -f "$ST.pending"

CASE="any other gh failure exits non-zero"
ghfix "api repos/o/r/releases/latest" '' 1 "gh: Server Error (HTTP 502)"
run "$G" --repo o/r --state "$ST"
[ "$rc" -ne 0 ] && ok || bad "exit 0 on a gh failure"
[ -e "$ST.pending" ] && bad "pending written" || ok

CASE="a 404 on a repo seen the first time checks the repo; missing or no access exits 1"
ghreset
gh404 "api repos/o/gone/releases/latest"
gh404 "api repos/o/gone"
cp "$ST" "$T/before"
run "$G" --repo o/gone --state "$ST"
eq "$rc" 1
has "$err" "o/gone: no such repo or no access"
cmp -s "$ST" "$T/before" && ok || bad "the state changed"
[ -e "$ST.pending" ] && bad "pending written" || ok

CASE="a 404 on a repo already in the state is no release, with no repo check"
ghreset
gh404 "api repos/o/s/releases/latest"
run "$G" --repo o/s --state "$ST"
eq "$rc" 0
eq "$(ghcalls | grep -c "^api repos/o/s$")" 0

finish
