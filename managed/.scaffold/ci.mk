# Both entry points own their disposable stack. Use the same explicit project
# for every Compose call, even when a caller sets a project on Make's command line.
.PHONY: ci db-roundtrip scaffold-check
ci: scaffold-check check

# The shared checks only mean something if they match the installed release.
scaffold-check:
	@tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	go -C .scaffold/cli build -o "$$tmp/scaffold" . && "$$tmp/scaffold" verify

ci db-roundtrip:
	@set -eu; \
	tmp=$$(mktemp -d "$${TMPDIR:-/tmp}/scaffold-ci-XXXXXXXXXXXX"); \
	project=$$(basename "$$tmp" | tr '[:upper:]' '[:lower:]'); \
	rmdir "$$tmp"; \
	export API_PORT= DB_PORT=; \
	compose() { $(COMPOSE) -p "$$project" "$$@"; }; \
	trap 'compose down --volumes' EXIT; \
	compose up -d --wait db; \
	compose run --rm -T sqitch deploy --verify; \
	compose run --rm -T sqitch revert -y; \
	compose run --rm -T sqitch deploy --verify; \
	if [ "$@" = ci ]; then \
		if [ -d database/schema ]; then \
			COMPOSE_PROJECT_NAME="$$project" node .scaffold/db/schema.mjs check; \
		fi; \
		if [ -n "$(CI_DB_CHECK_TARGET)" ]; then \
			$(MAKE_COMMAND) COMPOSE_PROJECT_NAME="$$project" API_PORT= DB_PORT= $(CI_DB_CHECK_TARGET); \
		fi; \
		$(MAKE_COMMAND) COMPOSE_PROJECT_NAME="$$project" API_PORT= DB_PORT= db-test refusal-tests; \
		if [ -n "$(wildcard database/test/ci/*.sql)" ]; then \
			compose exec -T db sh -ec 'pg_prove -U postgres -d starter /tests/ci/*.sql'; \
		fi; \
		if [ -n "$(CI_API_TEST_TARGET)" ]; then \
			$(MAKE_COMMAND) COMPOSE_PROJECT_NAME="$$project" API_PORT= DB_PORT= $(CI_API_TEST_TARGET); \
		else \
			compose up -d api; \
			$(MAKE_COMMAND) COMPOSE_PROJECT_NAME="$$project" API_PORT= DB_PORT= api-test; \
		fi; \
	fi

# Every API view and command needs a database test, named after it, that proves who
# it turns away. db-test runs them. This only finds the missing ones.
.PHONY: refusal-tests
refusal-tests:
	@set -eu; missing=; \
	names=$$($(COMPOSE) exec -T db psql -XqAt -v ON_ERROR_STOP=1 -U postgres -d starter < .scaffold/db/api-names.sql); \
	for name in $$names; do \
		grep -rqE "api\.$$name (refuses|hides) " database/test || missing="$$missing api.$$name"; \
	done; \
	if [ -n "$$missing" ]; then \
		echo "No refusal test for:$$missing" >&2; \
		echo "Add a test in database/test named 'api.NAME refuses a wrong tenant', or 'api.NAME hides ...' for a view." >&2; \
		exit 1; \
	fi

# The frontend rules come from this release. A product records exceptions in
# web/exceptions.json. The steps run cheapest first.
.PHONY: web-check web-static
web-static:
	@cd web && node ../.scaffold/web/check.mjs
	@cd web && npx --no-install tsc
	@cd web && npx --no-install eslint --config ../.scaffold/web/eslint.config.mjs --max-warnings 0 .
	@cd web && npx --no-install knip --config ../.scaffold/web/knip.json --no-progress --no-config-hints

web-check: web-static
	@cd web && npx --no-install playwright test --project desktop --project phone

# database/schema holds one current file per table, view and function. Edit it, then
# make migration NAME=what_changed writes the Sqitch change that gets existing databases
# there. See "Change the database" in README.md.
.PHONY: schema-check migration
schema-check: db-deploy
	@node .scaffold/db/schema.mjs check

migration:
	@$(COMPOSE) up -d --wait db
	@RENAME="$(RENAME)" DROP="$(DROP)" node .scaffold/db/schema.mjs migration "$(NAME)"

# Browse the development database and statecharts. The JSON form is for scripts and
# agents, and reads the database as it is without starting or migrating it.
.PHONY: explore explore-json
explore: db-deploy
	@node .scaffold/explore/server.mjs

explore-json:
	@node .scaffold/explore/server.mjs --json
