SELECT EXISTS (
    SELECT FROM pg_roles
    WHERE rolname = :'api_role' AND rolcanlogin AND rolname <> current_user
      AND NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls)
  ) AS api_role_ok,
  current_schema() = 'public' AS public_schema,
  to_regclass('public.schema_migrations') IS NOT NULL AS has_history
\gset
\if :api_role_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Expected a separate, unprivileged API login role'; END $$;
\endif
\if :public_schema
\else
DO $$ BEGIN RAISE EXCEPTION 'Expected public as the migration schema'; END $$;
\endif

\if :has_history
SELECT count(*) = 0 OR
  (count(*) = 1 AND bool_and(version BETWEEN 1 AND :expected_version AND NOT dirty)) AS source_ok
FROM public.schema_migrations
\gset
\if :source_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Unexpected or dirty source schema'; END $$;
\endif
\endif

-- Prevent earlier CNPG defaults from granting broad access to newly created tables.
BEGIN;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM :"api_role";
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON SEQUENCES FROM :"api_role";
COMMIT;
