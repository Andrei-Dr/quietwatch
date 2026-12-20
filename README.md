# quietwatch

Silent pollers for AI coding agents, packaged as a [Claude Code](https://docs.claude.com/en/docs/claude-code) plugin. Watch a GitHub repo, a CI run, a deploy, an endpoint, a log or a database query without waking the agent's session until something actually happens.

## Why

An agent session pays for its whole context every time it wakes. A recurring "check the repo every hour" prompt pays that for every "no changes". quietwatch runs the check in a background job that prints nothing while nothing changes and exits only when there is something to act on, so the session wakes once per real event.

## Install

In Claude Code:

```
/plugin marketplace add Andrei-Dr/quietwatch
/plugin install quietwatch@quietwatch
```

Or from a shell: `claude plugin marketplace add Andrei-Dr/quietwatch && claude plugin install quietwatch@quietwatch`.

Requires bash (3.2 or later) and `jq`. The `gh-*` checks need an authenticated [`gh`](https://cli.github.com/); the others need `curl`, `openssl`, `dig` or `psql` as noted in their docs.

## Use

Ask Claude to watch something ("watch this repo and tell me when a PR comes in", "tell me when CI finishes", "watch the deploy for 30 minutes"). The skill tells it how. Under the hood:

```bash
quietwatch --name NAME [--every SECS] [--for DUR] [--timeout SECS] [--confirm N] [--fails N] [--diff] [--once] -- CHECK [ARG...]
quietwatch ls            # every watch: live, orphaned, or how it last exited
quietwatch stop NAME
```

It runs as a background job (in Claude Code: Bash with `run_in_background`). The check prints one line per thing worth acting on and nothing otherwise.

| exit | meaning |
|---|---|
| 0 | the check reported something (or, with `--diff`, its output changed); with `--confirm`, also a report still unconfirmed at the deadline, marked so |
| 2 | `--fails` polls in a row failed or timed out (default 6), or the deadline came while polls were failing or before any finished |
| 3 | the `--for` deadline passed with no change and the last poll that finished succeeded (default 7d) |
| 75 | a watch with that `--name` is already running |

## Checks

| check | wakes you when |
|---|---|
| `gh-repo-events` | one or more repos get new PRs, pushes, merges, issues, comments or reviews from anyone but you |
| `gh-pr-checks` | CI on a PR or commit finishes |
| `gh-mentions` | someone mentions you, assigns you or asks for your review |
| `gh-releases` | a repo publishes a new release |
| `http-health` | a URL stops answering as expected (status, body, latency) |
| `tls-expiry` | a certificate is close to expiring |
| `dns-record` | a DNS record changes or reaches a value |
| `pg-query` | a read-only SQL query returns rows |
| `log-classes` | a new class of error shows up in a log |
| `dokploy-deploy` | a [Dokploy](https://dokploy.com) deployment of a commit finishes or fails |
| `deploy-window` | anything regresses during a post-deploy window |

```bash
W=~/.claude/quietwatch/my-repo
gh-repo-events --repo OWNER/REPO --state $W/state.json --init
quietwatch --name my-repo -- gh-repo-events --repo OWNER/REPO --state $W/state.json
# it exits with the events; after handling them:
gh-repo-events --repo OWNER/REPO --state $W/state.json --ack
```

Secrets never go in a check's arguments: checks take the name of an environment variable (`--url-env`, `--key-env`), because `ps` and `quietwatch ls` show argv.

The scripts live in `skills/quietwatch/scripts/`. [SKILL.md](skills/quietwatch/SKILL.md) is the index, and `skills/quietwatch/references/` holds one file per topic (GitHub, endpoints, Postgres, deploys, writing your own check, managing watches), loaded only when needed.

## Tests

`tests/run` runs the offline suite (fake `gh`, `curl`, `psql`, `dig` and `openssl` on PATH). `BASH_BIN=/bin/bash tests/run` runs it under macOS bash 3.2.

## License

[MIT](LICENSE)
