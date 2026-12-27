SHELL := /bin/sh
API_PORT ?= 3300
export API_PORT
COMPOSE := docker compose --env-file .scaffold/images.env
SQITCH := $(COMPOSE) run --rm -T sqitch
GO := go
NPM := npm --prefix web

.PHONY: setup check plan-check up down db-deploy db-test db-roundtrip api-test web-dev go-dev tf-check

setup:
	$(NPM) ci
	@test -n "$$CHROMIUM_PATH" || (cd web && npx --no-install playwright install --only-shell chromium)

check: charts-check
	node --test tools/plan.test.cjs
	cd .scaffold/cli && test -z "$$(gofmt -l .)" && $(GO) vet ./... && $(GO) test ./...
	cd go && test -z "$$(gofmt -l cmd)" && $(GO) vet ./... && $(GO) test -race ./...
	$(MAKE) web-check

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
	fixture=$$($(PSQL) < tools/http-fixture.sql); \
	API_URL="http://$$address" APPROVAL_FIXTURE="$$fixture" node tools/http-test.cjs; \
	session=$$(SESSION="$$($(PSQL) < tools/dev-session.sql)" WEB_URL= node tools/dev-session.cjs); \
	cd web && VITE_API_URL="http://$$address" SESSION_HASH="$${session#Open }" npx --no-install playwright test --project journey

inspect:
	$(PSQL) < tools/inspect.sql
	@ls database/test/*.sql

schema:
	@$(COMPOSE) exec -T db pg_dump -U postgres -d starter --schema-only -n app -n api

worker:
	cd go && $(GO) run ./cmd/worker
