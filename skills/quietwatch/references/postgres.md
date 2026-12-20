# Postgres

`pg-query` runs one read-only SQL query per poll. Each row it returns is an event, so write the query to return rows only when something is wrong.

```bash
$Q/pg-query --url-env NAME (--sql SQL | --file FILE) [--label TEXT] [--timeout SECS]
```

## Output

- One event line per row, columns joined with ` | `, prefixed `label: ` when `--label` is given: `jobs: stuck | 7`. Blank rows are dropped.
- Zero rows: quiet.
- A failed connection or query is a **failed poll** (psql's exit status). Its error text is relayed with the password masked.
- Metric for `deploy-window`: `rows`.

## The connection URL

`NAME` is an environment variable holding a `postgres://` or `postgresql://` URL, such as `DATABASE_URL`. The URL never reaches any argv, psql's included. pg-query parses it in bash and passes it to psql as `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD` and `PGDATABASE`.

- Percent-encode special characters in the user and password (`@` is `%40`, `/` is `%2F`, `?` is `%3F`, `%` is `%25`).
- IPv6 hosts go in brackets (`[2001:db8::1]:5432`). Several hosts are comma-separated, as libpq allows.
- **Allowed parameters:** `sslmode`, `sslrootcert`, `application_name` and `connect_timeout`. Any other parameter exits 64, and the message never prints the URL.
- `options` is refused on purpose. Transaction-mode poolers (pgbouncer, Supavisor) reject startup options, so pg-query never sends any: an ambient `PGOPTIONS` (and `PGSERVICE`, `PGHOSTADDR`) is dropped.
- Defaults: `PGCONNECT_TIMEOUT=10` when the URL has no `connect_timeout`, and `PGAPPNAME=quietwatch` so the session is easy to spot in `pg_stat_activity`.

## What runs

One psql session runs four statements, each passed as its own `-c` option (`psql -X -q -A -t -v ON_ERROR_STOP=1 -F ' | ' -c ... -c ... -c ... -c ...`):

```sql
BEGIN TRANSACTION READ ONLY
SET LOCAL statement_timeout = '15s'
<your SQL>
ROLLBACK
```

- **One statement, enforced.** One trailing `;` is stripped. Any other `;` exits 64 before psql runs, so `COMMIT; INSERT ...` can't leave the read-only transaction. That includes a `;` inside a string literal or a comment: write a literal semicolon as `chr(59)`.
- **No psql meta-commands.** SQL that starts with `\` exits 64. psql treats a `-c` string as a meta-command only when it starts with a backslash, so nothing else in the SQL can reach the shell (`\!`) or the file system (`\copy`).
- `--timeout` (default 15 s) sets the statement timeout. A watchdog also kills psql after the timeout plus the connect timeout plus 10 s, which covers a pooler that queues forever.
- Everything is in one transaction, so it works through a transaction-mode pooler. `SET LOCAL` never leaks into a pooled session.
- The SQL appears in psql's argv (it is not a secret); the URL never does. A trailing `-- comment` is fine.

## Read-only is a guard, not a boundary

The single read-only statement stops an accidental write and the `COMMIT;` escape. It does not stop a function with side effects, which runs fine inside a read-only transaction: `pg_terminate_backend` and `pg_cancel_backend` end other sessions, `dblink_exec` writes through a second connection that is not read-only, and advisory locks block other clients. For real safety, connect as a read-only role:

```sql
CREATE ROLE watcher LOGIN PASSWORD '...';
GRANT pg_read_all_data TO watcher;               -- Postgres 14+; else GRANT SELECT per schema
ALTER ROLE watcher SET default_transaction_read_only = on;
```

Without superuser or `pg_signal_backend`, and without dblink, such a role can only read.

## Writing the query

**Return rows only when something is wrong** (event mode, the default):

```sql
SELECT queue, count(*) FROM jobs
WHERE state = 'failed' AND failed_at > now() - interval '10 minutes'
GROUP BY queue HAVING count(*) > 5
```

**A number to watch for any change:** return one stable row and use `quietwatch --diff`. The first poll is the baseline, and the watch ends when the output changes. Keep timestamps out of it.

```sql
SELECT count(*) FROM migrations
```

## Recipes

Failed jobs piling up, checked every 5 minutes:

```bash
$Q/quietwatch --name failed-jobs -- $Q/pg-query --url-env DATABASE_URL --label failed-jobs \
  --sql "SELECT queue, count(*) FROM jobs WHERE state='failed' GROUP BY queue HAVING count(*) > 5"
```

A migration landing (wake when the count changes):

```bash
$Q/quietwatch --name migrations --every 60 --for 2h --diff -- \
  $Q/pg-query --url-env DATABASE_URL --sql 'SELECT count(*) FROM schema_migrations'
```

Long-running transactions, from a query file:

```bash
$Q/quietwatch --name long-tx --every 120 -- $Q/pg-query --url-env DATABASE_URL --file ~/.claude/quietwatch/long-tx/query.sql
```

Keep query files next to the watch's state, never in /tmp.

## When it fires

Read the rows. Fix the cause, or decide it is expected and tighten the query. Re-run with `--once` until it is quiet, then re-arm. A watch on a condition that is still true fires again on its first poll.

## Behavior verified against a real Postgres

The offline tests fake psql. A check against a real server has to confirm three things:

- `-q` suppresses the `BEGIN`, `SET` and `ROLLBACK` command tags, so a quiet query prints nothing.
- A write fails with `cannot execute ... in a read-only transaction`, which makes the poll fail rather than report.
- The four `-c` statements share one transaction: inside the query, `current_setting('transaction_read_only')` is `on` and `statement_timeout` is the `--timeout`.
