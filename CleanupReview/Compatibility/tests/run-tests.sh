#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
PATH="/Applications/Postgres.app/Contents/Versions/latest/bin:/opt/homebrew/bin:/usr/bin:/bin"
export PATH
unset PGHOST PGHOSTADDR PGPORT PGUSER PGDATABASE PGSERVICE PGSERVICEFILE PGOPTIONS PGPASSFILE PGSSLMODE
umask 077
root=$(mktemp -d /private/tmp/pdtest.XXXXXXXX)
echo "Private fixture $root"
initdb -D "$root/db" -U fixture --auth-local=trust --auth-host=reject --no-locale -E UTF8 > "$root/init.log"
pg_ctl -D "$root/db" -l "$root/server.log" -o "-h '' -k $root -p 58643 -c unix_socket_permissions=0700" start
trap 'pg_ctl -D "$root/db" -m fast stop' EXIT
export PGHOST="$root" PGPORT=58643 PGUSER=fixture PGDATABASE=pd_fixture
createdb pd_fixture
test "$(psql -XAtc 'show data_directory')" = "$root/db"
export PGSERVICEFILE="$root/service"
printf '[pd_registrar]\nhost=%s\nport=58643\nuser=fixture\ndbname=pd_fixture\noptions=-c role=pd_registrar\n' "$root" > "$PGSERVICEFILE"
for script in tests/bootstrap.sql 01-private.sql 02-links.sql 03-guard.sql tests/seed.sql; do
  psql -X -w -q -v ON_ERROR_STOP=1 -f "$script"
done
python3 -B - <<'PY'
import registrar
assert registrar.db("select current_user")=="pd_registrar"
assert registrar.sweep(lambda b,p:b'broken')==(0,3)
assert registrar.db("select count(*) from pd_guard.queue('')")=='3'
row=registrar.json.loads(registrar.db("select row_to_json(q) from pd_guard.queue('') q limit 1"))
assert registrar.db("select pd_guard.register('%s','%s','stale','%s')" % (row['path'],row['object_id'],'1'*64))=='f'
print("PASS invalid image and wrong generation held")
assert registrar.sweep(lambda b,p:b'\xff\xd8\xfffixture\xff\xd9')==(3,0)
assert registrar.sweep(lambda b,p:None)==(0,0)
print("PASS registrar and idempotent rescan")
PY
psql -X -w -q -v ON_ERROR_STOP=1 -f tests/verify.sql
python3 -B tests/races.py
