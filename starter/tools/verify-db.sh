#!/bin/sh
set -eu
for chart in charts/*.sql; do
  docker compose --env-file .scaffold/images.env exec -T db psql -XqAt -v ON_ERROR_STOP=1 -U postgres -d starter < "$chart"
done
make contracts-check
