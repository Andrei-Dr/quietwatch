# HTTP, TLS and DNS

Three checks for things on the network. Each does one request per poll and prints nothing while all is well. Test one with `$Q/quietwatch --once -- CHECK ...` before arming it.

## http-health

```bash
$Q/http-health (--url URL | --url-env NAME) [--expect CODE]... [--contains TEXT]
               [--max-ms N] [--timeout SECS] [--header NAME --value-env VAR]...
```

One request, one line per problem:

| line | when |
|---|---|
| `URL unreachable: (7) Failed to connect ...` | curl got no HTTP answer: DNS, connect, TLS or timeout |
| `URL answered 502 (expected 200)` | the status is not one of the `--expect` codes (default 200; repeat the flag for more) |
| `URL body lacks "TEXT"` | `--contains TEXT` is not in the body |
| `URL took 2400 ms (max 1500)` | the request took longer than `--max-ms` |

- **Unreachable is the news.** It is an event (exit 0), not a failed poll, so a dead endpoint wakes you on the first poll instead of after `--fails` polls. The check exits non-zero only for bad arguments, a URL curl cannot use, or a missing curl.
- `--timeout` (default 10 s) caps the whole request.
- Redirects are not followed: point at the final URL, or `--expect 301`.
- **Secrets.** `--url-env NAME` reads the URL from an environment variable: use it when the path or query carries a token. Lines then show only the scheme and host (`https://example.com:8443`). `--header Authorization --value-env API_TOKEN` sends a header whose value comes from `API_TOKEN`. Neither the URL nor a header value ever reaches argv: curl reads them as a config on stdin.
- **Metrics** for `deploy-window`: `http_status` (0 when unreachable) and `http_ms`.

## tls-expiry

```bash
$Q/tls-expiry --host H [--port 443] [--days 14] [--servername NAME] [--timeout 10]
```

- Prints `example.com:443 certificate expires Jan 5 12:00:00 2027 GMT (within 14 days)` when the served certificate expires within `--days`.
- SNI defaults to the host (none when the host is an IP address). Set `--servername` when you connect to an IP or a load balancer for a named site.
- A refused connection, a failed handshake or no certificate is a **failed poll** (exit 1): watch reachability with http-health. `--timeout` is a watchdog on the handshake.

## dns-record

```bash
$Q/dns-record --name HOST [--type A] [--server IP] [--expect VALUE]
```

- **Waiting for a value** (`--expect`): prints `HOST TYPE now VALUE` once the answer set holds VALUE, and nothing before. VALUE is a whole answer as dig prints it. The trailing dot on a name is optional, and a TXT value keeps its quotes (`'"v=spf1 -all"'`).
- **Watching for any change** (no `--expect`): prints the sorted answers, one per line. Run it with `quietwatch --diff`: the first poll is the baseline and the watch ends when the set changes. Without `--diff` the first answer would end the watch.
- A CNAME chain lists its targets too, as `dig +short` does.
- NXDOMAIN is an empty answer (a record that is gone shows up in the diff). A timeout, SERVFAIL or REFUSED is a **failed poll**, so a flaky resolver never looks like a deleted record.
- `--server` asks one resolver (an authoritative server sees a change first). Each query is bounded by `+time=3 +tries=2`.

## Recipes

**An endpoint that flaps.** Wake only when two polls in a row report a problem, so one dropped request doesn't count:

```bash
$Q/quietwatch --name api-health --every 60 --confirm 2 -- \
  $Q/http-health --url https://example.com/healthz --contains '"status":"ok"' --max-ms 2000
```

**A token in the health URL:**

```bash
$Q/quietwatch --name status-page --every 120 -- $Q/http-health --url-env STATUS_URL --expect 200 --expect 204
```

`STATUS_URL` must be set in the environment the watch runs in.

**Certificate renewals,** daily for a month:

```bash
$Q/quietwatch --name cert-example --every 86400 --for 30d -- $Q/tls-expiry --host example.com --days 21
```

**A DNS cutover:** wake when the new address is live at the authoritative server:

```bash
$Q/quietwatch --name dns-cutover --every 60 --for 2d -- \
  $Q/dns-record --name example.com --server 192.0.2.53 --expect 198.51.100.7
```

**Any change to the MX records:**

```bash
$Q/quietwatch --name mx-example --every 3600 --diff -- $Q/dns-record --name example.com --type MX
```

## When it fires

- **http-health:** check whether it's the app or the network (another URL on the same host, the deploy log), then re-arm. If the endpoint is expected down for a while, re-arm once it's back. Re-arming a watch on a dead endpoint fires again at once.
- **tls-expiry:** renew, confirm with `--once`, then re-arm.
- **dns-record:** with `--expect`, the change is live and the watch is done. With `--diff`, read the diff, and re-arm if the new set is the one you expect (it becomes the next baseline).
