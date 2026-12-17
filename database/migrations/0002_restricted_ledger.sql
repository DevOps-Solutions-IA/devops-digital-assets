BEGIN;
CREATE SCHEMA identity;
REVOKE ALL ON SCHEMA identity FROM PUBLIC;
CREATE ROLE dda_executor NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOBYPASSRLS;
CREATE ROLE dda_finance_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE dda_audit_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE identity.organization (
 tenant_id text PRIMARY KEY CHECK(length(btrim(tenant_id)) BETWEEN 1 AND 128),
 active boolean NOT NULL DEFAULT true
);
CREATE TABLE identity.membership (
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 subject text NOT NULL CHECK(length(btrim(subject)) BETWEEN 1 AND 128),
 role text NOT NULL CHECK(role IN ('CLIENT_VIEWER','CLIENT_OPERATOR','CLIENT_APPROVER','COMPLIANCE_REVIEWER','FINANCE_OPERATOR','PLATFORM_AUDITOR')),
 active boolean NOT NULL DEFAULT true,
 PRIMARY KEY(tenant_id,subject)
);
CREATE TABLE identity.db_principal (
 login_name name PRIMARY KEY,
 tenant_id text NOT NULL, subject text NOT NULL,
 FOREIGN KEY(tenant_id,subject) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TABLE identity.auth_session (
 session_id uuid PRIMARY KEY,
 tenant_id text NOT NULL, subject text NOT NULL,
 issued_at timestamptz NOT NULL, expires_at timestamptz NOT NULL,
 mfa_verified_at timestamptz,
 revoked_at timestamptz,
 FOREIGN KEY(tenant_id,subject) REFERENCES identity.membership(tenant_id,subject),
 CHECK(expires_at>issued_at AND expires_at<=issued_at+interval '12 hours'),
 CHECK(mfa_verified_at IS NULL OR (mfa_verified_at>=issued_at AND mfa_verified_at<expires_at)),
 CHECK(revoked_at IS NULL OR revoked_at>=issued_at)
);
CREATE TABLE ledger.delivery_receipt (
 tenant_id text NOT NULL, event_id bigint NOT NULL REFERENCES ledger.outbox(event_id),
 consumer text NOT NULL CHECK(consumer='LOCAL_RECONCILIATION_V1'),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,event_id,consumer)
);
ALTER TABLE ledger.outbox ADD CONSTRAINT outbox_tenant_event_unique UNIQUE(tenant_id,event_id);
ALTER TABLE ledger.delivery_receipt ADD CONSTRAINT delivery_tenant_fk FOREIGN KEY(tenant_id,event_id) REFERENCES ledger.outbox(tenant_id,event_id);
CREATE TRIGGER receipt_immutable BEFORE UPDATE OR DELETE ON ledger.delivery_receipt FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
-- The executor is intentionally NOLOGIN and not granted to any runtime role.
GRANT USAGE ON SCHEMA identity,ledger TO dda_executor;
GRANT SELECT ON identity.organization,identity.membership,identity.db_principal,identity.auth_session TO dda_executor;
GRANT SELECT ON ledger.account,ledger.journal,ledger.posting,ledger.outbox,ledger.delivery_receipt TO dda_executor;
GRANT INSERT ON ledger.journal,ledger.posting,ledger.outbox,ledger.delivery_receipt TO dda_executor;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA ledger TO dda_executor;
GRANT EXECUTE ON FUNCTION ledger.post(text,text,jsonb,bigint) TO dda_executor;
CREATE FUNCTION identity.authorized_scope(p_session uuid,p_role text,p_mfa boolean)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text;
BEGIN
 SELECT m.tenant_id INTO v_tenant
 FROM identity.db_principal d
 JOIN identity.membership m ON m.tenant_id=d.tenant_id AND m.subject=d.subject
 JOIN identity.organization o ON o.tenant_id=m.tenant_id
 JOIN identity.auth_session s ON s.tenant_id=m.tenant_id AND s.subject=m.subject
 WHERE d.login_name=session_user AND s.session_id=p_session AND m.active AND o.active
 AND m.role=p_role AND s.revoked_at IS NULL AND s.issued_at<=clock_timestamp()
 AND s.expires_at>clock_timestamp()
 AND (NOT p_mfa OR (s.mfa_verified_at IS NOT NULL AND s.mfa_verified_at<=clock_timestamp()
 AND s.mfa_verified_at>clock_timestamp()-interval '15 minutes'));
 IF NOT FOUND THEN RAISE EXCEPTION 'authorization denied' USING ERRCODE='42501'; END IF;
 RETURN v_tenant;
END $$;
ALTER FUNCTION identity.authorized_scope(uuid,text,boolean) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION identity.authorized_scope(uuid,text,boolean) FROM PUBLIC;
CREATE FUNCTION ledger.post_scoped(p_session uuid,p_key text,p_lines jsonb,p_reverse bigint DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text;
BEGIN
 v_tenant:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
 RETURN ledger.post(v_tenant,p_key,p_lines,p_reverse);
END $$;
ALTER FUNCTION ledger.post_scoped(uuid,text,jsonb,bigint) OWNER TO dda_executor;
CREATE FUNCTION ledger.read_journals(p_session uuid,p_after bigint DEFAULT 0,p_limit integer DEFAULT 100)
RETURNS TABLE(journal_id bigint,created_at timestamptz,reverses_id bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text;
BEGIN
 IF p_after IS NULL OR p_after<0 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid page' USING ERRCODE='22023'; END IF;
 v_tenant:=identity.authorized_scope(p_session,'PLATFORM_AUDITOR',true);
 RETURN QUERY SELECT j.journal_id,j.created_at,j.reverses_id FROM ledger.journal j WHERE j.tenant_id=v_tenant AND j.journal_id>p_after ORDER BY j.journal_id LIMIT p_limit;
END $$;
ALTER FUNCTION ledger.read_journals(uuid,bigint,integer) OWNER TO dda_executor;
CREATE FUNCTION ledger.pending_local(p_session uuid,p_limit integer DEFAULT 100)
RETURNS TABLE(event_id bigint,journal_id bigint) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text;
BEGIN
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid page' USING ERRCODE='22023'; END IF;
 v_tenant:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
 RETURN QUERY SELECT e.event_id,e.journal_id FROM ledger.outbox e WHERE e.tenant_id=v_tenant AND NOT EXISTS(SELECT 1 FROM ledger.delivery_receipt r WHERE r.tenant_id=v_tenant AND r.event_id=e.event_id AND r.consumer='LOCAL_RECONCILIATION_V1') ORDER BY e.event_id LIMIT p_limit;
END $$;
ALTER FUNCTION ledger.pending_local(uuid,integer) OWNER TO dda_executor;
CREATE FUNCTION ledger.record_local_receipt(p_session uuid,p_event bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text; v_count integer;
BEGIN
 v_tenant:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
 IF NOT EXISTS(SELECT 1 FROM ledger.outbox e WHERE e.event_id=p_event AND e.tenant_id=v_tenant) THEN RAISE EXCEPTION 'unknown event in scope' USING ERRCODE='42501'; END IF;
 INSERT INTO ledger.delivery_receipt(tenant_id,event_id,consumer) VALUES(v_tenant,p_event,'LOCAL_RECONCILIATION_V1') ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS v_count=ROW_COUNT;
 RETURN v_count=1;
END $$;
ALTER FUNCTION ledger.record_local_receipt(uuid,bigint) OWNER TO dda_executor;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA identity FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ledger FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA identity,ledger FROM PUBLIC;
GRANT USAGE ON SCHEMA ledger TO dda_finance_runtime,dda_audit_runtime;
GRANT EXECUTE ON FUNCTION ledger.post_scoped(uuid,text,jsonb,bigint),ledger.pending_local(uuid,integer),ledger.record_local_receipt(uuid,bigint) TO dda_finance_runtime;
GRANT EXECUTE ON FUNCTION ledger.read_journals(uuid,bigint,integer) TO dda_audit_runtime;
COMMIT;
