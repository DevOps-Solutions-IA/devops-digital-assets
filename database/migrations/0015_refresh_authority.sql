BEGIN;
-- Refresh scope after advisory waits. A repeatable snapshot could hide revocation.
CREATE OR REPLACE FUNCTION ledger.post_scoped(p_session uuid,p_key text,p_lines jsonb,p_reverse bigint DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 IF p_key LIKE 'lab-reconcile-%' OR p_key LIKE 'lab-compensate-%' OR
 (p_reverse IS NOT NULL AND (EXISTS(SELECT 1 FROM settlement.reconciliation r WHERE r.tenant_id=t AND r.journal_id=p_reverse)
 OR EXISTS(SELECT 1 FROM settlement.compensation c WHERE c.tenant_id=t AND c.journal_id=p_reverse)))
 THEN RAISE EXCEPTION 'settlement journal requires domain workflow' USING ERRCODE='42501'; END IF;
 IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'invalid lines' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_lines) l LEFT JOIN ledger.account a ON a.tenant_id=t AND a.account_id=l->>'account' AND a.asset=l->>'asset'
 WHERE a.classification IS NULL OR a.classification NOT IN ('OWN_CASH','OWN_EXPENSE','OWN_PAYABLE'))
 THEN RAISE EXCEPTION 'protected financial classification' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(t||chr(31)||p_key,0));
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 RETURN ledger.post(t,p_key,p_lines,p_reverse);
END $$;
CREATE OR REPLACE FUNCTION compliance.review_assessment(p_session uuid,p_assessment bigint,p_decision text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text; v_reviewer text; v_row compliance.assessment%ROWTYPE; v_existing text; v_prior_reviewer text;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 v_tenant:=identity.authorized_scope(p_session,'COMPLIANCE_REVIEWER',true);
 IF p_decision IS NULL OR p_decision NOT IN ('APPROVE','REJECT') THEN RAISE EXCEPTION 'invalid decision' USING ERRCODE='22023'; END IF;
 SELECT d.subject INTO v_reviewer FROM identity.db_principal d WHERE d.login_name=session_user AND d.tenant_id=v_tenant;
 SELECT a.* INTO v_row FROM compliance.assessment a WHERE a.tenant_id=v_tenant AND a.assessment_id=p_assessment;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown assessment' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('review:'||v_tenant||chr(31)||p_assessment::text,0));
 IF identity.authorized_scope(p_session,'COMPLIANCE_REVIEWER',true) IS DISTINCT FROM v_tenant THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT r.decision,r.reviewer INTO v_existing,v_prior_reviewer FROM compliance.review r WHERE r.tenant_id=v_tenant AND r.assessment_id=p_assessment;
 IF FOUND THEN
  IF v_existing<>p_decision OR v_prior_reviewer<>v_reviewer THEN RAISE EXCEPTION 'review conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 IF p_decision='APPROVE' AND (v_row.verdict<>'CLEAR' OR v_row.observed_at>clock_timestamp() OR v_row.expires_at<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM compliance.assessment a WHERE a.tenant_id=v_tenant AND a.case_ref=v_row.case_ref AND a.assessment_id>p_assessment)) THEN
  RAISE EXCEPTION 'assessment not eligible' USING ERRCODE='23514';
 END IF;
 INSERT INTO compliance.review(tenant_id,assessment_id,reviewer,decision) VALUES(v_tenant,p_assessment,v_reviewer,p_decision);
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION orders.admit_lab_intent(p_session uuid,p_quote text,p_key text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; q orders.lab_quote%ROWTYPE; a compliance.assessment%ROWTYPE; existing orders.lab_intent%ROWTYPE; result bigint;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 t:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
 IF p_key IS NULL OR p_key !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid key' USING ERRCODE='22023'; END IF;
 SELECT * INTO q FROM orders.lab_quote x WHERE x.tenant_id=t AND x.quote_id=p_quote;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown quote' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||q.case_ref,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('lab-intent:'||t||chr(31)||p_key,0));
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO existing FROM orders.lab_intent x WHERE x.tenant_id=t AND x.idempotency_key=p_key;
 IF FOUND THEN
  IF existing.quote_id<>p_quote THEN RAISE EXCEPTION 'conflicting replay' USING ERRCODE='23505'; END IF;
  RETURN existing.intent_id;
 END IF;
 SELECT * INTO a FROM compliance.assessment x WHERE x.tenant_id=t AND x.case_ref=q.case_ref ORDER BY x.assessment_id DESC LIMIT 1;
 IF NOT FOUND OR q.expires_at<=clock_timestamp() OR a.verdict<>'CLEAR' OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp()
 OR a.asset<>q.principal_asset OR a.limit_units<q.principal_units
 OR NOT EXISTS(SELECT 1 FROM compliance.review r WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE')
 OR NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'laboratory admission denied' USING ERRCODE='42501'; END IF;
 INSERT INTO orders.lab_intent(tenant_id,quote_id,assessment_id,idempotency_key) VALUES(t,p_quote,a.assessment_id,p_key) RETURNING intent_id INTO result;
 RETURN result;
END $$;
CREATE OR REPLACE FUNCTION orders.accept_quote(p_session uuid,p_quote text,p_hash text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; who text; prior orders.client_acceptance%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 t:=identity.authorized_scope(p_session,'CLIENT_OPERATOR',true);
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF NOT EXISTS(SELECT 1 FROM orders.quote_terms v JOIN orders.lab_quote q USING(tenant_id,quote_id) WHERE v.tenant_id=t AND v.quote_id=p_quote AND v.terms_hash=p_hash AND q.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'quote denied' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('accept:'||t||chr(31)||p_quote,0));
 IF identity.authorized_scope(p_session,'CLIENT_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM orders.quote_terms v JOIN orders.lab_quote q USING(tenant_id,quote_id) WHERE v.tenant_id=t AND v.quote_id=p_quote AND v.terms_hash=p_hash AND q.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'quote denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM orders.client_acceptance WHERE tenant_id=t AND quote_id=p_quote;
 IF FOUND THEN
  IF prior.initiator<>who OR prior.terms_hash<>p_hash THEN RAISE EXCEPTION 'acceptance conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 INSERT INTO orders.client_acceptance(tenant_id,quote_id,terms_hash,initiator) VALUES(t,p_quote,p_hash,who);
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION orders.approve_quote(p_session uuid,p_quote text,p_hash text,p_key text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; who text; q orders.lab_quote%ROWTYPE; c orders.client_acceptance%ROWTYPE; a compliance.assessment%ROWTYPE; prior orders.approved_order%ROWTYPE; oid bigint;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 t:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true);
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF p_key IS NULL OR p_key !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid key' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM orders.client_acceptance WHERE tenant_id=t AND quote_id=p_quote AND terms_hash=p_hash;
 IF NOT FOUND OR c.initiator=who THEN RAISE EXCEPTION 'separate acceptance required' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM orders.lab_quote WHERE tenant_id=t AND quote_id=p_quote;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||q.case_ref,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('approved:'||t||chr(31)||p_key,0));
 IF identity.authorized_scope(p_session,'CLIENT_APPROVER',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO prior FROM orders.approved_order WHERE tenant_id=t AND idempotency_key=p_key;
 IF FOUND THEN
  IF prior.quote_id<>p_quote OR prior.approver<>who THEN RAISE EXCEPTION 'approval conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.order_id;
 END IF;
 SELECT * INTO a FROM compliance.assessment x WHERE x.tenant_id=t AND x.case_ref=q.case_ref ORDER BY x.assessment_id DESC LIMIT 1;
 IF NOT FOUND OR q.expires_at<=clock_timestamp() OR a.verdict<>'CLEAR' OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp()
 OR a.asset<>q.principal_asset OR a.limit_units<q.principal_units
 OR NOT EXISTS(SELECT 1 FROM identity.membership m WHERE m.tenant_id=t AND m.subject=c.initiator AND m.active AND m.role='CLIENT_OPERATOR')
 OR NOT EXISTS(SELECT 1 FROM compliance.review r WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE')
 OR NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'approval denied' USING ERRCODE='42501'; END IF;
 INSERT INTO orders.approved_order(tenant_id,quote_id,assessment_id,approver,idempotency_key,state) VALUES(t,p_quote,a.assessment_id,who,p_key,'AWAITING_WALLET_AND_FUNDING') RETURNING order_id INTO oid;
 INSERT INTO orders.order_outbox(tenant_id,order_id,event_type) VALUES(t,oid,'order.client_approved.v1');
 RETURN oid;
END $$;
CREATE OR REPLACE FUNCTION settlement.record_wallet_proof(p_order bigint,p_wallet text,p_nonce text,p_hash text,p_signature bytea,p_exp bigint) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('WALLET'); q orders.quote_terms%ROWTYPE; prev settlement.wallet_proof%ROWTYPE; now_epoch bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT v.* INTO q FROM orders.approved_order o JOIN orders.quote_terms v USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND OR q.wallet_ref IS DISTINCT FROM p_wallet OR q.terms_hash IS DISTINCT FROM p_hash THEN RAISE EXCEPTION 'wallet context denied' USING ERRCODE='42501'; END IF;
 -- Wallet-wide lock also serializes revocations against proof creation and simulated submission.
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
 IF settlement.scope('WALLET') IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 now_epoch:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF NOT EXISTS(SELECT 1 FROM orders.lab_quote l WHERE l.tenant_id=t AND l.quote_id=q.quote_id AND l.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'expired wallet context' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM settlement.wallet w WHERE w.tenant_id=t AND w.wallet_ref=p_wallet AND w.asset=q.delivery_asset) OR EXISTS(SELECT 1 FROM settlement.wallet_revocation r WHERE r.tenant_id=t AND r.wallet_ref=p_wallet)
 OR p_exp IS NULL OR p_exp<=now_epoch OR p_exp>now_epoch+300 THEN RAISE EXCEPTION 'wallet denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO prev FROM settlement.wallet_proof WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN
  IF prev.nonce IS DISTINCT FROM p_nonce OR prev.signature IS DISTINCT FROM p_signature OR prev.expires_at IS DISTINCT FROM to_timestamp(p_exp) THEN RAISE EXCEPTION 'proof conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 INSERT INTO settlement.wallet_proof(tenant_id,order_id,wallet_ref,nonce,terms_hash,signature,expires_at) VALUES(t,p_order,p_wallet,p_nonce,p_hash,p_signature,to_timestamp(p_exp));
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.revoke_wallet(p_wallet text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('WALLET');
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
 IF settlement.scope('WALLET') IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.wallet_revocation(tenant_id,wallet_ref) VALUES(t,p_wallet) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
CREATE OR REPLACE FUNCTION settlement.bind_funding(p_order bigint,p_reference text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('BANK'); prev text;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 IF settlement.scope('BANK') IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT reference INTO prev FROM settlement.funding WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN IF prev IS DISTINCT FROM p_reference THEN RAISE EXCEPTION 'reference conflict' USING ERRCODE='23505'; END IF; RETURN false; END IF;
 INSERT INTO settlement.funding VALUES(t,p_order,p_reference);
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.record_bank(p_reference text,p_event text,p_sequence bigint,p_status text,p_asset text,p_units text,p_epoch bigint,p_tag bytea) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('BANK'); oid bigint; q orders.lab_quote%ROWTYPE; prev settlement.bank_event%ROWTYPE; latest settlement.bank_event%ROWTYPE; epoch bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
 SELECT f.order_id INTO oid FROM settlement.funding f WHERE f.tenant_id=t AND f.reference=p_reference;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown funding' USING ERRCODE='42501'; END IF;
 PERFORM settlement.lock_order(t,oid);
 IF settlement.scope('BANK') IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 epoch:=floor(extract(epoch FROM clock_timestamp()))::bigint;
 SELECT b.* INTO q FROM orders.approved_order o JOIN orders.lab_quote b USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=oid;
 IF p_units IS NULL OR p_units !~ '^[1-9][0-9]{0,19}$' OR p_asset IS DISTINCT FROM q.principal_asset OR p_units::numeric<>q.principal_units THEN RAISE EXCEPTION 'funding mismatch' USING ERRCODE='23514'; END IF;
 SELECT * INTO prev FROM settlement.bank_event WHERE tenant_id=t AND event_id=p_event;
 IF FOUND THEN
  IF (prev.reference,prev.sequence,prev.status,prev.asset,prev.units,prev.observed_at,prev.tag) IS DISTINCT FROM (p_reference,p_sequence,p_status,p_asset,p_units::numeric,to_timestamp(p_epoch),p_tag) THEN RAISE EXCEPTION 'event conflict' USING ERRCODE='23505'; END IF; RETURN false;
 END IF;
 IF p_epoch IS NULL OR p_epoch>epoch OR p_epoch<epoch-300 THEN RAISE EXCEPTION 'stale observation' USING ERRCODE='22023'; END IF;
 SELECT * INTO latest FROM settlement.bank_event WHERE tenant_id=t AND reference=p_reference ORDER BY sequence DESC LIMIT 1;
 IF NOT FOUND THEN
  IF p_sequence IS DISTINCT FROM 1::bigint OR p_status IS DISTINCT FROM 'PENDING' THEN RAISE EXCEPTION 'invalid initial state' USING ERRCODE='23514'; END IF;
 ELSE
  IF p_sequence IS DISTINCT FROM latest.sequence+1 OR to_timestamp(p_epoch)<latest.observed_at OR p_status IS NULL OR NOT ((latest.status='PENDING' AND p_status IN ('CONFIRMED','FAILED')) OR (latest.status='CONFIRMED' AND p_status='REVERSED')) THEN RAISE EXCEPTION 'invalid bank transition' USING ERRCODE='23514'; END IF;
 END IF;
 INSERT INTO settlement.bank_event VALUES(t,p_reference,p_event,p_sequence,p_status,p_asset,p_units::numeric,to_timestamp(p_epoch),p_tag);
 IF p_status='REVERSED' THEN INSERT INTO settlement.exception_event(tenant_id,order_id,kind) VALUES(t,oid,'BANK_REVERSED') ON CONFLICT DO NOTHING; END IF;
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.submit_simulation(p_session uuid,p_order bigint,p_attempt text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); q orders.lab_quote%ROWTYPE; terms orders.quote_terms%ROWTYPE; a compliance.assessment%ROWTYPE; bank settlement.bank_event%ROWTYPE;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT b.* INTO q FROM orders.approved_order o JOIN orders.lab_quote b USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown order' USING ERRCODE='42501'; END IF;
 SELECT * INTO terms FROM orders.quote_terms WHERE tenant_id=t AND quote_id=q.quote_id;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||q.case_ref,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||terms.wallet_ref,0));
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM settlement.attempt WHERE tenant_id=t AND order_id=p_order) THEN RAISE EXCEPTION 'attempt already recorded; reconcile, never retry' USING ERRCODE='23505'; END IF;
 IF NOT EXISTS(SELECT 1 FROM orders.approved_order o JOIN orders.client_acceptance c USING(tenant_id,quote_id)
 JOIN identity.membership m ON m.tenant_id=c.tenant_id AND m.subject=c.initiator
 JOIN identity.membership ap ON ap.tenant_id=o.tenant_id AND ap.subject=o.approver
 WHERE o.tenant_id=t AND o.order_id=p_order AND m.active AND m.role='CLIENT_OPERATOR' AND ap.active AND ap.role='CLIENT_APPROVER' AND c.initiator<>o.approver)
 THEN RAISE EXCEPTION 'client authorization no longer active' USING ERRCODE='42501'; END IF;
 IF q.expires_at<=clock_timestamp() OR NOT EXISTS(SELECT 1 FROM settlement.wallet_proof w WHERE w.tenant_id=t AND w.order_id=p_order AND w.terms_hash=terms.terms_hash AND w.expires_at>clock_timestamp())
 OR EXISTS(SELECT 1 FROM settlement.wallet_revocation WHERE tenant_id=t AND wallet_ref=terms.wallet_ref)
 OR EXISTS(SELECT 1 FROM settlement.exception_event WHERE tenant_id=t AND order_id=p_order) THEN RAISE EXCEPTION 'wallet/quote denied' USING ERRCODE='42501'; END IF;
 SELECT e.* INTO bank FROM settlement.funding f JOIN settlement.bank_event e USING(tenant_id,reference) WHERE f.tenant_id=t AND f.order_id=p_order ORDER BY e.sequence DESC LIMIT 1;
 IF NOT FOUND OR bank.status<>'CONFIRMED' OR bank.observed_at<clock_timestamp()-interval '5 minutes' THEN RAISE EXCEPTION 'funding denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM compliance.assessment WHERE tenant_id=t AND case_ref=q.case_ref ORDER BY assessment_id DESC LIMIT 1;
 IF NOT FOUND OR a.verdict<>'CLEAR' OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp() OR a.asset<>q.principal_asset OR a.limit_units<q.principal_units
 OR NOT EXISTS(SELECT 1 FROM compliance.review r WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE')
 OR NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'compliance denied' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.attempt(tenant_id,order_id,attempt_ref,assessment_id,bank_event_id) VALUES(t,p_order,p_attempt,a.assessment_id,bank.event_id);
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.observe_simulation(p_attempt text,p_event text,p_sequence bigint,p_status text,p_asset text,p_units text,p_wallet text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('SIMULATOR'); oid bigint; q orders.quote_terms%ROWTYPE; prev settlement.provider_event%ROWTYPE; latest settlement.provider_event%ROWTYPE;
BEGIN
 SELECT order_id INTO oid FROM settlement.attempt WHERE tenant_id=t AND attempt_ref=p_attempt;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown attempt' USING ERRCODE='42501'; END IF;
 PERFORM settlement.lock_order(t,oid);
 IF settlement.scope('SIMULATOR') IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT v.* INTO q FROM orders.approved_order o JOIN orders.quote_terms v USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=oid;
 IF p_asset IS DISTINCT FROM q.delivery_asset OR p_wallet IS DISTINCT FROM q.wallet_ref OR p_units IS NULL OR p_units !~ '^[1-9][0-9]{0,19}$' OR p_units::numeric<>q.delivery_units THEN RAISE EXCEPTION 'delivery mismatch' USING ERRCODE='23514'; END IF;
 SELECT * INTO prev FROM settlement.provider_event WHERE tenant_id=t AND event_id=p_event;
 IF FOUND THEN
  IF (prev.attempt_ref,prev.sequence,prev.status,prev.asset,prev.units,prev.wallet_ref) IS DISTINCT FROM (p_attempt,p_sequence,p_status,p_asset,p_units::numeric,p_wallet) THEN RAISE EXCEPTION 'provider conflict' USING ERRCODE='23505'; END IF; RETURN false;
 END IF;
 SELECT * INTO latest FROM settlement.provider_event WHERE tenant_id=t AND attempt_ref=p_attempt ORDER BY sequence DESC LIMIT 1;
 IF NOT FOUND THEN
  IF p_sequence IS DISTINCT FROM 1::bigint OR p_status IS NULL OR p_status NOT IN ('UNKNOWN','FINAL') THEN RAISE EXCEPTION 'invalid result' USING ERRCODE='23514'; END IF;
 ELSE
  IF p_sequence IS DISTINCT FROM latest.sequence+1 OR p_status IS NULL OR NOT ((latest.status='UNKNOWN' AND p_status='FINAL') OR (latest.status='FINAL' AND p_status='REORG')) THEN RAISE EXCEPTION 'invalid result transition' USING ERRCODE='23514'; END IF;
 END IF;
 INSERT INTO settlement.provider_event(tenant_id,attempt_ref,event_id,sequence,status,asset,units,wallet_ref) VALUES(t,p_attempt,p_event,p_sequence,p_status,p_asset,p_units::numeric,p_wallet);
 IF p_status='REORG' THEN INSERT INTO settlement.exception_event(tenant_id,order_id,kind) VALUES(t,oid,'PROVIDER_REORG') ON CONFLICT DO NOTHING; END IF;
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.reconcile_simulation(p_session uuid,p_order bigint) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); q orders.lab_quote%ROWTYPE; terms orders.quote_terms%ROWTYPE; bank settlement.bank_event%ROWTYPE; prov settlement.provider_event%ROWTYPE; jid bigint; old settlement.reconciliation%ROWTYPE; lines jsonb;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM settlement.exception_event WHERE tenant_id=t AND order_id=p_order) THEN RAISE EXCEPTION 'exception requires review' USING ERRCODE='42501'; END IF;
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
CREATE OR REPLACE FUNCTION settlement.cancel_lab(p_session uuid,p_order bigint,p_reason text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true); who text; prev settlement.cancellation%ROWTYPE;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 IF identity.authorized_scope(p_session,'CLIENT_APPROVER',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF NOT EXISTS(SELECT 1 FROM orders.approved_order WHERE tenant_id=t AND order_id=p_order) THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF;
 IF p_reason IS NULL OR p_reason NOT IN ('CLIENT_REQUEST','QUOTE_EXPIRED') THEN RAISE EXCEPTION 'invalid reason' USING ERRCODE='22023'; END IF;
 SELECT * INTO prev FROM settlement.cancellation WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN
  IF prev.actor<>who OR prev.reason<>p_reason THEN RAISE EXCEPTION 'cancellation conflict' USING ERRCODE='23505'; END IF; RETURN false;
 END IF;
 IF p_reason='QUOTE_EXPIRED' AND NOT EXISTS(SELECT 1 FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order AND q.expires_at<=clock_timestamp()) THEN RAISE EXCEPTION 'quote still current' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM settlement.attempt WHERE tenant_id=t AND order_id=p_order)
 OR EXISTS(SELECT 1 FROM settlement.funding f WHERE f.tenant_id=t AND f.order_id=p_order AND NOT EXISTS(
 SELECT 1 FROM settlement.bank_event e WHERE e.tenant_id=t AND e.reference=f.reference AND e.status IN ('FAILED','REVERSED')))
 THEN RAISE EXCEPTION 'funding or attempt requires review' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.cancellation(tenant_id,order_id,actor,reason) VALUES(t,p_order,who,p_reason); RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.review_compensation(p_session uuid,p_order bigint) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'COMPLIANCE_REVIEWER',true); who text; original bigint; prev settlement.compensation_review%ROWTYPE;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 IF identity.authorized_scope(p_session,'COMPLIANCE_REVIEWER',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 SELECT journal_id INTO original FROM settlement.reconciliation WHERE tenant_id=t AND order_id=p_order;
 IF NOT FOUND OR original IS NULL OR (SELECT count(*) FROM settlement.exception_event WHERE tenant_id=t AND order_id=p_order AND kind IN ('BANK_REVERSED','PROVIDER_REORG'))<>2 THEN RAISE EXCEPTION 'both invalidated observations required' USING ERRCODE='42501'; END IF;
 SELECT * INTO prev FROM settlement.compensation_review WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN IF prev.reviewer<>who OR prev.original_journal<>original THEN RAISE EXCEPTION 'review conflict' USING ERRCODE='23505'; END IF; RETURN false; END IF;
 INSERT INTO settlement.compensation_review(tenant_id,order_id,reviewer,original_journal) VALUES(t,p_order,who,original);RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.apply_compensation(p_session uuid,p_order bigint) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); who text; r settlement.compensation_review%ROWTYPE; prev settlement.compensation%ROWTYPE; lines jsonb; jid bigint;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 SELECT * INTO r FROM settlement.compensation_review WHERE tenant_id=t AND order_id=p_order;
 IF NOT FOUND OR r.reviewer=who OR NOT EXISTS(SELECT 1 FROM identity.membership m WHERE m.tenant_id=t AND m.subject=r.reviewer AND m.active AND m.role='COMPLIANCE_REVIEWER') THEN RAISE EXCEPTION 'distinct active review required' USING ERRCODE='42501'; END IF;
 SELECT * INTO prev FROM settlement.compensation WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN IF prev.actor<>who THEN RAISE EXCEPTION 'compensation conflict' USING ERRCODE='23505'; END IF;RETURN prev.journal_id; END IF;
 SELECT jsonb_agg(jsonb_build_object('account',account_id,'asset',asset,'side',CASE side WHEN 'D' THEN 'C' ELSE 'D' END,'units',units::text) ORDER BY line_no) INTO lines FROM ledger.posting WHERE tenant_id=t AND journal_id=r.original_journal;
 IF lines IS NULL THEN RAISE EXCEPTION 'missing postings' USING ERRCODE='23514'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(t||chr(31)||'lab-compensate-'||p_order::text,0));
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 IF r.reviewer=who OR NOT EXISTS(SELECT 1 FROM identity.membership m WHERE m.tenant_id=t AND m.subject=r.reviewer AND m.active AND m.role='COMPLIANCE_REVIEWER') THEN RAISE EXCEPTION 'distinct active review required' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM ledger.journal WHERE tenant_id=t AND (idempotency_key='lab-compensate-'||p_order::text OR reverses_id=r.original_journal)) THEN RAISE EXCEPTION 'unlinked compensation requires review' USING ERRCODE='23505'; END IF;
 jid:=ledger.post(t,'lab-compensate-'||p_order::text,lines,r.original_journal);
 INSERT INTO settlement.compensation(tenant_id,order_id,actor,journal_id) VALUES(t,p_order,who,jid);
 RETURN jid;
END $$;
CREATE OR REPLACE FUNCTION financial_policy.add_tax(p_session uuid,p_version integer,p_from bigint,p_until bigint,p_vat integer,p_local integer,p_debit integer,p_income integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); old financial_policy.tax_scenario%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('tax-policy:'||t,0));
 IF identity.authorized_scope(p_session,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT * INTO old FROM financial_policy.tax_scenario WHERE tenant_id=t AND version=p_version;
 IF FOUND THEN
 IF (old.effective_from,old.effective_until,old.vat_bps,old.local_bps,old.debit_bps,old.income_bps) IS DISTINCT FROM (p_from,p_until,p_vat,p_local,p_debit,p_income) THEN RAISE EXCEPTION 'version conflict' USING ERRCODE='23505'; END IF;
 RETURN false; END IF;
 IF EXISTS(SELECT 1 FROM financial_policy.tax_scenario q WHERE q.tenant_id=t AND p_from<q.effective_until AND q.effective_from<p_until) THEN RAISE EXCEPTION 'overlapping policy' USING ERRCODE='23514'; END IF;
 INSERT INTO financial_policy.tax_scenario(tenant_id,version,effective_from,effective_until,vat_bps,local_bps,debit_bps,income_bps) VALUES(t,p_version,p_from,p_until,p_vat,p_local,p_debit,p_income);
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION ledger.consume_verified(s uuid,n integer) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'FINANCE_OPERATOR',true); x record; processed integer:=0;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 IF n IS NULL OR n NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid batch' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('ledger-consumer:'||t,0));
 IF identity.authorized_scope(s,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 FOR x IN SELECT e.* FROM ledger.outbox e WHERE e.tenant_id=t AND NOT EXISTS(
 SELECT 1 FROM ledger.local_summary z WHERE z.tenant_id=t AND z.event_id=e.event_id) ORDER BY e.event_id LIMIT n LOOP
  INSERT INTO ledger.local_summary SELECT t,x.event_id,p.asset,sum(p.units) FILTER(WHERE p.side='D'),sum(p.units) FILTER(WHERE p.side='C')
   FROM ledger.posting p WHERE p.tenant_id=t AND p.journal_id=x.journal_id GROUP BY p.asset;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal without postings' USING ERRCODE='23514'; END IF;
  PERFORM ledger.record_local_receipt(s,x.event_id);
  processed:=processed+1;
 END LOOP;
 RETURN processed;
END $$;
CREATE OR REPLACE FUNCTION settlement.return_lab(s uuid,oid bigint,step text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text;who text;b settlement.bank_event%ROWTYPE;old_actor text;
BEGIN
 IF step IS NULL OR step NOT IN ('REVIEW','AUTHORIZED','RETURNED_LAB') THEN RAISE EXCEPTION 'invalid stage' USING ERRCODE='22023'; END IF;
 t:=identity.authorized_scope(s,CASE WHEN step='REVIEW' THEN 'COMPLIANCE_REVIEWER' ELSE 'FINANCE_OPERATOR' END,true);
 PERFORM settlement.lock_order(t,oid);
 IF identity.authorized_scope(s,CASE WHEN step='REVIEW' THEN 'COMPLIANCE_REVIEWER' ELSE 'FINANCE_OPERATOR' END,true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT subject INTO STRICT who FROM identity.db_principal WHERE tenant_id=t AND login_name=session_user;
 SELECT actor INTO old_actor FROM settlement.return_event WHERE tenant_id=t AND order_id=oid AND stage=step;
 IF FOUND THEN
  IF who<>old_actor THEN RAISE EXCEPTION 'actor conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 IF EXISTS(SELECT 1 FROM settlement.attempt WHERE tenant_id=t AND order_id=oid)
 OR EXISTS(SELECT 1 FROM settlement.cancellation WHERE tenant_id=t AND order_id=oid)
 THEN RAISE EXCEPTION 'return denied' USING ERRCODE='42501'; END IF;
 SELECT e.* INTO b FROM settlement.funding f JOIN settlement.bank_event e USING(tenant_id,reference)
 WHERE f.tenant_id=t AND f.order_id=oid ORDER BY sequence DESC LIMIT 1;
 IF NOT FOUND OR b.status<>(CASE WHEN step='RETURNED_LAB' THEN 'REVERSED' ELSE 'CONFIRMED' END)
 OR NOT EXISTS(SELECT 1 FROM settlement.effective_statement l WHERE l.tenant_id=t AND l.order_id=oid AND l.kind='BANK'
 AND l.status=b.status AND l.asset=b.asset AND l.units=b.units AND l.reference=b.reference)
 OR (step<>'RETURNED_LAB' AND EXISTS(SELECT 1 FROM settlement.effective_statement WHERE tenant_id=t AND order_id=oid AND status='REVERSED'))
 THEN RAISE EXCEPTION 'bank mismatch' USING ERRCODE='42501'; END IF;
 IF step='AUTHORIZED' AND NOT EXISTS(SELECT 1 FROM settlement.return_event r JOIN identity.membership m ON m.tenant_id=r.tenant_id AND m.subject=r.actor
 WHERE r.tenant_id=t AND r.order_id=oid AND r.stage='REVIEW' AND r.actor<>who AND m.active AND m.role='COMPLIANCE_REVIEWER')
 THEN RAISE EXCEPTION 'review required' USING ERRCODE='42501'; END IF;
 IF step='RETURNED_LAB' AND NOT EXISTS(SELECT 1 FROM settlement.return_event WHERE tenant_id=t AND order_id=oid AND stage='AUTHORIZED')
 THEN RAISE EXCEPTION 'authorization required' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.return_event(tenant_id,order_id,stage,actor,bank_event_id) VALUES(t,oid,step,who,b.event_id);
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION settlement.review_line(s uuid,oid bigint,k text,st text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'COMPLIANCE_REVIEWER',true);who text;
BEGIN
 PERFORM settlement.lock_order(t,oid);
 IF identity.authorized_scope(s,'COMPLIANCE_REVIEWER',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT subject INTO STRICT who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF NOT EXISTS(SELECT 1 FROM settlement.correction c JOIN settlement.feed f ON f.login_name=c.source_name
 WHERE c.tenant_id=t AND c.order_id=oid AND c.kind=k AND c.status=st AND f.active AND f.tenant_id=t AND f.kind=k AND f.login_name<>session_user)
 THEN RAISE EXCEPTION 'correction missing' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.correction_review(tenant_id,order_id,kind,status,reviewer) VALUES(t,oid,k,st,who) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
CREATE OR REPLACE FUNCTION settlement.hold_single_leg(s uuid,oid bigint) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'COMPLIANCE_REVIEWER',true);who text;k text;
BEGIN
 PERFORM settlement.lock_order(t,oid);
 IF identity.authorized_scope(s,'COMPLIANCE_REVIEWER',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 SELECT subject INTO STRICT who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 SELECT min(kind) INTO k FROM settlement.exception_event WHERE tenant_id=t AND order_id=oid HAVING count(*)=1;
 IF k IS NULL OR NOT EXISTS(SELECT 1 FROM settlement.attempt WHERE tenant_id=t AND order_id=oid)
 THEN RAISE EXCEPTION 'single discrepancy required' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.single_leg_review(tenant_id,order_id,kind,reviewer) VALUES(t,oid,k,who) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
-- Restricted definer row locks prevent source deactivation during admission.
GRANT UPDATE(active) ON identity.organization,compliance.source_principal TO dda_executor;
CREATE OR REPLACE FUNCTION compliance.record_synthetic(p_case text,p_checks jsonb,p_asset text,p_units text,p_observed timestamptz,p_expires timestamptz)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; refreshed text; verdict text; doc jsonb; aid bigint; current_time_ timestamptz:=clock_timestamp();
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 SELECT s.tenant_id INTO t FROM compliance.source_principal s JOIN identity.organization o ON o.tenant_id=s.tenant_id
 WHERE s.login_name=session_user AND s.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'source denied' USING ERRCODE='42501'; END IF;
 IF p_case IS NULL OR p_case !~ '^[A-Za-z0-9_-]{1,128}$' OR p_checks IS NULL OR jsonb_typeof(p_checks)<>'object'
 OR p_units IS NULL OR p_units !~ '^[1-9][0-9]{0,19}$' OR p_observed IS NULL OR p_expires IS NULL
 OR p_observed>current_time_ OR p_expires<=p_observed OR p_expires>p_observed+interval '24 hours'
 THEN RAISE EXCEPTION 'invalid source observation' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_checks))<>4 OR NOT (p_checks ?& ARRAY['organization','beneficiaries','sanctions','source_of_funds'])
 OR EXISTS(SELECT 1 FROM jsonb_each(p_checks) e WHERE jsonb_typeof(e.value)<>'string' OR e.value#>>'{}' NOT IN ('CLEAR','ADVERSE','UNKNOWN'))
 THEN RAISE EXCEPTION 'invalid screening fields' USING ERRCODE='22023'; END IF;
 IF p_units::numeric>18446744073709551615 THEN RAISE EXCEPTION 'amount out of range' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||p_case,0));
 SELECT s.tenant_id INTO refreshed FROM compliance.source_principal s JOIN identity.organization o ON o.tenant_id=s.tenant_id
 WHERE s.login_name=session_user AND s.active AND o.active FOR SHARE OF s,o;
 IF refreshed IS DISTINCT FROM t THEN RAISE EXCEPTION 'source denied after wait' USING ERRCODE='42501'; END IF;
 current_time_:=clock_timestamp();
 verdict:=CASE WHEN EXISTS(SELECT 1 FROM jsonb_each_text(p_checks) e WHERE e.value='ADVERSE') THEN 'ADVERSE'
 WHEN p_expires<=current_time_ OR EXISTS(SELECT 1 FROM jsonb_each_text(p_checks) e WHERE e.value='UNKNOWN') THEN 'UNKNOWN' ELSE 'CLEAR' END;

 doc:=jsonb_build_object('schema','DDA_SYNTHETIC_SCREENING_V1','tenant',t,'case',p_case,'checks',p_checks,'asset',p_asset,'limit_units',p_units,
 'observed_epoch',extract(epoch FROM p_observed),'expires_epoch',extract(epoch FROM p_expires));
 INSERT INTO compliance.assessment(tenant_id,case_ref,verdict,evidence_sha256,source,asset,limit_units,observed_at,expires_at)
 VALUES(t,p_case,verdict,encode(sha256(convert_to(doc::text,'UTF8')),'hex'),'SYNTHETIC_V1',p_asset,p_units::numeric,p_observed,p_expires)
 RETURNING assessment_id INTO aid;
 INSERT INTO compliance.source_evidence(tenant_id,assessment_id,document) VALUES(t,aid,doc);
 RETURN aid;
END $$;
COMMIT;
