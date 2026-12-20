# quietwatch

Silent watchers for AI coding agents, packaged as a [Claude Code](https://docs.claude.com/en/docs/claude-code) plugin. It watches GitHub repos, CI runs, mentions, releases, HTTP endpoints, TLS certificates, DNS records, Postgres queries, error logs and post-deploy windows, and wakes the agent's session only when something actually happens.

## Why

An agent session pays for its whole context every time it wakes. A recurring "check the repo every hour" prompt pays that for every "no changes". quietwatch runs the check in a background job that prints nothing while nothing changes and exits only when there is something to act on, so the session wakes once per real event.

## Install

In Claude Code:

```
/plugin marketplace add Andrei-Dr/quietwatch
/plugin install quietwatch@quietwatch
```

Or from a shell: `claude plugin marketplace add Andrei-Dr/quietwatch && claude plugin install quietwatch@quietwatch`.

Requires bash (3.2 or later, so stock macOS works) and `jq`. The `gh-*` checks need an authenticated [`gh`](https://cli.github.com/); the others need `curl`, `openssl`, `dig` or `psql` as noted in their docs.

To make it the default for every watch request, add a line like this to your `~/.claude/CLAUDE.md`:

```
Watchers never wake the session for nothing: use the quietwatch skill for any "watch", "monitor" or "tell me when" request, never a recurring cron or wakeup prompt.
```

## Use

Ask Claude to watch something: "watch this repo and tell me when a PR comes in", "tell me when CI on #42 finishes", "watch the deploy for 30 minutes", "tell me if the cert on example.com gets close to expiring". The skill tells it which check to run and how to handle the result.

Under the hood (the scripts live in `skills/quietwatch/scripts/`):

```bash
quietwatch --name NAME [--every SECS] [--for DUR] [--timeout SECS] [--confirm N] [--fails N] [--diff] [--once] -- CHECK [ARG...]
quietwatch ls            # every watch: live, orphaned, dead, or how it last exited
quietwatch stop NAME     # stop a live watch
```

It runs as a background job (in Claude Code: Bash with `run_in_background`). Its exit is the one notification:

| exit | meaning |
|---|---|
| 0 | the check reported something (or, with `--diff`, its output changed); with `--confirm`, also a report still unconfirmed at the deadline, marked so |
| 2 | `--fails` polls in a row failed or timed out (default 6), or the deadline came while polls were failing or before any finished |
| 3 | the `--for` deadline passed with no change and the last poll that finished succeeded (default 7d); for a deploy window this means "clean" |
| 75 | a watch with that `--name` is already running |

## What the runner handles

- **Event or snapshot mode.** By default a check prints one line per thing worth acting on and nothing otherwise. With `--diff`, any command that prints a status, a SHA or a count becomes a watch: the first output is the baseline and a change ends the watch.
- **Named watches.** `--name` claims the name on the machine: arming it again from another session, or after a context compaction, exits 75 instead of starting a duplicate. `quietwatch ls` lists every watch and `quietwatch stop NAME` ends one.
- **No flapping.** `--confirm N` reports only once N polls in a row see the same thing; a quiet poll in between resets the count.
- **No hung polls.** `--timeout SECS` kills a poll that runs too long and counts it as a failure.
- **No silently blind watches.** A broken check (expired token, network down, missing tool) exits non-zero, and `--fails` failures in a row end the watch with exit 2, so you hear about it.
- **Bounded.** `--for DUR` sets a deadline (default 7 days). A poll cut off by the deadline counts as neither a success nor a failure.
- **No lost events.** A check with state writes `STATE.pending` when it reports, and `--ack` applies it once you have handled the events. If the session dies mid-handling, the events report again instead of vanishing. GitHub cursors use GitHub's own clock with a 120 s margin, because its lists lag behind writes.
- **Your own actions never wake you.** `gh-repo-events` and `gh-mentions` skip your own activity, and `gh-repo-events` skips bots unless you pass `--bots`.
- **Secrets stay out of argv.** Checks take the name of an environment variable (`--url-env`, `--key-env`), because `ps` and `quietwatch ls` show arguments.
- **State outside /tmp.** Each watch keeps its state and a `contract.md` (what to do when it fires) in `~/.claude/quietwatch/NAME/`, so a new or compacted session can pick it up.

## Checks

| check | wakes you when | notable options |
|---|---|---|
| `gh-repo-events` | repos get new PRs, pushes, merges, issues, comments or reviews from anyone but you | several `--repo`s, `--branch`, `--ignore LOGIN`, `--bots` |
| `gh-pr-checks` | CI on a PR or a commit finishes (passed, or which checks failed) | `--pr N` or `--ref SHA`, `--required` |
| `gh-mentions` | someone mentions you or your team, assigns you or asks for your review, in any repo; only while it still asks for you | `--reason`, `--repo` |
| `gh-releases` | a repo publishes a new release | several `--repo`s, `--prerelease` |
| `http-health` | a URL stops answering as expected | `--expect CODE`, `--contains TEXT`, `--max-ms` |
| `tls-expiry` | a certificate is within N days of expiring | `--days`, `--servername` |
| `dns-record` | a DNS record changes or reaches a value (a cutover) | `--type`, `--server`, `--expect` |
| `pg-query` | a read-only SQL query returns rows | `--sql` or `--file`, `--label` |
| `log-classes` | a new class of error shows up in any log command's output | `--match`, `--ignore`, then `-- CMD` |
| `dokploy-deploy` | a [Dokploy](https://dokploy.com) deployment of a commit finishes, fails or is cancelled | `--app`, `--sha` |
| `deploy-window` | any of several checks reports during a post-deploy window; `--summary` then gives a one-line report | `--snapshot`, `--label`, checks joined with `:::` |

You can write your own: any command that prints a line per event and exits non-zero on failure is a check. `skills/quietwatch/references/writing-checks.md` covers state, `--ack`, secrets and metrics.

## Examples

A repo (exit 0 hands the session the events; after handling them, ack and re-arm):

```bash
W=~/.claude/quietwatch/my-repo
gh-repo-events --repo OWNER/REPO --state $W/state.json --init
quietwatch --name my-repo -- gh-repo-events --repo OWNER/REPO --state $W/state.json
gh-repo-events --repo OWNER/REPO --state $W/state.json --ack
```

CI on a PR:

```bash
quietwatch --name pr-42-ci --every 60 --for 3h -- gh-pr-checks --repo OWNER/REPO --pr 42
```

A flaky health endpoint, reported only when two polls in a row agree:

```bash
quietwatch --name api-health --every 60 --confirm 2 -- http-health --url https://example.com/healthz --max-ms 2000
```

A 35-minute post-deploy window (exit 3 means it shipped clean):

```bash
W=~/.claude/quietwatch/ship-1a2b3c4
quietwatch --name ship-1a2b3c4 --every 60 --for 35m -- \
  deploy-window --snapshot $W/window.json --label 1a2b3c4 -- \
    http-health --url https://example.com/healthz --max-ms 2000 ::: \
    log-classes --state $W/log-classes.json -- docker logs --since 5m app
deploy-window --summary $W/window.json
```

## How the skill is laid out

[SKILL.md](skills/quietwatch/SKILL.md) is a short index. `skills/quietwatch/references/` holds one file per topic (GitHub, endpoints, Postgres, deploys, writing your own check, managing watches), which Claude reads only when it needs that topic, so the skill adds little to the context.

## Tests

`tests/run` runs the offline suite (fake `gh`, `curl`, `psql`, `dig` and `openssl` on PATH). `BASH_BIN=/bin/bash tests/run` runs it under macOS bash 3.2. It passes on macOS (bash 3.2 and 5) and Linux.

## License

[MIT](LICENSE)
