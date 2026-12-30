-- Docker only. Cloud SQL never runs this file.
CREATE EXTENSION pgtap;
-- Local Unix socket only, for the diagnostics commands.
ALTER ROLE app_observer LOGIN;
