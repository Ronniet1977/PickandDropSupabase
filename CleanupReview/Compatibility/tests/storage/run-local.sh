#!/bin/bash
# Usage: bash run-local.sh /absolute/path/to/storage-1.33.0 /absolute/path/to/postgrest
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
storage=$1
rest=$2
[[ "$storage" = /* && "$rest" = /* && -x "$rest" && -f "$storage/src/start/server.ts" ]]
if /usr/sbin/lsof -nP -iTCP:58648 -iTCP:58649 -iTCP:58650 -sTCP:LISTEN >/dev/null; then
  echo 'Fixture ports already occupied' >&2
  exit 1
fi
root=$(mktemp -d /private/tmp/pdflow.XXXXXXXX)
echo "Temporary local fixture $root"
cd "$root"
mkdir -p run/blob
openssl rand -hex 32 > run/secret
export PATH="/Applications/Postgres.app/Contents/Versions/latest/bin:/opt/homebrew/bin:/usr/bin:/bin"
unset PGHOSTADDR PGSERVICE PGOPTIONS PGSSLMODE PGPASSFILE PGDATABASE PGUSER
export PGHOST="$PWD/run" PGPORT=58647 PGUSER=postgres PGDATABASE=pd_storage
export AUTH_JWT_SECRET="$(cat run/secret)"
export DATABASE_URL="postgresql://postgres@localhost:58647/pd_storage?host=$PWD/run"
export PGRST_DB_URI="postgresql://authenticator@/pd_storage?host=$PWD/run&port=58647" PGRST_SERVER_HOST=127.0.0.1 PGRST_SERVER_PORT=58650 PGRST_DB_ANON_ROLE=anon PGRST_JWT_SECRET="$AUTH_JWT_SECRET"
python3 -B "$here/compile.py"
run/client jpeg
initdb -D "$PGHOST/db" -U postgres --auth-local=trust --auth-host=reject --no-locale -E UTF8 > run/init.log
pg_ctl -D "$PGHOST/db" -l "$PGHOST/pg.log" -o "-h '' -k $PGHOST -p $PGPORT -c unix_socket_permissions=0700" start
stop_fixture(){
  set +e
  for pid in "$storage_pid" "$rest_pid"; do
    if [[ -n "$pid" ]]; then kill -TERM "$pid" 2>/dev/null; fi
  done
  sleep 2
  for pid in "$storage_pid" "$rest_pid"; do
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then kill -KILL "$pid"; fi
    if [[ -n "$pid" ]]; then wait "$pid" 2>/dev/null; fi
  done
  pg_ctl -D "$PGHOST/db" -m fast stop
}
storage_pid=''
rest_pid=''
trap stop_fixture EXIT
createdb pd_storage
test "$(psql -XAtc 'show data_directory')" = "$PWD/run/db"
(
 cd "$storage"
 exec env -i PATH="$PATH" HOME="$root/run" DATABASE_URL="$DATABASE_URL" AUTH_JWT_SECRET="$AUTH_JWT_SECRET" \
  SERVER_HOST=127.0.0.1 SERVER_PORT=58648 SERVER_ADMIN_PORT=58649 DB_INSTALL_ROLES=true DB_SUPER_USER=postgres \
  STORAGE_BACKEND=file STORAGE_FILE_BACKEND_PATH="$root/run/blob" STORAGE_S3_BUCKET=fixture PG_QUEUE_ENABLE=false \
  S3_PROTOCOL_ENABLED=false UPLOAD_FILE_SIZE_LIMIT=10485760 SERVER_REGION=local PROJECT_REF=fixture AWS_EC2_METADATA_DISABLED=true \
  node --import tsx src/start/server.ts
) >run/storage.log 2>&1 &
storage_pid=$!
for i in {1..100}; do
  kill -0 "$storage_pid"
  if curl --noproxy '*' -sf http://127.0.0.1:58648/status >/dev/null; then break; fi
  sleep .2
done
export PGSERVICEFILE="$PWD/run/service"
printf '[pd_registrar]\nhost=%s\nport=58647\nuser=postgres\ndbname=pd_storage\noptions=-c role=pd_registrar\n' "$PGHOST" > "$PGSERVICEFILE"
for script in "$here/setup.sql" "$here/../../01-private.sql" "$here/../../02-links.sql" "$here/../../03-guard.sql"; do
 psql -X -w -q -v ON_ERROR_STOP=1 -f "$script"
done
psql -X -v ON_ERROR_STOP=1 -c "select pd_guard.control_mode('observe','storage fixture only')"
env -i PATH="$PATH" HOME="$root/run" PGRST_DB_URI="$PGRST_DB_URI" PGRST_SERVER_HOST=127.0.0.1 \
 PGRST_SERVER_PORT=58650 PGRST_DB_ANON_ROLE=anon PGRST_JWT_SECRET="$AUTH_JWT_SECRET" "$rest" >run/rest.log 2>&1 &
rest_pid=$!
for i in {1..100}; do
  kill -0 "$rest_pid"
  if curl --noproxy '*' -sf http://127.0.0.1:58650/ >/dev/null; then break; fi
  sleep .2
done
python3 -B -u "$here/flow.py"
