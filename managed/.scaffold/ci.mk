# Shared checks run against a disposable Compose project.
.PHONY: ci

ci: check
	@set -e; \
	export COMPOSE_PROJECT_NAME=scaffold-ci-$$$$ API_PORT=; \
	trap '$(COMPOSE) down --volumes' EXIT; \
	$(MAKE) db-roundtrip; \
	$(MAKE) db-test; \
	$(MAKE) api-test
