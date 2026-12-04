SELECT version, dirty FROM public.schema_migrations;
SELECT count(*) = 1 AND COALESCE(bool_and(version = :expected_version AND NOT dirty), false) AS schema_ok
FROM public.schema_migrations
\gset
\if :schema_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Unexpected or dirty schema version'; END $$;
\endif

SELECT :expected_version >= 2 AS has_audit,
  :expected_version >= 6 AS has_agents,
  :expected_version >= 10 AS has_packages
\gset
BEGIN;
GRANT USAGE ON SCHEMA public TO :"api_role";

-- Remove the broad table grants from earlier CNPG installs.
REVOKE ALL ON public.schema_migrations, public.users, public.accounts,
  public.account_members, public.sessions FROM :"api_role";
GRANT SELECT, INSERT ON public.users, public.accounts, public.account_members TO :"api_role";
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sessions TO :"api_role";

\if :has_audit
REVOKE ALL ON public.audit_events FROM :"api_role";
GRANT SELECT, INSERT ON public.audit_events TO :"api_role";
\endif

\if :has_agents
REVOKE ALL ON public.agents, public.agent_operations, public.agent_cleanup_requests,
  public.trial_bootstrap_intents, public.conversations, public.messages,
  public.message_sources, public.ai_requests FROM :"api_role";
GRANT SELECT, INSERT, UPDATE ON public.agents, public.agent_operations TO :"api_role";
GRANT INSERT ON public.agent_cleanup_requests, public.trial_bootstrap_intents TO :"api_role";
\endif

\if :has_packages
REVOKE ALL ON public.quota_packages, public.quota_allocations, public.quota_reservations,
  public.quota_usage_events, public.package_requests, public.platform_package_managers,
  public.package_request_decisions FROM :"api_role";
GRANT SELECT, INSERT ON public.conversations, public.messages, public.ai_requests TO :"api_role";
GRANT SELECT ON public.quota_packages, public.quota_allocations, public.quota_reservations,
  public.quota_usage_events, public.package_requests TO :"api_role";
GRANT INSERT ON public.quota_reservations, public.quota_usage_events TO :"api_role";
GRANT INSERT (id, account_id, requested_by, package_id, request_count, key_hash)
  ON public.package_requests TO :"api_role";
GRANT UPDATE (state, finalized_at) ON public.quota_reservations TO :"api_role";
GRANT UPDATE (state, result) ON public.ai_requests TO :"api_role";
GRANT UPDATE (status, answer) ON public.messages TO :"api_role";
GRANT EXECUTE ON FUNCTION public.grant_trial_quota(uuid,uuid,integer,integer),
  public.lock_chat_write(uuid,uuid,uuid,uuid),
  public.lock_package_request_member(uuid,uuid),
  public.cancel_package_request(uuid,uuid),
  public.decide_package_request(uuid,uuid,uuid,bytea,text,text,text,text,text,uuid)
  TO :"api_role";
\endif
COMMIT;
