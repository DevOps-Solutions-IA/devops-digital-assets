BEGIN;
-- Private resolver for the dedicated laboratory quote worker. No session UUID
-- is returned to the BFF, browser, web runtime, or public institutional API.
CREATE ROLE dda_portal_quote_resolver NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS NOINHERIT;
GRANT USAGE ON SCHEMA portal TO dda_portal_quote_resolver,dda_client_operator,dda_client_approver;
CREATE INDEX institutional_quote_request_tenant_quote ON institutional.quote_request(tenant_id,quote_id);
CREATE FUNCTION portal.quote_session(p_handle text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE s uuid;
BEGIN
 SELECT a.session_id INTO s
 FROM identity.web_session w JOIN identity.auth_session a USING(session_id)
 JOIN identity.membership m USING(tenant_id,subject) JOIN identity.organization o USING(tenant_id)
 WHERE p_handle ~ '^[A-Za-z0-9_-]{43}$' AND w.handle_hash=sha256(convert_to(p_handle,'UTF8'))
 AND a.revoked_at IS NULL AND a.issued_at<=clock_timestamp() AND a.expires_at>clock_timestamp() AND m.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE='28000'; END IF;
 IF NOT EXISTS(SELECT 1 FROM institutional.context(s) c WHERE c.role IN ('CLIENT_OPERATOR','CLIENT_APPROVER'))
 THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 RETURN s::text;
END $$;
ALTER FUNCTION portal.quote_session(text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.quote_session(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.quote_session(text) TO dda_portal_quote_resolver;

-- Tenant-scoped list of actual institutional quote requests, not synthetic order
-- snapshots. Only the canonical quote readers can access it.
CREATE FUNCTION portal.quote_page(s uuid,r text,p_before text,p_limit integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; out jsonb;
BEGIN
 IF r NOT IN ('CLIENT_OPERATOR','CLIENT_APPROVER') THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 t:=identity.authorized_scope(s,r,false);
 IF p_before IS NULL OR (p_before<>'' AND p_before !~ '^[A-Za-z0-9_-]{1,128}$') OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN
 RAISE EXCEPTION 'invalid page' USING ERRCODE='22023'; END IF;
 WITH ids AS MATERIALIZED (
  SELECT q.quote_id,q.expires_at,CASE WHEN a.order_id IS NOT NULL THEN 'APPROVED'
    WHEN q.expires_at<=clock_timestamp() THEN 'EXPIRED'
    WHEN c.quote_id IS NOT NULL THEN 'ACCEPTED' ELSE 'OFFERED' END AS status
  FROM orders.lab_quote q LEFT JOIN orders.client_acceptance c USING(tenant_id,quote_id)
  LEFT JOIN orders.approved_order a USING(tenant_id,quote_id)
  WHERE q.tenant_id=t AND (p_before='' OR q.quote_id COLLATE "C"<p_before COLLATE "C")
  AND EXISTS(SELECT 1 FROM institutional.quote_request z WHERE z.tenant_id=t AND z.quote_id=q.quote_id)
  ORDER BY q.quote_id COLLATE "C" DESC LIMIT p_limit+1
 ), page AS (SELECT * FROM ids ORDER BY quote_id COLLATE "C" DESC LIMIT p_limit)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('quote_id',quote_id,'status',status,'expires_at',floor(extract(epoch FROM expires_at))::bigint) ORDER BY quote_id COLLATE "C" DESC),'[]'::jsonb),
 'next_before',CASE WHEN (SELECT count(*) FROM ids)>p_limit THEN min(quote_id COLLATE "C") ELSE NULL END) INTO out FROM page;
 RETURN out;
END $$;
ALTER FUNCTION portal.quote_page(uuid,text,text,integer) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.quote_page(uuid,text,text,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.quote_page(uuid,text,text,integer) TO dda_client_operator,dda_client_approver;

-- Minimal selection of existing admissible case and wallet references for a new
-- quote. Eligibility remains authoritative in institutional.issue_quote.
CREATE FUNCTION portal.quote_options(s uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'CLIENT_OPERATOR',true); cases jsonb; wallets jsonb;
BEGIN
 SELECT coalesce(jsonb_agg(jsonb_build_object('case_ref',case_ref,'asset',asset) ORDER BY case_ref),'[]'::jsonb) INTO cases
 FROM (SELECT a.case_ref,a.asset FROM compliance.assessment a
 WHERE a.tenant_id=t AND a.asset IN ('USD','COP') AND a.case_ref ~ '^[A-Za-z0-9_-]{1,128}$' AND a.verdict='CLEAR' AND a.observed_at<=clock_timestamp() AND a.expires_at>clock_timestamp()
 AND NOT EXISTS(SELECT 1 FROM compliance.assessment n WHERE n.tenant_id=t AND n.case_ref=a.case_ref AND n.assessment_id>a.assessment_id)
 AND EXISTS(SELECT 1 FROM compliance.review v JOIN identity.membership m ON m.tenant_id=v.tenant_id AND m.subject=v.reviewer
 WHERE v.tenant_id=t AND v.assessment_id=a.assessment_id AND v.decision='APPROVE' AND m.active AND m.role='COMPLIANCE_REVIEWER')
 AND EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 ORDER BY a.case_ref LIMIT 50) x;
 SELECT coalesce(jsonb_agg(jsonb_build_object('wallet_ref',wallet_ref,'asset',asset) ORDER BY wallet_ref),'[]'::jsonb) INTO wallets
 FROM (SELECT w.wallet_ref,w.asset FROM settlement.wallet w WHERE w.tenant_id=t
 AND NOT EXISTS(SELECT 1 FROM settlement.wallet_revocation v WHERE v.tenant_id=t AND v.wallet_ref=w.wallet_ref) ORDER BY w.wallet_ref LIMIT 50) x;
 RETURN jsonb_build_object('cases',cases,'wallets',wallets);
END $$;
ALTER FUNCTION portal.quote_options(uuid) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.quote_options(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.quote_options(uuid) TO dda_client_operator;
COMMIT;
