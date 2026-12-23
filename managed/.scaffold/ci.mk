# Both entry points own their disposable stack. Use the same explicit project
# for every Compose call, even when a caller sets a project on Make's command line.
.PHONY: ci db-roundtrip
ci: check

ci db-roundtrip:
	@set -eu; \
	tmp=$$(mktemp -d "$${TMPDIR:-/tmp}/scaffold-ci-XXXXXXXXXXXX"); \
	project=$$(basename "$$tmp" | tr '[:upper:]' '[:lower:]'); \
	rmdir "$$tmp"; \
	export API_PORT=; \
	compose() { $(COMPOSE) -p "$$project" "$$@"; }; \
	trap 'compose down --volumes' EXIT; \
	compose up -d --wait db; \
	compose run --rm -T sqitch deploy --verify; \
	compose run --rm -T sqitch revert -y; \
	compose run --rm -T sqitch deploy --verify; \
	if [ "$@" = ci ]; then \
		if [ -f tools/verify-db.sh ]; then COMPOSE_PROJECT_NAME="$$project" MAKEFLAGS= sh tools/verify-db.sh; fi; \
		$(MAKE_COMMAND) COMPOSE_PROJECT_NAME="$$project" API_PORT= db-test; \
		if [ -n "$(wildcard database/test/ci/*.sql)" ]; then \
			compose exec -T db sh -ec 'pg_prove -U postgres -d starter /tests/ci/*.sql'; \
		fi; \
		export PGRST_JWT_SECRET=$$(node -p "require('node:crypto').randomBytes(32).toString('hex')"); \
		compose up -d api; \
		$(MAKE_COMMAND) COMPOSE_PROJECT_NAME="$$project" API_PORT= api-test; \
		if [ -f tools/http-test.cjs ]; then COMPOSE_PROJECT_NAME="$$project" API_URL="http://$$(compose port api 3000)" node tools/http-test.cjs; fi; \
	fi
