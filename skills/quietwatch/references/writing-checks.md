# Writing a check

A check is any executable that polls once and reports. `quietwatch` runs it every `--every` seconds. `$Q` is the scripts directory defined in SKILL.md.

## Output and exit status

- **Event mode (the default):** print one line per thing worth acting on, nothing otherwise, and exit 0. quietwatch ends the watch at the first poll with output.
- **Snapshot mode (`quietwatch --diff`):** print a stable snapshot (a status, a SHA, a count; no timestamps). The first poll is the baseline; the watch ends when the output changes.
- **Failure:** exit non-zero when the poll itself could not run (auth, the network to an API, a missing tool). Start with `set -euo pipefail`, so a half-failed poll is a failure, never news. quietwatch gives up after `--fails` failures in a row (exit 2).
- **Decide per check what "down" means.** When the watched thing being unreachable *is* the news (a health check), print it as an event. Exit non-zero only when the check cannot judge.
- **Usage:** `--help` prints usage to stdout and exits 0; a bad argument exits 64.
- Start each event line with what changed (`main moved to 1a2b3c4`, `healthz 502`), so a reader gets it from the first words. With several targets, prefix `[target] `.

## State and --ack

A stateful check keeps its state as JSON in a file the caller names (`--state FILE`), under `~/.claude/quietwatch/<watch>/`.

- A poll that reports events writes the new state to `FILE.pending` and leaves `FILE` alone.
- `CHECK --state FILE --ack` applies the pending state once you have handled the events. Top-level keys in `FILE.pending` replace those in `FILE`; other keys stay.
- A quiet poll writes `FILE` directly (the cursor moves on, and changes you made yourself are absorbed) and deletes a stale `FILE.pending`.
- So nothing is lost: an event that lands while you handle the last one is not in the pending state, and the next poll reports it. Never edit `FILE` by hand to mark something handled.
- With no state file, the first poll initializes it and reports nothing (or the check has an explicit `--init`).

## Your own actions

A check filters out what you did yourself: your GitHub login, your pushes and merges. Otherwise every merge you make wakes you.

## Secrets

Never put a secret in a check's arguments: `ps` shows them, and `quietwatch ls` records the command line.

- Take the name of an environment variable (`--url-env DATABASE_URL`, `--key-env API_KEY`) and read it with `qw_secret NAME`.
- Send a header to curl with `qw_curl_header` (a curl config on stdin), never with `-H`.
- Never print a secret, in errors either.

## Metrics

When `QW_METRICS` names a file, a check appends `KEY VALUE` lines for what it measured (`http_status 200`, `http_ms 84`, `rows 0`) with `qw_metric`. `deploy-window` collects them, so a clean window ends with the numbers.

## Portability

Target bash 3.2 (macOS `/bin/bash`) and both BSD and GNU tools.

- No associative arrays, `mapfile`, `${x,,}`, `date -d` (except as the fallback after BSD `date -r`, as `qw_utc` does), `sed -i`, `grep -P`, `readlink -f`, `timeout` or `flock`.
- Bound every network call: `curl --max-time`, `PGCONNECT_TIMEOUT`, `dig +time=N +tries=N`. quietwatch also kills a poll that outlives its `--timeout` and counts it as failed, which is the only bound on tools like `gh`.
- Start curl with `-q` so `~/.curlrc` can't change the result.
- Expand a possibly empty array as `${a[@]+"${a[@]}"}` under `set -u`.
- A cleanup trap checks `qw_in_main` before it removes anything: a child killed right after its fork (a watchdog, when the command ends fast) runs the parent's traps under bash 5, with the parent's `$$` and, briefly, its `BASHPID`. `qw_tmp` does this for you.

## Helpers

Source the shared helpers from a script in `$Q` (this resolves symlinks to the script):

```bash
src=$0; while [ -L "$src" ]; do l=$(readlink "$src"); case $l in /*) src=$l ;; *) src=$(dirname "$src")/$l ;; esac; done
# shellcheck source-path=SCRIPTDIR source=lib/qw.sh
. "$(cd "$(dirname "$src")" && pwd)/lib/qw.sh"
```

| helper | does |
|---|---|
| `qw_die MSG [CODE]` | print `<check>: MSG` to stderr, exit CODE (default 1) |
| `qw_usage TEXT` | print usage to stderr, exit 64 |
| `qw_now` | the UTC time, `2026-01-02T03:04:05Z` |
| `qw_utc EPOCH` | that epoch time in UTC, same format |
| `qw_secs DUR` | `90`, `5m`, `2h`, `7d` in seconds |
| `qw_tmp` | set `$tmp` to a new scratch dir, removed at exit by the script only |
| `qw_in_main` | true in the script itself, false in a forked child |
| `qw_secret NAME` | the value of environment variable NAME; exit 64 if unset |
| `qw_curl_header NAME VALUE ARGS...` | curl with a header that never reaches argv |
| `qw_write FILE` | write stdin to FILE atomically; an empty write is refused and FILE kept |
| `qw_json_write FILE` | the same, and only valid JSON lands: use it for state files |
| `qw_save_state FILE EVENTS` | the end of a poll: stdin to `FILE.pending` if EVENTS is 1, else to `FILE` |
| `qw_pending_write FILE`, `qw_ack FILE` | the `--ack` protocol above |
| `qw_metric KEY VALUE` | record a measurement when `QW_METRICS` is set |

## Testing

`$Q/quietwatch --once -- CHECK ...` runs one poll and prints its events or "no changes". The repo's `tests/run` runs the suite offline, with fake `gh`, `curl`, `psql` and `dig` first on PATH.
