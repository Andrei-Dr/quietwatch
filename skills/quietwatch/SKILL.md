---
name: quietwatch
description: Watch a repo, CI, mentions, releases, deploys, endpoints, certs, DNS, logs or DB queries without waking the session until something happens. Use for any "watch", "monitor" or "tell me when" request.
---

# quietwatch

Every wake pays the whole session context, so a watcher never wakes the session for nothing: "watch X hourly" sets the worst-case latency, not a wake cadence. Run a silent poller under Bash `run_in_background`. Its exit is the single notification, and it exits only when there is something to act on.

```bash
Q="${CLAUDE_SKILL_DIR}/scripts"      # the references call this directory $Q
$Q/quietwatch --name NAME [--every SECS] [--for DUR] [--timeout SECS] [--confirm N] [--fails N] [--diff] [--once] -- CHECK [ARG...]
$Q/quietwatch ls                       # every watch: live, orphaned, or how it last exited
$Q/quietwatch stop NAME                # stop a live watch
```

| exit | meaning | next step |
|---|---|---|
| 0 | the check reported something (with `--diff`: its output changed), or the deadline came while a `--confirm` report was still unconfirmed (first line says so) | handle it, `--ack` the check if it has one, re-arm |
| 2 | `--fails` polls in a row failed or outlived `--timeout` (default 6), or the deadline came while polls were failing or before any finished | fix the check (auth, network), re-arm |
| 3 | the `--for` deadline passed (default 7d) and the last poll that finished succeeded quietly | re-arm if still wanted; for a deploy window this means "clean" |
| 75 | a watch with this `--name` is already running | leave it; don't start a second one |

It polls every 300 s by default. Test a check with `--once` before arming it. A watch's state and its handling contract (`contract.md`: what to do when it fires) live in `~/.claude/quietwatch/NAME/`, never in /tmp.

## Checks

Read the reference for a check before you arm it.

| check | wakes you when | reference |
|---|---|---|
| `gh-repo-events` | a repo gets PRs, pushes, merges, issues, comments or reviews from anyone but you | `references/github.md` |
| `gh-pr-checks` | CI on a PR or commit finishes | `references/github.md` |
| `gh-mentions` | someone mentions you, assigns you or asks for your review, in any repo | `references/github.md` |
| `gh-releases` | a repo publishes a new release | `references/github.md` |
| `http-health` | a URL stops answering as expected (status, body, latency) | `references/endpoints.md` |
| `tls-expiry` | a certificate is close to expiring | `references/endpoints.md` |
| `dns-record` | a DNS record changes or reaches a value | `references/endpoints.md` |
| `pg-query` | a read-only SQL query returns rows | `references/postgres.md` |
| `log-classes` | a new class of error shows up in a log | `references/deploys.md` |
| `dokploy-deploy` | a Dokploy deployment of a commit finishes or fails | `references/deploys.md` |
| `deploy-window` | anything regresses during a post-deploy window | `references/deploys.md` |

To write your own check, or for the `--ack` protocol, secrets and metrics, read `references/writing-checks.md`. To name, list, stop or hand off watches, read `references/managing-watches.md`.

## Never

- A recurring CronCreate / ScheduleWakeup prompt whose usual answer is "no changes".
- A Monitor for a long watch: it expires after 30 minutes at most, and every re-arm is a wake.
- Watch tools, state or contracts in /tmp.
- A secret in a check's arguments: pass the name of an environment variable instead (`--url-env`, `--key-env`).
- Marking events handled by editing a state file by hand: use the check's `--ack`.
