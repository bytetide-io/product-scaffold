# Working in this project

Read [the shared engineering rules](.scaffold/agent/engineering.md) and
[the project decisions](CLAUDE.md) before editing. Implement product rules
in PostgreSQL and test them there. Use Go only for work the database cannot
do. Keep React focused on presentation and input, and follow
[the frontend rules](.scaffold/agent/frontend.md) in `web/`. Run `make ci` before
asking for an independent review against the exact commit.
