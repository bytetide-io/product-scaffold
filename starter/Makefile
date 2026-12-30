SHELL := /bin/sh
API_PORT ?= 3300
DB_PORT ?= 5433
export API_PORT DB_PORT
COMPOSE := docker compose --env-file .scaffold/images.env
SQITCH := $(COMPOSE) run --rm -T sqitch
GO := go
NPM := npm --prefix web

.PHONY: setup check quick-check audit images plan-check up down db-deploy db-test db-roundtrip api-test web-dev go-dev tf-check

setup:
	$(NPM) ci
	@test -n "$$CHROMIUM_PATH" || (cd web && npx --no-install playwright install --only-shell chromium)
	@[ ! -e .git ] || git config core.hooksPath >/dev/null || git config core.hooksPath .githooks

# Runs before each commit, so keep it to what needs no database or browser.
quick-check: charts-check web-static
	node --test tools/plan.test.cjs
	cd .scaffold/cli && test -z "$$(gofmt -l .)" && $(GO) vet ./...
	cd go && test -z "$$(gofmt -l cmd)" && $(GO) vet ./...

check: quick-check web-check
	cd .scaffold/cli && $(GO) test ./...
	cd go && $(GO) test -race ./...

# Known vulnerabilities in Go code we call and in packages we ship to browsers.
GOVULNCHECK := golang.org/x/vuln/cmd/govulncheck@v1.11.0
audit:
	cd go && $(GO) run $(GOVULNCHECK) ./...
	cd .scaffold/cli && $(GO) run $(GOVULNCHECK) ./...
	$(NPM) audit --omit=dev --audit-level=high

# Build and push one release, and record its digests for Terraform. Commit the
# file it writes, so the pull request shows what will be deployed.
images:
	@test -n "$(REGISTRY)" || { echo 'Set REGISTRY, such as europe-north1-docker.pkg.dev/my-project/app' >&2; exit 1; }
	@set -eu; . ./.scaffold/images.env; \
	push() { \
		name=$$1; shift; \
		docker build -q --platform linux/amd64 -t "$(REGISTRY)/$$name" "$$@" >/dev/null; \
		docker push -q "$(REGISTRY)/$$name" >/dev/null; \
		docker inspect --format '{{join .RepoDigests "\n"}}' "$(REGISTRY)/$$name" | grep -F "$(REGISTRY)/$$name@"; \
	}; \
	database=$$(push database --build-arg SQITCH_IMAGE="$$SQITCH_IMAGE" database); \
	worker=$$(push worker --target worker go); \
	gateway=$$(push gateway --target gateway go); \
	printf '{\n  "images": {\n    "database": "%s",\n    "worker": "%s",\n    "gateway": "%s"\n  }\n}\n' \
		"$$database" "$$worker" "$$gateway" > infra/images.auto.tfvars.json; \
	cat infra/images.auto.tfvars.json

# Is docs/plan.md complete and approved? See the new-project skill.
plan-check:
	node tools/plan.cjs

# Local sign in only. Production tokens come from your identity provider.
JWT_FILE := .local/jwt-secret
$(JWT_FILE):
	@mkdir -p $(@D)
	@umask 077 && node -p "require('node:crypto').randomBytes(32).toString('hex')" > $@

up: db-deploy $(JWT_FILE)
	@PGRST_JWT_SECRET="$${PGRST_JWT_SECRET:-$$(cat $(JWT_FILE))}" $(COMPOSE) up -d api

down:
	$(COMPOSE) down

db-deploy:
	$(COMPOSE) up -d --wait db
	$(SQITCH) deploy --verify

db-test:
	$(COMPOSE) exec -T db sh -ec 'pg_prove -U postgres -d starter /guardrails.sql /tests/*.sql'

api-test:
	API_URL=http://$$($(COMPOSE) port api 3000) $(GO) -C .scaffold/cli run . api-test

web-dev:
	VITE_API_URL=http://127.0.0.1:$(API_PORT) $(NPM) run dev

go-dev:
	cd go && $(GO) run ./cmd/gateway

tf-check:
	terraform fmt -check -recursive infra
	terraform fmt -check -recursive .scaffold/infra
	terraform -chdir=infra init -backend=false -lockfile=readonly
	terraform -chdir=infra validate
	terraform -chdir=infra test

CI_DB_CHECK_TARGET := ci-approval-db-check
CI_API_TEST_TARGET := ci-approval-api-test
include .scaffold/ci.mk

.PHONY: charts-validate charts-generate charts-preview charts-check contracts contracts-check inspect schema worker
charts-validate charts-generate charts-preview charts-check:
	node tools/charts.cjs $(@:charts-%=%)
	@if [ "$@" = charts-check ]; then node --test tools/charts.test.cjs; fi

PSQL = $(COMPOSE) exec -T db psql -XqAt -v ON_ERROR_STOP=1 -U postgres -d starter
.PHONY: access access-check dev-session
access:
	@mkdir -p .local
	@$(PSQL) < .scaffold/db/access.sql > .local/access.txt
	@mv .local/access.txt database/access.txt

access-check:
	@tmp=$$(mktemp); trap 'rm -f "$$tmp"' EXIT; \
	$(PSQL) < .scaffold/db/access.sql > "$$tmp" && test -s "$$tmp" && \
	diff -u database/access.txt "$$tmp" || \
	{ echo 'API access differs from database/access.txt. Run make access and have the change reviewed.' >&2; exit 1; }

dev-session: $(JWT_FILE)
	@PGRST_JWT_SECRET="$${PGRST_JWT_SECRET:-$$(cat $(JWT_FILE))}" \
	SESSION="$$($(PSQL) < tools/dev-session.sql)" node tools/dev-session.cjs

contracts contracts-check:
	$(PSQL) < tools/contracts.sql | node tools/contracts.cjs $(if $(filter contracts,$@),generate,check)

.PHONY: ci-approval-db-check ci-approval-api-test
ci-approval-db-check: contracts-check access-check
	@set -eu; for chart in charts/*.sql; do $(PSQL) < "$$chart"; done

ci-approval-api-test:
	@set -eu; \
	PGRST_JWT_SECRET=$$(node -p "require('node:crypto').randomBytes(32).toString('hex')"); \
	export PGRST_JWT_SECRET; \
	$(COMPOSE) up -d api; \
	$(MAKE_COMMAND) api-test; \
	address=$$($(COMPOSE) port api 3000); \
	database=$$($(COMPOSE) port db 5432); \
	fixture=$$($(PSQL) < tools/http-fixture.sql); \
	API_URL="http://$$address" PGPORT="$${database##*:}" APPROVAL_FIXTURE="$$fixture" node tools/http-test.cjs; \
	session=$$(SESSION="$$($(PSQL) < tools/dev-session.sql)" WEB_URL= node tools/dev-session.cjs); \
	cd web && VITE_API_URL="http://$$address" SESSION_HASH="$${session#Open }" npx --no-install playwright test --project journey

inspect:
	$(PSQL) < tools/inspect.sql
	@ls database/test/*.sql

schema:
	@$(COMPOSE) exec -T db pg_dump -U postgres -d starter --schema-only -n app -n api -n worker

# Runs jobs from the development database. Set PROVIDER_URL first.
worker:
	cd go && PGHOST=127.0.0.1 PGPORT=$(DB_PORT) PGDATABASE=starter PGUSER=app_worker PGPASSWORD=local-worker-only \
		$(GO) run ./cmd/worker
