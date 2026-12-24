-- Docker-only roles. Provision production identities independently.
CREATE ROLE app_owner NOLOGIN;
CREATE ROLE app_anon NOLOGIN;
CREATE ROLE app_reviewer NOLOGIN;
CREATE ROLE api_authenticator LOGIN NOINHERIT PASSWORD 'local-postgrest-only';
GRANT app_anon TO api_authenticator;
CREATE EXTENSION pgtap;
CREATE ROLE app_dispatcher NOLOGIN;
CREATE ROLE app_member NOLOGIN;
GRANT app_dispatcher, app_member TO api_authenticator;
-- These own API commands, so row-level security also applies inside them.
-- Never grant them to api_authenticator or to any login role.
CREATE ROLE app_member_command NOLOGIN;
CREATE ROLE app_dispatcher_command NOLOGIN;
-- Local Unix socket only. Never grant to api_authenticator.
CREATE ROLE app_observer LOGIN;
ALTER ROLE app_observer SET default_transaction_read_only = on;
