# Deploys and logs

Three checks for shipping: `dokploy-deploy` waits for a deployment, `log-classes` spots new kinds of errors, and `deploy-window` runs several checks at once through a post-deploy window. The post-merge recipe at the end puts them together.

## dokploy-deploy

```bash
$Q/dokploy-deploy --app APP_ID --sha SHA [--url-env NAME] [--key-env NAME]
```

- Reads `GET <url>/api/deployment.all?applicationId=APP_ID` and finds the newest deployment (by `createdAt`) whose description carries the commit. SHA is 7 or more hex characters, matched as the prefix of a full 40-character SHA in the description.
- Quiet while no such deployment exists yet, or while it is `queued` or `running`. Then it prints one of:

| line | status |
|---|---|
| `deploy 1a2b3c4 done in 95s` | `done` |
| `deploy 1a2b3c4 failed: <errorMessage>` | `error` (`no message` when Dokploy gave none) |
| `deploy 1a2b3c4 cancelled` | `cancelled` |
| `deploy 1a2b3c4 status <s>` | anything else |

- `--url-env` names the variable with the Dokploy base URL (default `DOKPLOY_URL`), and `--key-env` the one with the API key (default `DOKPLOY_API_KEY`). The key travels as an `x-api-key` header on curl's stdin, never in argv, and is never printed.
- An HTTP error, or a body that is not a JSON array, is a **failed poll**.
- Metrics: `deploy_status`, plus `deploy_secs` once it has finished.

## log-classes

```bash
$Q/log-classes --state FILE [--match ERE] [--ignore ERE]... [--timeout SECS] -- CMD [ARG...]
$Q/log-classes --state FILE --ack
```

- `CMD` prints recent log lines and exits: `docker logs --since 10m app`, `journalctl -u app --since -10min`, or either over `ssh`. Never `-f`: `--timeout` (default 120 s) kills a command that doesn't end, and the poll fails. Both its stdout and its stderr are read, because `docker logs` replays the container's stderr on its own stderr. A command that exits non-zero fails the poll.
- **Selected lines:** lines that match `--match` (default `error|fatal|panic|exception|traceback`, in any case; a custom ERE is case-sensitive) and match no `--ignore`.
- **Classes:** each line is folded into a class. Timestamps, UUIDs, IPs, hex runs of 8 or more, numbers and quoted strings become placeholders, whitespace collapses, and the result is cut to 160 characters. So `request 3f2b... from 10.0.0.12 failed after 123 ms` and the same error a minute later are one class. ANSI colors and CRs are stripped first.
- **First poll:** everything seen becomes a silent baseline.
- **Later polls:** each class not in the state prints `new error class (N lines): <first such line>`. The new state waits in `FILE.pending` until you run `--ack`; until then, every poll reports it again. A quiet poll drops a stale `FILE.pending`.
- Make the log window (`--since`) at least as long as the poll interval. Overlap is harmless, because a class is only new once.
- Metrics: `error_lines`, `error_classes` and `new_classes`, all for this poll.

## deploy-window

```bash
$Q/deploy-window --snapshot FILE --label LABEL -- CHECK [ARGS] [::: CHECK [ARGS]]...
$Q/deploy-window --summary FILE
```

- **Each poll** runs every check in turn, each with its own `QW_METRICS`. A bare check name (`http-health`) is found in `$Q` first.
- **Events** are prefixed with the check name: `[http-health] https://example.com/healthz answered 502 (expected 200)`. A repeated check gets `[http-health#2]`.
- If any check printed events, the poll prints them and exits 0, even if another check failed. Otherwise a failed check fails the poll: `deploy-window: failed: NAME (exit N)` goes to stderr, after the tail of that check's stderr. A failed check's stdout is not an event, as in quietwatch itself.
- **Snapshot FILE** (JSON, rewritten every poll, on every exit path) holds `label`, `started`, `polls` and `last`, and for each check `polls`, `events`, `failures`, `last_exit`, and `metrics: {key: {last, min, max}}`. `min` and `max` are kept for numeric values only.
- **Label:** the same `--label` continues the window's counters; a new label starts afresh. Use the commit SHA, so re-arming after a handled event keeps the window and the next deploy starts a new one.
- **`--summary FILE`** prints one line for the report. A metric that never changed shows its value, and one that moved shows its maximum:

```
1a2b3c4: 35 polls over 35m; http-health: http_status 200, http_ms max 312; log-classes: error_lines max 2, error_classes max 1, new_classes 0
```

## Post-merge recipe

The default flow after merging a commit `SHA` that auto-deploys through Dokploy, using a watch directory `~/.claude/quietwatch/ship-1a2b3c4/`:

**0. Before the merge, baseline the error classes** on a long stretch of the current release, so the window flags only what the new release adds:

```bash
W=~/.claude/quietwatch/ship-1a2b3c4
$Q/log-classes --state $W/log-classes.json -- docker logs --since 24h app
```

**1. Wait for the deploy** (exit 0 on done, failed or cancelled):

```bash
$Q/quietwatch --name ship-1a2b3c4 --every 30 --for 45m -- $Q/dokploy-deploy --app APP_ID --sha SHA
```

If it says `failed` or `cancelled`, stop and read the deployment log. Exit 3 means no deployment of that commit appeared in 45 minutes: check the auto-deploy hook.

**2. Watch a 35-minute window:**

```bash
$Q/quietwatch --name ship-1a2b3c4 --every 60 --for 35m -- \
  $Q/deploy-window --snapshot $W/window.json --label SHA -- \
    http-health --url https://example.com/healthz --max-ms 2000 ::: \
    log-classes --state $W/log-classes.json -- docker logs --since 5m app ::: \
    pg-query --url-env DATABASE_URL --label stuck-jobs \
      --sql "SELECT count(*) FROM jobs WHERE state = 'failed' HAVING count(*) > 5"
```

The pg-query line is optional: add one when the release touches something a query can see.

**3. Read the exit:**

| exit | meaning | next step |
|---|---|---|
| 3 | the window passed with no events: **clean** | run `$Q/deploy-window --summary $W/window.json` and put the line in the "shipped clean" report |
| 0 | a check reported a regression | read the prefixed lines and the snapshot, then fix or roll back; for a log class you accept, `$Q/log-classes --state $W/log-classes.json --ack`; re-arm with the same label to finish the window |
| 2 | checks kept failing (auth, network, a missing tool) | fix the check, re-arm with the same label |

Re-arming with the same `--label` continues the counters, so the summary still covers the whole window. The `--for` deadline restarts with each re-arm. Shorten it to the time left if the window must end on schedule.

## Notes

- `--confirm 2` on the quietwatch command line suits a flaky endpoint, but it applies to the whole window: every check's events then need two polls in a row.
- Keep state files, snapshots and query files in the watch directory, never in /tmp.
