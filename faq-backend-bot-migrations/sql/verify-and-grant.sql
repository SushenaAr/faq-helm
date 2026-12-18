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
  :expected_version >= 10 AS has_packages,
  :expected_version >= 14 AS has_widgets_and_support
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

\if :has_widgets_and_support
REVOKE ALL ON public.widget_configs, public.widget_allowed_origins, public.widget_sessions,
  public.support_tickets, public.support_ticket_history, public.platform_support_operators,
  public.visitor_contact_requests, public.visitor_contact_create_replays,
  public.visitor_contact_status_replays FROM :"api_role";
GRANT SELECT ON public.support_tickets TO :"api_role";
GRANT SELECT (ticket_id, position, status, changed_at) ON public.support_ticket_history TO :"api_role";
GRANT EXECUTE ON FUNCTION public.create_support_ticket(uuid,uuid,bytea,uuid,uuid,text,text,text),
  public.change_support_ticket_status(uuid,uuid,bytea,uuid,uuid,text) TO :"api_role";
GRANT SELECT (account_id, agent_id, draft), UPDATE (draft) ON public.widget_configs TO :"api_role";
GRANT SELECT ON public.visitor_contact_requests,
  public.visitor_contact_create_replays, public.visitor_contact_status_replays TO :"api_role";
GRANT INSERT (id, account_id, agent_id, visitor_id, conversation_id, message_id,
  contact, consent_version, created_at, contact_expires_at)
  ON public.visitor_contact_requests TO :"api_role";
GRANT INSERT ON public.visitor_contact_create_replays, public.visitor_contact_status_replays TO :"api_role";
GRANT UPDATE (status) ON public.visitor_contact_requests TO :"api_role";
GRANT EXECUTE ON FUNCTION public.purge_expired_visitor_contacts() TO :"api_role";
GRANT SELECT ON public.widget_allowed_origins TO :"api_role";
GRANT SELECT, INSERT ON public.widget_sessions TO :"api_role";
GRANT SELECT (company_name) ON public.accounts TO :"api_role";
GRANT SELECT (published) ON public.widget_configs TO :"api_role";
GRANT EXECUTE ON FUNCTION public.lock_active_widget_session(bytea,uuid),
  public.purge_expired_widget_sessions() TO :"api_role";
\endif
COMMIT;
