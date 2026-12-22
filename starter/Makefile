SHELL := /bin/sh
API_PORT ?= 3300
export API_PORT
COMPOSE := docker compose --env-file .scaffold/images.env
SQITCH := $(COMPOSE) run --rm -T sqitch
GO := go
NPM := npm --prefix web

.PHONY: setup check up down db-deploy db-test db-roundtrip api-test web-dev go-dev tf-check

setup:
	$(NPM) ci

check:
	cd .scaffold/cli && test -z "$$(gofmt -l .)" && $(GO) vet ./... && $(GO) test ./...
	cd go && test -z "$$(gofmt -l cmd)" && $(GO) vet ./... && $(GO) test -race ./...
	$(NPM) run build

up: db-deploy
	$(COMPOSE) up -d api

down:
	$(COMPOSE) down

db-deploy:
	$(COMPOSE) up -d --wait db
	$(SQITCH) deploy --verify

db-test:
	$(COMPOSE) exec -T db sh -ec 'pg_prove -U postgres -d starter /guardrails.sql /tests/*.sql'

db-roundtrip: db-deploy
	$(COMPOSE) stop api
	$(SQITCH) revert -y
	$(SQITCH) deploy --verify
	$(COMPOSE) up -d api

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

include .scaffold/ci.mk
