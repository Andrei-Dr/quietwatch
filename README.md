# quietwatch

Silent pollers for AI coding agents, packaged as a [Claude Code](https://docs.claude.com/en/docs/claude-code) plugin. Watch a GitHub repo, a deploy window, a health endpoint, or anything you can check from a shell, without waking the agent's session until something actually happens.

## Why

An agent session pays for its whole context every time it wakes. A recurring "check the repo every hour" prompt pays that for every "no changes". quietwatch runs the check in a background job that prints nothing while nothing changes and exits only when there is something to act on, so the session wakes once per real event.

## Install

In Claude Code:

```
/plugin marketplace add Andrei-Dr/quietwatch
/plugin install quietwatch@quietwatch
```

Or from a shell: `claude plugin marketplace add Andrei-Dr/quietwatch && claude plugin install quietwatch@quietwatch`.

Requires bash and `jq`. `gh-repo-events` also needs an authenticated [`gh`](https://cli.github.com/).

## Use

Ask Claude to watch something ("watch this repo and tell me when a PR comes in", "watch the deploy for 30 minutes"); the skill tells it how. Under the hood:

```bash
quietwatch [--every SECS] [--fails N] [--for DUR] [--diff] [--once] -- CMD [ARG...]
```

It runs as a background job (in Claude Code: Bash with `run_in_background`). The check `CMD` prints one line per thing worth acting on and nothing otherwise.

| exit | meaning |
|---|---|
| 0 | the check reported something (or, with `--diff`, its output changed) |
| 2 | `--fails` polls in a row failed (default 6) |
| 3 | the `--for` deadline passed with no change (default 7d) |

`gh-repo-events` is a ready-made check for one GitHub repo: new PRs, pushes, merges, main moving, new issues, comments and reviews, by anyone but you (bots are skipped unless `--bots`).

```bash
gh-repo-events --repo OWNER/REPO --state ~/.claude/quietwatch/my-repo/state.json --init
quietwatch --every 300 -- gh-repo-events --repo OWNER/REPO --state ~/.claude/quietwatch/my-repo/state.json
```

Both scripts live in `skills/quietwatch/scripts/`. [SKILL.md](skills/quietwatch/SKILL.md) has the full rules and more recipes (deploy windows, health endpoints).

## License

[MIT](LICENSE)
