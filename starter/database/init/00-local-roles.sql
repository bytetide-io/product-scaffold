-- Docker-only roles. Provision production identities independently.
CREATE ROLE app_owner NOLOGIN;
CREATE ROLE app_anon NOLOGIN;
CREATE ROLE app_reviewer NOLOGIN;
CREATE ROLE api_authenticator LOGIN NOINHERIT PASSWORD 'local-postgrest-only';
GRANT app_anon TO api_authenticator;
CREATE EXTENSION pgtap;
