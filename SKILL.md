---
name: quietwatch
description: Watch anything (a GitHub repo or PR, a deploy window, a health endpoint, a log, a DB count) without waking the session until something actually happens. Use whenever asked to "watch", "keep an eye on", "monitor", "tell me when", or "set an hourly watcher", and for post-merge deploy watches. Replaces recurring CronCreate / ScheduleWakeup prompts and Monitor heartbeats that wake the session to say "no changes".
---

# quietwatch

Every wake pays the whole session context. A watcher therefore never wakes the session for nothing: "watch X hourly" sets the worst-case latency, not a wake cadence. Run a silent poller with Bash `run_in_background`; its exit is the single notification, and it exits only when there is something to act on.

```bash
Q=~/.claude/skills/quietwatch/scripts
$Q/quietwatch [--every SECS] [--fails N] [--for DUR] [--diff] [--once] -- CMD [ARG...]
```

| exit | meaning | next step |
|---|---|---|
| 0 | the check reported something (or, with `--diff`, its output changed) | handle it, update the check's state, re-arm |
| 2 | `--fails` polls in a row failed (default 6) | fix the check (auth, network), re-arm |
| 3 | the `--for` deadline passed quietly (default 7d) | re-arm if still wanted; for a deploy window this means "clean" |

Defaults: poll every 300 s. `--once` runs one poll and prints the events or "no changes": use it to test a check before arming.

## Writing a check

- **Event mode (default):** the check prints one line per thing worth acting on and nothing otherwise. It exits non-zero on any failure (`set -euo pipefail`), so a half-failed poll is a failure, never news.
- **`--diff`:** for snapshot output (a status, a SHA, a count). Keep the output stable: no timestamps.
- **State lives under `~/.claude/quietwatch/<watch>/`**, never in /tmp (it gets cleared). Keep the handling contract for the watch there too (`contract.md`), so a compacted or new session knows what to do when it fires.
- **No lost events:** on exit 0 the first line gives the poll's start time. After handling, set the check's `last_check` to that time, not to "now".
- **Your own actions never wake you:** filter out your own user (`gh-repo-events` does).

## Recipes

**A GitHub repo** (new PRs, pushes, merges, main moving, issues, comments, reviews by anyone but you):

```bash
W=~/.claude/quietwatch/<name>
$Q/gh-repo-events --repo OWNER/REPO --state $W/state.json --init      # once
$Q/quietwatch --every 300 -- $Q/gh-repo-events --repo OWNER/REPO --state $W/state.json   # run_in_background
```

Bots (`*[bot]`, `app/*` PR authors) are skipped by default; `--bots` brings them back, and `--ignore LOGIN` (repeatable) skips another author. Comments, issues and reviews skip you too, but PR heads do not: someone else pushing to your PR still wakes you.

After handling, write the PR heads and main you actually handled into `state.json` (a push that landed during your review must still wake you) and set `last_check` to the poll start time.

**A deploy window** (wake on the first regression, or once at the end):

```bash
$Q/quietwatch --every 120 --for 35m -- $W/deploy-check    # run_in_background
```

`deploy-check` prints a line only on a regression: health not 200, a new error class in the logs, an error rate over its baseline. Exit 3 means the window was clean: report "shipped clean" with the numbers.

**A health endpoint:**

```bash
$Q/quietwatch --every 60 --for 30m -- sh -c 'c=$(curl -s -o /dev/null -w "%{http_code}" https://HOST/healthz); [ "$c" = 200 ] || echo "healthz $c"'
```

## Never

- A recurring CronCreate / ScheduleWakeup prompt whose usual answer is "no changes".
- A Monitor for a long watch: it expires after 30 minutes at most, and every re-arm is a wake.
- Watch tools, state or contracts in /tmp.
