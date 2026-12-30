#!/bin/sh
# Run from a freshly generated starter. Cloud SQL gives its administrator no superuser
# rights, so run the image of the Terraform jobs against a server that is as strict.
# This does not prove that Cloud SQL itself accepts it.
set -eu
tag=$(basename "$(mktemp -u "${TMPDIR:-/tmp}/scaffold-cloud-XXXXXXXXXXXX")" | tr '[:upper:]' '[:lower:]')
trap 'docker rm -f "$tag" >/dev/null; docker network rm "$tag" >/dev/null; docker rmi "$tag" "$tag-db" >/dev/null' EXIT
. ./.scaffold/images.env
docker build -q -t "$tag" --build-arg SQITCH_IMAGE="$SQITCH_IMAGE" database
docker build -q -t "$tag-db" .scaffold/db
docker network create "$tag" >/dev/null
docker run -d --name "$tag" --network "$tag" -e POSTGRES_USER=root -e POSTGRES_PASSWORD=root "$tag-db" >/dev/null
sql() { docker exec -i "$tag" psql -XqAt -v ON_ERROR_STOP=1 -h 127.0.0.1 -U root "$@"; }
tries=0
until sql -c 'SELECT 1' >/dev/null 2>&1; do
  tries=$((tries + 1)); [ "$tries" -lt 60 ] || { docker logs "$tag"; exit 1; }
  sleep 1
done
sql -c "CREATE ROLE cloudadmin LOGIN CREATEROLE CREATEDB PASSWORD 'admin'"
sql -c 'CREATE DATABASE product OWNER cloudadmin'

job() { docker run --rm --network "$tag" -e PGHOST="$tag" -e PGDATABASE=product "$@"; }
roles() {
  job -e PGUSER=cloudadmin -e PGPASSWORD=admin -e AUTHENTICATOR_PASSWORD="it's $1" -e MIGRATOR_PASSWORD="$1" \
    -e WORKER_PASSWORD="$1" \
    --entrypoint psql "$tag" -Xq -f init/00-roles.sql
}
roles first
# A second run changes the passwords and nothing else.
roles second
job -e PGUSER=app_migrator -e PGPASSWORD=second --entrypoint sqitch "$tag" deploy --verify db:pg:
job -e PGUSER=api_authenticator -e PGPASSWORD="it's second" --entrypoint psql "$tag" -Xqc 'SET ROLE app_anon; SELECT * FROM api.approvals' >/dev/null
job -e PGUSER=app_worker -e PGPASSWORD=second --entrypoint psql "$tag" -Xqc "SELECT worker.claim('{}')" >/dev/null
if [ "$(sql -d product -c "SELECT pg_has_role('cloudadmin', 'app_migrator', 'SET')")" != f ]; then
  echo 'The administrator kept the rights of the migration role' >&2
  exit 1
fi
if job -e PGUSER=app_migrator -e PGPASSWORD=first --entrypoint psql "$tag" -Xqc 'SELECT 1' >/dev/null 2>&1; then
  echo 'The old password still works' >&2
  exit 1
fi
echo 'Roles and migrations deploy without a superuser'
