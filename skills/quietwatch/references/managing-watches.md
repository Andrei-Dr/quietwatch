# Managing watches

A named watch is registered on disk. You can list it, stop it, and pick it up again after a compaction or from a new session.

## Names

`$Q/quietwatch --name NAME … -- CHECK …` registers the watch under NAME.

- **Format:** NAME matches `[a-z0-9][a-z0-9._-]*` (`repo-events`, `pr-123-ci`, `api.health`). Anything else exits 64.
- **One per name:** only one watch per name runs at a time. Starting a second prints `quietwatch: NAME is already running (pid N since <UTC>)` and exits 75. Leave the running one alone; don't start another under a new name. A `.run` that has no pid yet counts as a watch starting up for its first 5 s, and a starter that finds another pid in its own lock right after taking it (a starter that stalled past those 5 s and was taken over) exits 75 too: the pid is written only if none is there yet.
- **`--once`** skips the registry, so you can test a watch's check while the watch runs. For a stateful check, it still writes the state like any poll.
- **Always name a watch** that should outlive this conversation. Without `--name`, nothing records it.

## The watch directory

Everything about watch NAME lives in `~/.claude/quietwatch/NAME/` (the root is `$QUIETWATCH_HOME` when that is set). Never use /tmp.

```
~/.claude/quietwatch/NAME/
  contract.md          you write it: what fires, how to handle each line, how to ack and re-arm
  state*.json          the check's state (--state); state.json.pending after a reporting poll
  .run/                exists only while the watch runs (the lock and its registry entry)
    pid start started cmd every deadline cwd session owner_pid
  last                 how the watch last ended
```

- **`.run/` entries:**
  - `cmd` is the check's command line, quoted, so it can never hold a secret. Pass secrets by environment variable name.
  - `session` is the Claude session id.
  - `owner_pid` is the Claude process that armed the watch.
  - `start` is when `pid` started: its start time in clock ticks from `/proc/PID/stat` on Linux, which a clock step never changes, and `ps -o lstart=` (C locale, UTC) on macOS. A process counts as the watch only if its start time matches and its command line holds `--name NAME`, so a recycled pid is never mistaken for it.
- **`last`** has a first line of `exit=N at=<UTC> line=<first line>`, then `every=` and `cmd=`.
  - On exit 0, `line` is the first thing the check reported.
  - On exit 2 or 3, it is quietwatch's own message.
  - On 143 or 130, it is the signal that stopped the watch. A watch started as a background job by a non-interactive shell (`run_in_background`) inherits SIGINT ignored, which a shell cannot trap, so neither Ctrl-C nor `kill -INT` stops it and 130 shows up only for a foreground watch. Use `stop NAME` (TERM).

## quietwatch ls

```bash
$Q/quietwatch ls
```

It prints one row per watch, with these columns: NAME, STATUS, PID, SINCE/AT, EVERY, CMD (CMD is cut at about 80 characters).

| STATUS | meaning | what to do |
|---|---|---|
| `live` | running, and the session that armed it is alive | nothing; its exit will wake that session |
| `orphaned` | running, but the Claude process that armed it is gone, so its exit would wake nobody | `$Q/quietwatch stop NAME`, then re-arm it from a live session |
| `dead` | `.run` is there but its process is gone (kill -9, reboot) | re-arm (the new watch takes over the stale lock), or `stop NAME` to clear it |
| `exited 0` | it fired; or, with `--confirm`, the deadline came while a report was still unconfirmed (its first line says `unconfirmed (K of N polls)`) | if `state*.json.pending` exists, the lines were never acked: handle them, ack, re-arm |
| `exited 2` | its check kept failing, or the deadline came while polls were failing or before any poll finished | run the check by hand (`--once`), fix auth or network, re-arm |
| `exited 3` | its deadline passed, and the last poll that finished succeeded quietly (a poll the deadline cuts off doesn't count) | re-arm if still wanted; for a deploy window, that means clean |
| `exited 143` / `exited 130` | stopped by TERM or INT | re-arm only if it should still run |

## quietwatch stop

```bash
$Q/quietwatch stop NAME
```

It sends TERM to the watch's process, after checking that the process really is that watch (its command line and start time), and waits up to 5 s. The watch then kills its running check with the check's whole process group.

- **Exit codes:** 0 when the watch stopped; 1 when it was not running, or was still running after 5 s.
- **Stopping a dead watch** clears its stale `.run` and still exits 1. A stale `.run` is renamed aside before it is deleted, so it can never remove the lock of a watch that took it over meanwhile. If that lock changed hands and another starter has taken the name by then, it stays in `.run.stale.PID.N` and stderr says so: two watches may run under the name, so check `ls` and stop one.
- **Stopping one of your own watches wakes you:** the session that armed it gets its exit (143) as a notification. That wake is expected; ignore it.

## Re-arm after a compaction or in a new session

A background task belongs to the session that started it. A compaction keeps the session, so its watches stay live and still wake you; what you lost is how to handle them. A new session owns none of the old watches: they show as orphaned once the old session has exited, or are gone.

1. Run `$Q/quietwatch ls`.
2. For each watch you own, read `~/.claude/quietwatch/NAME/contract.md`.
3. If a `*.pending` file sits next to the watch's state, the last batch was never acked. Run the check once (`$Q/quietwatch --once -- CHECK …`) to see the lines again. Handle them, then ack.
4. Then, by status:
   - **live:** leave it. After a compaction it is still yours.
   - **orphaned:** `stop` it, then re-arm it as below.
   - **dead or exited:** re-arm with the exact command in the contract, under Bash `run_in_background`.
5. If a re-arm exits 75, the watch is live somewhere. Check `ls`; if it shows orphaned, stop it and re-arm.

## contract.md

Write it when you arm the watch, and update it when the handling changes. It is what a future you reads with no other context.

```markdown
# NAME

Purpose: why this watch exists, and when to retire it.
Armed: <UTC>

## Arm (Bash run_in_background)
$Q/quietwatch --name NAME --every 300 --for 7d -- $Q/CHECK ARGS

## When it fires
- `LINE PATTERN`: what to do (who to tell, what to run, what to check)
- `OTHER PATTERN`: what to do
- anything else: read it, decide, note the decision below

## Then
$Q/CHECK ARGS --ack        # stateful checks only
re-arm with the Arm command

## Exit 2 / exit 3
2: likely causes and the fix. 3: re-arm, or retire the watch.

## Standing context
Repos, people and decisions already made; what "done" means.
```
