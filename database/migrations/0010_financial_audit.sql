BEGIN;
CREATE TABLE orders.route_evidence(
 tenant_id text NOT NULL,quote_id text NOT NULL,terms_hash text NOT NULL,
 document jsonb NOT NULL CHECK(jsonb_typeof(document)='object'),
 digest text NOT NULL CHECK(digest ~ '^[0-9a-f]{64}$'),
 PRIMARY KEY(tenant_id,quote_id),
 FOREIGN KEY(tenant_id,quote_id,terms_hash) REFERENCES orders.quote_terms(tenant_id,quote_id,terms_hash)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON orders.route_evidence FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON orders.route_evidence TO dda_executor;
CREATE FUNCTION orders.publish_audited_quote(p_quote text,p_case text,p_wallet text,p_principal_asset text,p_principal text,p_delivery_asset text,p_delivery text,p_fee text,p_total text,p_bps integer,p_policy bigint,p_exp bigint,p_evidence jsonb)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; h text; cost numeric; margin numeric; probability integer;
BEGIN
 SELECT s.tenant_id INTO t FROM orders.quote_source s JOIN identity.organization o USING(tenant_id) WHERE s.login_name=session_user AND s.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'source denied' USING ERRCODE='42501'; END IF;
 IF p_evidence IS NULL OR jsonb_typeof(p_evidence)<>'object' OR octet_length(p_evidence::text)>16000
 OR p_evidence->>'schema' IS DISTINCT FROM 'DDA_LAB_ROUTE_EVIDENCE_V1'
 OR coalesce(p_evidence->>'provider','') NOT IN ('Hashflow','ZeroX','Cow','OneInch','Otc')
 OR coalesce(p_evidence->>'offer_id','') !~ '^[A-Za-z0-9_-]{1,128}$'
 OR coalesce(p_evidence->>'offer_sha256','') !~ '^[0-9a-f]{64}$'
 OR p_evidence->>'principal_asset' IS DISTINCT FROM p_principal_asset OR p_evidence->>'principal_units' IS DISTINCT FROM p_principal
 OR p_evidence->>'delivery_asset' IS DISTINCT FROM p_delivery_asset OR p_evidence->>'delivery_units' IS DISTINCT FROM p_delivery
 OR p_evidence->>'fee_units' IS DISTINCT FROM p_fee OR p_evidence->>'total_units' IS DISTINCT FROM p_total
 OR p_evidence->>'fee_bps' IS DISTINCT FROM p_bps::text OR p_evidence->>'policy_version' IS DISTINCT FROM p_policy::text
 OR p_evidence->>'expires_at' IS DISTINCT FROM p_exp::text
 OR coalesce(p_evidence->>'curve_version','') !~ '^[1-9][0-9]{0,9}$'
 OR coalesce(p_evidence->>'cost_units','') !~ '^(0|[1-9][0-9]{0,19})$'
 OR coalesce(p_evidence->>'margin_units','') !~ '^(0|[1-9][0-9]{0,19})$'
 OR coalesce(p_evidence->>'probability_bps','') !~ '^[1-9][0-9]{0,4}$'
 OR coalesce(p_evidence->>'expected_numerator','') !~ '^(0|[1-9][0-9]{0,24})$'
 THEN RAISE EXCEPTION 'route evidence mismatch' USING ERRCODE='23514'; END IF;
 cost:=(p_evidence->>'cost_units')::numeric; margin:=(p_evidence->>'margin_units')::numeric; probability:=(p_evidence->>'probability_bps')::integer;
 IF probability>10000 OR cost+margin<>p_fee::numeric OR (p_evidence->>'expected_numerator')::numeric<>margin*probability THEN RAISE EXCEPTION 'route calculation mismatch' USING ERRCODE='23514'; END IF;
 h:=orders.publish_quote(p_quote,p_case,p_wallet,p_principal_asset,p_principal,p_delivery_asset,p_delivery,p_fee,p_total,p_bps,p_policy,p_exp);
 INSERT INTO orders.route_evidence VALUES(t,p_quote,h,p_evidence,encode(sha256(convert_to(p_evidence::text,'UTF8')),'hex'));
 RETURN h;
END $$;
ALTER FUNCTION orders.publish_audited_quote(text,text,text,text,text,text,text,text,text,integer,bigint,bigint,jsonb) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION orders.publish_audited_quote(text,text,text,text,text,text,text,text,text,integer,bigint,bigint,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION orders.publish_audited_quote(text,text,text,text,text,text,text,text,text,integer,bigint,bigint,jsonb) TO dda_quote_source;
REVOKE EXECUTE ON FUNCTION orders.publish_quote(text,text,text,text,text,text,text,text,text,integer,bigint,bigint) FROM dda_quote_source;
CREATE FUNCTION orders.read_route_evidence(p_session uuid,p_quote text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'PLATFORM_AUDITOR',true); result jsonb;
BEGIN
 SELECT jsonb_build_object('terms_hash',e.terms_hash,'document',e.document,'digest',e.digest) INTO result FROM orders.route_evidence e
 WHERE e.tenant_id=t AND e.quote_id=p_quote AND e.digest=encode(sha256(convert_to(e.document::text,'UTF8')),'hex');
 IF NOT FOUND THEN RAISE EXCEPTION 'route evidence unavailable' USING ERRCODE='42501'; END IF; RETURN result;
END $$;
ALTER FUNCTION orders.read_route_evidence(uuid,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION orders.read_route_evidence(uuid,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA orders,settlement TO dda_audit_runtime;
GRANT EXECUTE ON FUNCTION orders.read_route_evidence(uuid,text) TO dda_audit_runtime;
-- Independent read-only role recomputes the expected postings from the original linked observations and terms.
CREATE FUNCTION settlement.audit_reconciliation(p_session uuid,p_order bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'PLATFORM_AUDITOR',true); q orders.lab_quote%ROWTYPE; v orders.quote_terms%ROWTYPE; r settlement.reconciliation%ROWTYPE; b settlement.bank_event%ROWTYPE; p settlement.provider_event%ROWTYPE; expected jsonb; actual jsonb; linked boolean; result text; reversal_id bigint; reversal_ok boolean;
BEGIN
 SELECT o.* INTO r FROM settlement.reconciliation o WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'reconciliation unavailable' USING ERRCODE='42501'; END IF;
 SELECT x.* INTO q FROM orders.approved_order o JOIN orders.lab_quote x USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 SELECT * INTO v FROM orders.quote_terms WHERE tenant_id=t AND quote_id=q.quote_id;
 SELECT * INTO b FROM settlement.bank_event WHERE tenant_id=t AND event_id=r.bank_event_id;
 SELECT * INTO p FROM settlement.provider_event WHERE tenant_id=t AND event_id=r.provider_event_id;
 linked:=coalesce(b.status='CONFIRMED' AND b.asset=q.principal_asset AND b.units=q.principal_units AND p.status='FINAL' AND p.asset=v.delivery_asset AND p.units=v.delivery_units AND p.wallet_ref=v.wallet_ref
 AND EXISTS(SELECT 1 FROM settlement.funding f WHERE f.tenant_id=t AND f.order_id=p_order AND f.reference=b.reference)
 AND EXISTS(SELECT 1 FROM settlement.attempt a WHERE a.tenant_id=t AND a.order_id=p_order AND a.attempt_ref=p.attempt_ref)
 AND EXISTS(SELECT 1 FROM ledger.outbox e WHERE e.tenant_id=t AND e.journal_id=r.journal_id),false);
 expected:=jsonb_build_array(
 jsonb_build_object('account','client_external','asset',b.asset,'side','D','units',b.units::text),
 jsonb_build_object('account','client_clearing','asset',b.asset,'side','C','units',b.units::text),
 jsonb_build_object('account','client_external','asset',p.asset,'side','D','units',p.units::text),
 jsonb_build_object('account','client_clearing','asset',p.asset,'side','C','units',p.units::text));
 IF v.fee_units>0 THEN expected:=expected||jsonb_build_array(jsonb_build_object('account','fee_receivable','asset',b.asset,'side','D','units',v.fee_units::text),jsonb_build_object('account','fee_revenue','asset',b.asset,'side','C','units',v.fee_units::text)); END IF;
 SELECT jsonb_agg(jsonb_build_object('account',account_id,'asset',asset,'side',side,'units',units::text) ORDER BY line_no) INTO actual FROM ledger.posting WHERE tenant_id=t AND journal_id=r.journal_id;
 SELECT c.journal_id INTO reversal_id FROM settlement.compensation c WHERE c.tenant_id=t AND c.order_id=p_order;
 IF FOUND THEN
  reversal_ok:=EXISTS(SELECT 1 FROM ledger.journal j WHERE j.tenant_id=t AND j.journal_id=reversal_id AND j.reverses_id=r.journal_id)
  AND EXISTS(SELECT 1 FROM ledger.outbox e WHERE e.tenant_id=t AND e.journal_id=reversal_id)
  AND (SELECT count(*) FROM ledger.posting WHERE tenant_id=t AND journal_id=reversal_id)=jsonb_array_length(expected)
  AND NOT EXISTS(SELECT 1 FROM ledger.posting WHERE tenant_id=t AND journal_id IN(r.journal_id,reversal_id)
     GROUP BY asset,account_id HAVING sum(CASE side WHEN 'D' THEN units ELSE -units END)<>0);
 END IF;
 result:=CASE WHEN NOT linked OR actual IS DISTINCT FROM expected OR reversal_ok IS FALSE THEN 'DIVERGENCE' WHEN reversal_ok THEN 'ORIGINAL_MATCH_COMPENSATED' WHEN EXISTS(SELECT 1 FROM settlement.exception_event e WHERE e.tenant_id=t AND e.order_id=p_order) THEN 'ORIGINAL_MATCH_REVIEW_REQUIRED' ELSE 'ORIGINAL_MATCH' END;
 RETURN jsonb_build_object('order_id',p_order::text,'journal_id',r.journal_id::text,'original_observations_match',linked,'original_postings_match',actual IS NOT DISTINCT FROM expected,'compensation_match',reversal_ok,'result',result);
END $$;
ALTER FUNCTION settlement.audit_reconciliation(uuid,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.audit_reconciliation(uuid,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION settlement.audit_reconciliation(uuid,bigint) TO dda_audit_runtime;
COMMIT;
