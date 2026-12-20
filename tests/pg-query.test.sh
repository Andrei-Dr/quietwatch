# pg-query: URL parsed into PG* env (never argv), a read-only transaction on stdin, rows as events.
. "$(dirname "$0")/lib.sh"
export PSQL_LOG=$T/psql
fake psql <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$PSQL_LOG.argv"
cat >"$PSQL_LOG.stdin"
env | grep '^PG' | LC_ALL=C sort >"$PSQL_LOG.env"
cat "$PSQL_LOG.out" 2>/dev/null
[ ! -f "$PSQL_LOG.err" ] || cat "$PSQL_LOG.err" >&2
exit "$(cat "$PSQL_LOG.rc" 2>/dev/null || echo 0)"
EOF
reset() { rm -f "$PSQL_LOG".* "$T/metrics"; }
unset PGHOST PGPORT PGUSER PGPASSWORD PGDATABASE PGSSLMODE PGAPPNAME PGCONNECT_TIMEOUT PGSSLROOTCERT
P=$S/pg-query
PW='p@ss/w0rd%'
export DB_URL='postgresql://ro_user:p%40ss%2Fw0rd%25@db.example.com:6543/app%20db?sslmode=require&application_name=watch%20me&connect_timeout=5&sslrootcert=%2Fetc%2Fca.pem'

CASE="URL parts go to PG* variables, never to argv"
reset
run "$P" --url-env DB_URL --sql 'select 1'
eq "$rc" 0; eq "$out" ""
e=$(cat "$PSQL_LOG.env")
has "$e" "PGHOST=db.example.com"
has "$e" "PGPORT=6543"
has "$e" "PGUSER=ro_user"
has "$e" "PGPASSWORD=$PW"
has "$e" "PGDATABASE=app db"
has "$e" "PGSSLMODE=require"
has "$e" "PGAPPNAME=watch me"
has "$e" "PGCONNECT_TIMEOUT=5"
has "$e" "PGSSLROOTCERT=/etc/ca.pem"
a=$(cat "$PSQL_LOG.argv")
eq "$a" "-X -q -A -t -v ON_ERROR_STOP=1 -F  |  -f -"
lacks "$a" "w0rd"; lacks "$a" "db.example.com"

CASE="a read-only transaction with a statement timeout on stdin"
eq "$(cat "$PSQL_LOG.stdin")" "BEGIN TRANSACTION READ ONLY;
SET LOCAL statement_timeout = '15s';
select 1
;
ROLLBACK;"

CASE="trailing semicolon and whitespace are stripped; a trailing comment can't eat the terminator"
reset
run "$P" --url-env DB_URL --timeout 30 --sql $'select 1 ;  \n\n'
has "$(cat "$PSQL_LOG.stdin")" "statement_timeout = '30s'"
has "$(cat "$PSQL_LOG.stdin")" $'\nselect 1\n;\nROLLBACK;'
reset
run "$P" --url-env DB_URL --sql 'select 1 -- note'
has "$(cat "$PSQL_LOG.stdin")" $'select 1 -- note\n;\nROLLBACK;'

CASE="--file"
reset
printf 'select count(*) from jobs\nwhere failed;\n' >"$T/q.sql"
run "$P" --url-env DB_URL --file "$T/q.sql"
has "$(cat "$PSQL_LOG.stdin")" $'select count(*) from jobs\nwhere failed\n;'

CASE="rows are events, prefixed with the label; blank lines dropped; rows metric"
reset; printf 'stuck | 7\n\nlate | 3\n' >"$PSQL_LOG.out"
QW_METRICS=$T/metrics run "$P" --url-env DB_URL --sql 'select 1' --label jobs
eq "$rc" 0
eq "$out" "jobs: stuck | 7
jobs: late | 3"
eq "$(cat "$T/metrics")" "rows 2"
reset
QW_METRICS=$T/metrics run "$P" --url-env DB_URL --sql 'select 1'
eq "$out" ""; eq "$(cat "$T/metrics")" "rows 0"

CASE="defaults: bounded connect, an application name, ambient startup options dropped"
reset
export PGOPTIONS='-c search_path=evil' PGHOSTADDR=192.0.2.66 PGSERVICE=other
export PLAIN_URL='postgres://db.example.com/app'
run "$P" --url-env PLAIN_URL --sql 'select 1'
e=$(cat "$PSQL_LOG.env")
has "$e" "PGCONNECT_TIMEOUT=10"
has "$e" "PGAPPNAME=quietwatch"
has "$e" "PGHOST=db.example.com"
has "$e" "PGDATABASE=app"
lacks "$e" "PGOPTIONS"; lacks "$e" "PGHOSTADDR"; lacks "$e" "PGSERVICE"
lacks "$e" "PGPORT"; lacks "$e" "PGUSER"; lacks "$e" "PGPASSWORD"
unset PGOPTIONS PGHOSTADDR PGSERVICE

CASE="IPv6 and several hosts"
reset
export V6_URL='postgresql://u@[2001:db8::1]:5432,db2.example.com/app'
run "$P" --url-env V6_URL --sql 'select 1'
eq "$rc" 0
has "$(cat "$PSQL_LOG.env")" "PGHOST=2001:db8::1,db2.example.com"
has "$(cat "$PSQL_LOG.env")" "PGPORT=5432,"

CASE="an unsupported parameter exits 64 without printing the URL"
reset
export OPT_URL='postgresql://u:s3cretPW@db.example.com/app?options=-c%20x%3Dy'
run "$P" --url-env OPT_URL --sql 'select 1'
eq "$rc" 64; has "$err" "options"; lacks "$err" s3cretPW; lacks "$err" db.example.com
[ ! -e "$PSQL_LOG.argv" ] && ok || bad "psql ran"
export Q_URL='postgresql://u:s3cret?tail=PW@db.example.com/app'
run "$P" --url-env Q_URL --sql 'select 1'
eq "$rc" 64; lacks "$err" s3cret; lacks "$err" tail; lacks "$err" PW@

CASE="bad URLs exit 64 without printing them"
export BAD_URL='mysql://u:s3cretPW@db.example.com/app'
run "$P" --url-env BAD_URL --sql 'select 1'; eq "$rc" 64; lacks "$err" s3cretPW
export PCT_URL='postgresql://u:s3cret%zzPW@db.example.com/app'
run "$P" --url-env PCT_URL --sql 'select 1'; eq "$rc" 64; lacks "$err" s3cret
export PORT_URL='postgresql://u:s3cretPW@db.example.com:54x/app'
run "$P" --url-env PORT_URL --sql 'select 1'; eq "$rc" 64; lacks "$err" s3cretPW

CASE="a psql failure exits non-zero and never prints the password"
reset; echo 2 >"$PSQL_LOG.rc"
echo "psql: error: connection to server failed: FATAL: password $PW rejected" >"$PSQL_LOG.err"
run "$P" --url-env DB_URL --sql 'select 1'
eq "$rc" 2; eq "$out" ""; lacks "$err" "w0rd"; has "$err" "FATAL"

CASE="usage errors exit 64"
run "$P" --sql 'select 1'; eq "$rc" 64
run "$P" --url-env DB_URL; eq "$rc" 64
run "$P" --url-env DB_URL --sql 'select 1' --file "$T/q.sql"; eq "$rc" 64
run "$P" --url-env DB_URL --sql ' ; '; eq "$rc" 64
run "$P" --url-env NOPE_UNSET_VAR --sql 'select 1'; eq "$rc" 64
run "$P" --url-env DB_URL --file "$T/missing.sql"; eq "$rc" 64
run "$P" --url-env DB_URL --sql 'select 1' --timeout 1s; eq "$rc" 64

finish
