BEGIN;
-- A separate reversal report is sufficient to hold, never sufficient to compensate.
CREATE FUNCTION settlement.adverse_statement(t text,oid bigint) RETURNS boolean LANGUAGE sql STABLE
 SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM settlement.statement_line l WHERE l.tenant_id=t AND l.order_id=oid AND l.status IN ('REVERSED','REORG'))
$$;
REVOKE ALL ON FUNCTION settlement.adverse_statement(text,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION settlement.adverse_statement(text,bigint) TO dda_executor;

CREATE OR REPLACE FUNCTION orders.client_status(p_session uuid,p_order bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true); result jsonb;
BEGIN
 SELECT jsonb_build_object('order_id',o.order_id::text,'quote_id',o.quote_id,'principal_asset',q.principal_asset,'principal_units',q.principal_units::text,'delivery_asset',v.delivery_asset,'delivery_units',v.delivery_units::text,'fee_units',v.fee_units::text,'total_units',v.total_units::text,'wallet_ref',v.wallet_ref,'terms_hash',v.terms_hash,
 'status',CASE WHEN EXISTS(SELECT 1 FROM settlement.return_event u WHERE u.tenant_id=t AND u.order_id=p_order AND u.stage='RETURNED_LAB') THEN 'RETURNED_LAB'
 WHEN EXISTS(SELECT 1 FROM settlement.return_event u WHERE u.tenant_id=t AND u.order_id=p_order) THEN 'REVIEW_REQUIRED'
 WHEN cp.order_id IS NOT NULL THEN 'COMPENSATED_LAB' WHEN settlement.adverse_statement(t,p_order) OR EXISTS(SELECT 1 FROM settlement.exception_event x WHERE x.tenant_id=t AND x.order_id=p_order) THEN 'REVIEW_REQUIRED' WHEN c.order_id IS NOT NULL THEN 'CANCELLED' WHEN r.order_id IS NOT NULL THEN 'RECONCILED_LAB' WHEN a.order_id IS NOT NULL THEN 'SIMULATION_PENDING' ELSE 'AWAITING_WALLET_AND_FUNDING' END)
 INTO result FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) JOIN orders.quote_terms v USING(tenant_id,quote_id)
 LEFT JOIN settlement.cancellation c USING(tenant_id,order_id) LEFT JOIN settlement.compensation cp USING(tenant_id,order_id)
 LEFT JOIN settlement.reconciliation r USING(tenant_id,order_id) LEFT JOIN settlement.attempt a USING(tenant_id,order_id)
 WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF; RETURN result;
END $$;
CREATE OR REPLACE FUNCTION settlement.audit_reconciliation(p_session uuid,p_order bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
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
 result:=CASE WHEN NOT linked OR actual IS DISTINCT FROM expected OR reversal_ok IS FALSE THEN 'DIVERGENCE' WHEN reversal_ok THEN 'ORIGINAL_MATCH_COMPENSATED' WHEN settlement.adverse_statement(t,p_order) OR EXISTS(SELECT 1 FROM settlement.exception_event e WHERE e.tenant_id=t AND e.order_id=p_order) THEN 'ORIGINAL_MATCH_REVIEW_REQUIRED' ELSE 'ORIGINAL_MATCH' END;
 RETURN jsonb_build_object('order_id',p_order::text,'journal_id',r.journal_id::text,'original_observations_match',linked,'original_postings_match',actual IS NOT DISTINCT FROM expected,'compensation_match',reversal_ok,'result',result);
END $$;
CREATE OR REPLACE FUNCTION settlement.reconcile_simulation(p_session uuid,p_order bigint) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); q orders.lab_quote%ROWTYPE; terms orders.quote_terms%ROWTYPE; bank settlement.bank_event%ROWTYPE; prov settlement.provider_event%ROWTYPE; jid bigint; old settlement.reconciliation%ROWTYPE; lines jsonb;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 IF settlement.adverse_statement(t,p_order) OR EXISTS(SELECT 1 FROM settlement.exception_event WHERE tenant_id=t AND order_id=p_order) THEN RAISE EXCEPTION 'exception requires review' USING ERRCODE='42501'; END IF;
 SELECT * INTO old FROM settlement.reconciliation WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN RETURN old.journal_id; END IF;
 SELECT b.* INTO q FROM orders.approved_order o JOIN orders.lab_quote b USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown order' USING ERRCODE='42501'; END IF;
 SELECT * INTO terms FROM orders.quote_terms WHERE tenant_id=t AND quote_id=q.quote_id;
 SELECT e.* INTO bank FROM settlement.funding f JOIN settlement.bank_event e USING(tenant_id,reference) WHERE f.tenant_id=t AND f.order_id=p_order ORDER BY e.sequence DESC LIMIT 1;
 IF NOT FOUND OR bank.status<>'CONFIRMED' OR bank.asset<>q.principal_asset OR bank.units<>q.principal_units THEN RAISE EXCEPTION 'bank not reconciled' USING ERRCODE='42501'; END IF;
 SELECT e.* INTO prov FROM settlement.attempt s JOIN settlement.provider_event e USING(tenant_id,attempt_ref) WHERE s.tenant_id=t AND s.order_id=p_order ORDER BY e.sequence DESC LIMIT 1;
 IF NOT FOUND OR prov.status<>'FINAL' OR prov.asset<>terms.delivery_asset OR prov.units<>terms.delivery_units OR prov.wallet_ref<>terms.wallet_ref THEN RAISE EXCEPTION 'provider not final' USING ERRCODE='42501'; END IF;
 -- Synthetic ledger only: external principal/delivery observations separated from fee receivable/revenue.
 lines:=jsonb_build_array(
 jsonb_build_object('account','client_external','asset',bank.asset,'side','D','units',bank.units::text),
 jsonb_build_object('account','client_clearing','asset',bank.asset,'side','C','units',bank.units::text),
 jsonb_build_object('account','client_external','asset',prov.asset,'side','D','units',prov.units::text),
 jsonb_build_object('account','client_clearing','asset',prov.asset,'side','C','units',prov.units::text));
 IF terms.fee_units>0 THEN lines:=lines||jsonb_build_array(
 jsonb_build_object('account','fee_receivable','asset',bank.asset,'side','D','units',terms.fee_units::text),
 jsonb_build_object('account','fee_revenue','asset',bank.asset,'side','C','units',terms.fee_units::text)); END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(lines) v WHERE NOT EXISTS(
 SELECT 1 FROM ledger.account ac WHERE ac.tenant_id=t AND ac.account_id=v->>'account' AND ac.asset=v->>'asset'
 AND ac.classification=CASE v->>'account' WHEN 'client_external' THEN 'CLIENT_EXTERNAL_OBSERVATION' WHEN 'client_clearing' THEN 'CLIENT_CLEARING' WHEN 'fee_receivable' THEN 'FEE_RECEIVABLE' WHEN 'fee_revenue' THEN 'FEE_REVENUE' END))
 THEN RAISE EXCEPTION 'account classification mismatch' USING ERRCODE='23514'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(t||chr(31)||'lab-reconcile-'||p_order::text,0));
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM ledger.journal j WHERE j.tenant_id=t AND j.idempotency_key='lab-reconcile-'||p_order::text) THEN RAISE EXCEPTION 'unlinked journal; review required' USING ERRCODE='23505'; END IF;
 jid:=ledger.post(t,'lab-reconcile-'||p_order::text,lines);
 INSERT INTO settlement.reconciliation(tenant_id,order_id,bank_event_id,provider_event_id,journal_id) VALUES(t,p_order,bank.event_id,prov.event_id,jid);
 RETURN jid;
END $$;
CREATE OR REPLACE FUNCTION settlement.attest_line(ref text,code text,qty text,dest text,st text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text;k text;oid bigint;old settlement.statement_line%ROWTYPE;
BEGIN
 SELECT f.tenant_id,f.kind INTO t,k FROM settlement.feed f JOIN identity.organization o USING(tenant_id)
 WHERE f.login_name=session_user AND f.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'feed denied' USING ERRCODE='42501'; END IF;
 IF k='BANK' THEN SELECT order_id INTO oid FROM settlement.funding WHERE tenant_id=t AND reference=ref;
 ELSE SELECT order_id INTO oid FROM settlement.attempt WHERE tenant_id=t AND attempt_ref=ref; END IF;
 IF oid IS NULL THEN RAISE EXCEPTION 'unknown reference' USING ERRCODE='42501'; END IF;
 PERFORM settlement.lock_order(t,oid);
 IF NOT EXISTS(SELECT 1 FROM settlement.feed f JOIN identity.organization o USING(tenant_id)
 WHERE f.login_name=session_user AND f.tenant_id=t AND f.kind=k AND f.active AND o.active)
 THEN RAISE EXCEPTION 'feed changed during wait' USING ERRCODE='42501'; END IF;
 IF qty IS NULL OR qty !~ '^[1-9][0-9]{0,19}$' OR dest IS NULL OR dest !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid statement' USING ERRCODE='22023'; END IF;
 SELECT * INTO old FROM settlement.statement_line WHERE tenant_id=t AND order_id=oid AND kind=k AND status=st;
 IF FOUND THEN
  IF (old.reference,old.asset,old.units,old.destination,old.source_name) IS DISTINCT FROM (ref,code,qty::numeric,dest,session_user)
  THEN RAISE EXCEPTION 'statement conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 INSERT INTO settlement.statement_line VALUES(t,oid,k,ref,code,qty::numeric,dest,st,session_user);
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.correct_line(ref text,st text,code text,qty text,dest text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text;k text;oid bigint; original settlement.statement_line%ROWTYPE; expected record;
BEGIN
 SELECT f.tenant_id,f.kind INTO STRICT t,k FROM settlement.feed f JOIN identity.organization o USING(tenant_id)
 WHERE f.login_name=session_user AND f.active AND o.active;
 SELECT l.* INTO original FROM settlement.statement_line l WHERE l.tenant_id=t AND l.kind=k AND l.reference=ref AND l.status=st AND l.source_name=session_user;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown statement' USING ERRCODE='42501'; END IF;
 oid:=original.order_id;
 PERFORM settlement.lock_order(t,oid);
 IF NOT EXISTS(SELECT 1 FROM settlement.feed f JOIN identity.organization o USING(tenant_id)
 WHERE f.login_name=session_user AND f.tenant_id=t AND f.kind=k AND f.active AND o.active)
 THEN RAISE EXCEPTION 'feed changed during wait' USING ERRCODE='42501'; END IF;
 SELECT CASE WHEN k='BANK' THEN q.principal_asset ELSE v.delivery_asset END AS asset,
 CASE WHEN k='BANK' THEN q.principal_units ELSE v.delivery_units END AS units,
 CASE WHEN k='BANK' THEN 'FIAT' ELSE v.wallet_ref END AS destination INTO STRICT expected
 FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) JOIN orders.quote_terms v USING(tenant_id,quote_id)
 WHERE o.tenant_id=t AND o.order_id=oid;
 IF (code,qty,dest) IS DISTINCT FROM (expected.asset,expected.units::text,expected.destination)
 OR (original.asset,original.units,original.destination) IS NOT DISTINCT FROM (expected.asset,expected.units,expected.destination)
 THEN RAISE EXCEPTION 'invalid correction' USING ERRCODE='23514'; END IF;
 INSERT INTO settlement.correction(tenant_id,order_id,kind,status,asset,units,destination,source_name)
 VALUES(t,oid,k,st,code,expected.units,dest,session_user) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
COMMIT;
