# gh-pr-checks: quiet while pending or unreported, one line once every check is done.
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/fake-gh.sh"
P=$S/gh-pr-checks
SHA=1a00001000000000000000000000000000000000

checks() { ghfix "pr checks 7 o/r" "$1" "${2:-0}" "${3-}"; }
view() { ghfix "pr view 7 o/r" "{\"headRefOid\":\"$SHA\"}"; }
c() { printf '{"name":"%s","bucket":"%s","state":"X"}' "$1" "$2"; }

CASE="usage errors exit 64"
run "$P" --pr 7
eq "$rc" 64
run "$P" --repo o/r
eq "$rc" 64
run "$P" --repo o/r --pr 7 --ref "$SHA"
eq "$rc" 64
run "$P" --repo o/r --ref "$SHA" --required
eq "$rc" 64

CASE="quiet while a check is pending"
view
checks "[$(c build pass),$(c test pending)]"
run "$P" --repo o/r --pr 7
eq "$rc" 0
eq "$out" ""

CASE="gh's exit 8 (pending) is not a failure"
checks "[$(c build pending)]" 8
run "$P" --repo o/r --pr 7
eq "$rc" 0
eq "$out" ""

CASE="all done and green: passed, skipped counts as passed"
checks "[$(c build pass),$(c test pass),$(c docs skipping)]"
run "$P" --repo o/r --pr 7
eq "$rc" 0
eq "$out" "PR #7 1a00001 checks passed (3)"

CASE="failed lists failed and cancelled checks once each"
checks "[$(c lint fail),$(c build cancel),$(c lint fail),$(c test pass)]"
run "$P" --repo o/r --pr 7
eq "$out" "PR #7 1a00001 checks failed: build, lint (4)"

CASE="a push during the poll keeps it quiet: the head is read again after the checks"
ghnext "pr view 7 o/r" '{"headRefOid":"2b00002000000000000000000000000000000000"}'
checks "[$(c build pass)]"
run "$P" --repo o/r --pr 7
eq "$rc" 0
eq "$out" ""
run "$P" --repo o/r --pr 7
eq "$out" "PR #7 1a00001 checks passed (1)"

CASE="no checks reported yet is quiet, not a failure"
checks '' 1 "no checks reported on the 'feat-x' branch"
run "$P" --repo o/r --pr 7
eq "$rc" 0
eq "$out" ""

CASE="--required goes to gh, and no required checks is quiet"
checks '' 1 "no required checks reported on the 'feat-x' branch"
run "$P" --repo o/r --pr 7 --required
eq "$rc" 0
eq "$out" ""
has "$(ghcalls | grep 'pr checks')" "--required"

CASE="any other gh failure exits non-zero"
checks '' 1 "HTTP 502: Bad Gateway"
run "$P" --repo o/r --pr 7
[ "$rc" -ne 0 ] && ok || bad "exit 0 on a gh failure"
has "$err" "502"

# --ref: check runs (the newest run per name counts) plus commit statuses.
run_() { printf '{"id":%s,"name":"%s","status":"%s","conclusion":%s}' "$1" "$2" "$3" "$4"; }
refix() {
  ghfix "api repos/o/r/commits/$SHA/check-runs" "{\"total_count\":9,\"check_runs\":[$1]}"
  ghfix "api repos/o/r/commits/$SHA/status" "{\"sha\":\"$SHA\",\"state\":\"pending\",\"total_count\":0,\"statuses\":[$2]}"
}

CASE="--ref: a re-run that passed replaces the failed run; statuses count"
refix "$(run_ 1 build completed '"failure"'),$(run_ 5 build completed '"success"'),$(run_ 3 lint completed '"neutral"')" \
  '{"context":"ci/legacy","state":"success"}'
run "$P" --repo o/r --ref "$SHA"
eq "$rc" 0
eq "$out" "1a00001 checks passed (3)"

CASE="--ref: quiet while a run or a status is pending"
refix "$(run_ 1 build in_progress null)" ''
run "$P" --repo o/r --ref "$SHA"
eq "$out" ""
refix "$(run_ 1 build completed '"success"')" '{"context":"ci/legacy","state":"pending"}'
run "$P" --repo o/r --ref "$SHA"
eq "$out" ""

CASE="--ref: nothing reported yet is quiet"
refix '' ''
run "$P" --repo o/r --ref "$SHA"
eq "$rc" 0
eq "$out" ""

CASE="--ref: timed out, cancelled and an error status fail"
refix "$(run_ 1 build completed '"timed_out"'),$(run_ 2 test completed '"cancelled"'),$(run_ 3 docs completed '"skipped"')" \
  '{"context":"ci/legacy","state":"error"}'
run "$P" --repo o/r --ref "$SHA"
eq "$out" "1a00001 checks failed: build, ci/legacy, test (4)"

finish
