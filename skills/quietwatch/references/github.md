# GitHub checks

Four checks, all built on `gh` (run `gh auth status` first) and `jq`. Each one skips what you did yourself, so your own merges and pushes never wake you. In the commands below, `W` is the watch's directory, `~/.claude/quietwatch/NAME`.

| check | state | wakes you when |
|---|---|---|
| `gh-repo-events` | yes, `--ack` | anyone else opens, pushes to or closes a PR, moves a watched branch, opens an issue, comments or reviews |
| `gh-pr-checks` | none | CI on a PR or commit is done |
| `gh-mentions` | yes, `--ack` | a notification asks for you: a review request, a mention, a team mention or an assignment |
| `gh-releases` | yes, `--ack` | a repo publishes a new release |

## The loop: handle, ack, re-arm

The three stateful checks follow the same loop. Every command below runs under Bash `run_in_background` unless it is a one-off.

```bash
W=~/.claude/quietwatch/repo-events
$Q/gh-repo-events --repo OWNER/REPO --state $W/state.json --init           # once, one-off
$Q/quietwatch --name repo-events --every 300 --for 7d -- \
  $Q/gh-repo-events --repo OWNER/REPO --state $W/state.json                  # background
```

When the watch exits 0:

1. Read the lines after the first one (`quietwatch: change found by the poll started at <UTC>`). Handle each one, as `$W/contract.md` says.
2. Ack: `$Q/gh-repo-events --repo OWNER/REPO --state $W/state.json --ack`. This applies `state.json.pending`, which the reporting poll wrote. The same `--repo` and `--state` arguments, plus `--ack`.
3. Re-arm with the same `quietwatch` command.

What to know:

- **If you skip the ack, the watch fires again on its first poll** with the same lines. The state still says they are new.
- **Nothing is lost while you handle a batch.** Something that lands after the reporting poll is not in the pending state, so the next poll reports it.
- **Never edit `state.json` by hand to mark lines handled.** Use `--ack`.
- **`quietwatch --once -- CHECK …` is a real poll.** It writes the state (or `.pending`) like any other poll.
- **A missing state file is initialized silently on the first poll.** `--init` does the same thing explicitly.

## gh-repo-events

```bash
$Q/gh-repo-events --repo OWNER/REPO --state FILE [--branch NAME]... [--ignore LOGIN]... [--bots] [--init | --ack]
```

| line | meaning |
|---|---|
| `new PR #N <sha7>: TITLE` | someone else opened a PR |
| `PR #N new head <sha7>` | someone pushed to a PR; for a PR from a fork, this includes you |
| `PR #N closed or merged` | someone else closed or merged a PR |
| `<branch> moved to <sha7>` | the default branch, or a `--branch`, moved |
| `<branch> deleted` | a `--branch` was deleted |
| `new issue #N by LOGIN: TITLE` | a new issue |
| `comment on #N by LOGIN at <UTC>` | an issue or PR comment, new or edited |
| `review comment on PR #N by LOGIN` | an inline review comment |
| `review on PR #N by LOGIN: STATE` | a submitted review (APPROVED, CHANGES_REQUESTED, COMMENTED) |

- **Default branch:** it is read from the repo, so the line is `main moved to …` on a `main` repo and `trunk moved to …` on a `trunk` repo. The state key stays `main` whatever the branch is called. A wrapper that greps `^main moved` keeps working on `main` repos.
- **Your own moves:** a moved branch or same-repo PR head is checked against the repo's activity feed. When every push and merge since the stored head is yours, the move is silent. If anyone else is in between, or the feed has not caught up yet, it reports. A PR you closed or merged is dropped silently, and so is a new PR you opened.
- **`--branch NAME`** (repeatable): also watch that head. The first time a branch is seen it becomes a silent baseline. A branch watched before it exists is stored as `""`, so its creation reports as `NAME moved to <sha7>`.
- **Bots** (logins ending in `[bot]`, and `app/NAME` PR authors) are skipped unless you pass `--bots`. A bot's PR is never stored, so closing it never wakes you. `--ignore LOGIN` (repeatable) skips one more author. A review is filtered on the reviewer, not the PR author: a person approving a bot's PR reports.
- **Several repos:** repeat `--repo`. `--state` is then a directory holding `OWNER_REPO.json`, one file per repo. Every line is prefixed `[OWNER/REPO] `, and `--init` and `--ack` cover all the repos. If gh fails on any repo, the poll fails without writing that repo's state.
- **State:** `{"prs": {"N": {"head": SHA}}, "main": SHA, "branches": {NAME: SHA}, "last_check": UTC, "seen": {KEY: UTC}}`. Other keys, and extra fields in a PR entry, are kept through polls, `--init` and `--ack`. `last_check` is the `Date` header of the poll's first API call minus 120 s: GitHub's clock, so a local clock that runs ahead skips nothing, with a margin because its lists show some items a little after their timestamp. `seen` holds the issues, comments, review comments and reviews already reported inside that margin, so none reports twice; keys older than `last_check` are dropped.

Watch three repos plus a release branch:

```bash
W=~/.claude/quietwatch/team-repos
$Q/quietwatch --name team-repos --every 300 --for 7d -- $Q/gh-repo-events \
  --repo OWNER/API --repo OWNER/WEB --repo OWNER/INFRA --branch release --state $W/states
# after handling: the same --repo/--state arguments, with --ack instead of --branch
$Q/gh-repo-events --repo OWNER/API --repo OWNER/WEB --repo OWNER/INFRA --state $W/states --ack
```

## gh-pr-checks

```bash
$Q/gh-pr-checks --repo OWNER/REPO (--pr N | --ref SHA) [--required]
```

| line | meaning |
|---|---|
| `PR #N <sha7> checks passed (k)` | every check on the PR head finished green (a skipped check counts as passed) |
| `PR #N <sha7> checks failed: NAME, NAME (k)` | done, and these failed or were cancelled |
| `<sha7> checks passed (k)` / `<sha7> checks failed: …` | the same, for `--ref` |

- **Quiet** while any check is pending, and while none has been reported yet. A repo without CI never reports, so always bound the watch with `--for`. Exit 3 then means no CI finished in time.
- **`--pr` vs `--ref`:** `--pr` reads `gh pr checks`, and `--required` narrows it to the checks branch protection requires. `--ref` reads the commit's check runs (the newest run per name) and its commit statuses. `--required` doesn't work with `--ref`. With `--pr`, a push during the poll (the head read again after the checks differs) keeps that poll quiet.
- **No state, so no ack:** re-arm only after a new push. On the same head it fires again on the first poll.
- **`--confirm 2`:** a fast workflow can finish before a slower one has registered its checks, which would report `checks passed (1)` too early. Requiring a report on two polls in a row rules that out: a workflow that registers in between makes the second poll quiet, which resets the count.

```bash
# after pushing to PR 123:
$Q/quietwatch --name pr-123-ci --every 120 --for 2h --confirm 2 -- $Q/gh-pr-checks --repo OWNER/REPO --pr 123
```

## gh-mentions

```bash
$Q/gh-mentions --state FILE [--reason R]... [--repo OWNER/REPO]... [--ack]
```

| line | meaning |
|---|---|
| `review_requested OWNER/REPO #N: TITLE` | your review was requested |
| `mention OWNER/REPO #N: TITLE` | you were @-mentioned |
| `team_mention OWNER/REPO #N: TITLE` | a team you are on was mentioned |
| `assign OWNER/REPO #N: TITLE` | you were assigned |

- **Source:** it reads `notifications?all=true&participating=true` since `last_check`, read threads included, so a thread you opened on github.com before the poll still reports. State: `{"last_check": UTC, "seen": {"THREAD_ID:UPDATED_AT": UTC}}`. As in gh-repo-events, `last_check` is GitHub's `Date` header minus 120 s, and `seen` keeps a thread update inside that margin from reporting twice. A subject without a number shows its type instead of `#N`: `mention OWNER/REPO Discussion: TITLE`.
- **Confirmed before it wakes you:** GitHub keeps a thread's reason after the ask is over (every later comment on a thread that once mentioned you is still a `mention`), so each thread is checked first. `mention` reports only when the latest comment names `@you`, or the subject does and was created since `last_check`, or a comment, review comment or review since then does (a later comment, often a bot's, can bury the mention); your own comments don't count, and neither does an `@you` added later by editing a body. A commit has no creation time, so its latest comment decides, and a commit thread with no comment reports unconfirmed. `review_requested` reports only while you, or one of your teams, are still among the PR's requested reviewers (teams need `read:org`; without it a requested team counts as yours). `assign` reports only while you are an assignee. `team_mention` and any other `--reason` report as is. A thread that fails its check is absorbed silently (it moves the cursor and goes into `seen`), and so is one whose subject is gone (HTTP 404/410); a deleted comment only means no mention there, and the other checks still run. Anything the token can't read (HTTP 403) reports unconfirmed. Any other API failure, or an answer that isn't the JSON expected, fails the poll.
- **`--reason R`** (repeatable) replaces the default four reasons. Other GitHub reasons include `comment`, `author`, `state_change`, `ci_activity` and `security_alert`.
- **`--repo OWNER/REPO`** (repeatable) keeps only those repos.
- **The token needs to read notifications:** a classic token with the `notifications` or `repo` scope. A fine-grained token can't. Fix it with `gh auth refresh -s notifications`. On HTTP 403 or 404 the check exits 1 with that message, so the watch ends with exit 2.

```bash
W=~/.claude/quietwatch/mentions
$Q/quietwatch --name mentions --every 300 --for 7d -- $Q/gh-mentions --state $W/state.json
$Q/gh-mentions --state $W/state.json --ack                  # after handling
```

## gh-releases

```bash
$Q/gh-releases --repo OWNER/REPO... --state FILE [--prerelease] [--ack]
```

| line | meaning |
|---|---|
| `OWNER/REPO released TAG: NAME` | a new latest release (the tag stands in when the release has no name) |

- **Source:** it reads `releases/latest`, the newest full release. With `--prerelease`, it takes the newest release that is not a draft, prereleases included.
- **One state file for every repo:** `{"tags": {"OWNER/REPO": "TAG"}}`. The first sight of a repo is a silent baseline. A repo without releases is stored as `""`, so its first release reports. A repo that answers 404 on its first sight is checked: if the repo itself is missing or out of reach, the check exits 1 with `no such repo or no access`.
- **Slow cadence:** releases are rare, so `--every 3600` is plenty.

```bash
W=~/.claude/quietwatch/releases
$Q/quietwatch --name releases --every 3600 --for 30d -- \
  $Q/gh-releases --repo OWNER/TOOL --repo OWNER/LIB --state $W/state.json
$Q/gh-releases --repo OWNER/TOOL --repo OWNER/LIB --state $W/state.json --ack   # after handling
```
