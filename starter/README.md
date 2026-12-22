# Product starter

Implement product rules in PostgreSQL. Expose reads through `api` views
and changes through commands. React calls PostgREST directly. Use Go only
when the work must leave the database, for example to call a provider.
See the [engineering rules](.scaffold/agent/engineering.md).

```sh
make setup
make up
make web-dev
```

Open the URL printed by Vite to see the public approval fixture served by
PostgREST. This example uses anonymous read access on loopback and does not
issue reviewer credentials. `make db-test` tests approved and refused events,
idempotency, and anonymous permissions as actual database roles. Replace the
sample with a forward migration once it has been deployed to a shared system.

`make check` checks Go and builds the web app. `make ci` also starts the local
stack, proves Sqitch reverts, runs pgTAP, and checks the HTTP API. It creates
a disposable database and chooses a free API port. `make db-roundtrip` runs
just the migration checks in its own disposable database. Both targets ignore
the development project name and clean up when done. Tests in
`database/test/ci/` can commit changes and run only during `make ci`.
The concurrency test uses dblink to run three reviewer sessions against the
private fixture. `make down` stops development containers and preserves data.
Use `API_PORT=3301` to run the API on a different port. Go runs separately via
`make go-dev` with its health check at `http://localhost:8080/healthz`.

`scaffold.lock` pins the scaffold. App code, Sqitch migrations, and the files
outside `.scaffold/` belong to this repository. Use the upstream scaffold
updater on a branch and review its changes with the normal CI workflow.
