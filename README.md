# quietwatch

Silent pollers for AI coding agents, built as a [Claude Code](https://docs.claude.com/en/docs/claude-code) skill. Watch a GitHub repo, a deploy window, a health endpoint, or anything you can check from a shell, without waking the agent's session until something actually happens.

## Why

An agent session pays for its whole context every time it wakes. A recurring "check the repo every hour" prompt pays that for every "no changes". quietwatch runs the check in a background job that prints nothing while nothing changes and exits only when there is something to act on, so the session wakes once per real event.

## Install

```bash
git clone https://github.com/Andrei-Dr/quietwatch ~/.claude/skills/quietwatch
```

Requires bash and `jq`. `gh-repo-events` also needs an authenticated [`gh`](https://cli.github.com/).

## Use

```bash
Q=~/.claude/skills/quietwatch/scripts
$Q/quietwatch [--every SECS] [--fails N] [--for DUR] [--diff] [--once] -- CMD [ARG...]
```

Run it as a background job (in Claude Code: Bash with `run_in_background`). The check `CMD` prints one line per thing worth acting on and nothing otherwise.

| exit | meaning |
|---|---|
| 0 | the check reported something (or, with `--diff`, its output changed) |
| 2 | `--fails` polls in a row failed (default 6) |
| 3 | the `--for` deadline passed with no change (default 7d) |

Watch a GitHub repo for new PRs, pushes, merges, main moving, new issues, comments and reviews by anyone but you:

```bash
W=~/.claude/quietwatch/my-repo
$Q/gh-repo-events --repo OWNER/REPO --state $W/state.json --init
$Q/quietwatch --every 300 -- $Q/gh-repo-events --repo OWNER/REPO --state $W/state.json
```

[SKILL.md](SKILL.md) has the full rules and more recipes (deploy windows, health endpoints).

## License

[MIT](LICENSE)
