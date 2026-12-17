BEGIN;
CREATE SCHEMA settlement;
REVOKE ALL ON SCHEMA settlement FROM PUBLIC;
CREATE ROLE dda_wallet_verifier NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE dda_bank_observer NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE dda_lab_settler NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE settlement.source (
 login_name name PRIMARY KEY, tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 kind text NOT NULL CHECK(kind IN ('WALLET','BANK','SIMULATOR')),active boolean NOT NULL DEFAULT true
);
CREATE TABLE settlement.wallet (
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id), wallet_ref text NOT NULL CHECK(wallet_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 asset text NOT NULL CHECK(asset IN ('USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON')),
 public_key bytea NOT NULL CHECK(octet_length(public_key)=32 AND public_key<>decode(repeat('00',32),'hex')),
 PRIMARY KEY(tenant_id,wallet_ref)
);
CREATE TABLE settlement.wallet_revocation (
 tenant_id text NOT NULL,wallet_ref text NOT NULL,revoked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref),FOREIGN KEY(tenant_id,wallet_ref) REFERENCES settlement.wallet(tenant_id,wallet_ref)
);
CREATE TABLE settlement.wallet_proof (
 tenant_id text NOT NULL,order_id bigint NOT NULL,wallet_ref text NOT NULL,nonce text NOT NULL CHECK(nonce ~ '^[A-Za-z0-9_-]{1,128}$'),
 terms_hash text NOT NULL CHECK(terms_hash ~ '^[0-9a-f]{64}$'),signature bytea NOT NULL CHECK(octet_length(signature)=64),
 expires_at timestamptz NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,order_id),UNIQUE(tenant_id,nonce),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id),
 FOREIGN KEY(tenant_id,wallet_ref) REFERENCES settlement.wallet(tenant_id,wallet_ref)
);
CREATE TABLE settlement.funding (
 tenant_id text NOT NULL,order_id bigint NOT NULL,reference text NOT NULL UNIQUE CHECK(reference ~ '^[A-Za-z0-9_-]{1,128}$'),
 PRIMARY KEY(tenant_id,order_id), UNIQUE(tenant_id,reference),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id)
);
CREATE TABLE settlement.bank_event (
 tenant_id text NOT NULL,reference text NOT NULL,event_id text NOT NULL CHECK(event_id ~ '^[A-Za-z0-9_-]{1,128}$'),
 sequence bigint NOT NULL CHECK(sequence>0),status text NOT NULL CHECK(status IN ('PENDING','CONFIRMED','FAILED','REVERSED')),
 asset text NOT NULL CHECK(asset IN ('USD','COP')),units numeric NOT NULL CHECK(units>0 AND units<=18446744073709551615 AND units=trunc(units)),
 observed_at timestamptz NOT NULL, tag bytea NOT NULL CHECK(octet_length(tag)=32),
 PRIMARY KEY(tenant_id,event_id),UNIQUE(tenant_id,reference,sequence),
 FOREIGN KEY(tenant_id,reference) REFERENCES settlement.funding(tenant_id,reference)
);
CREATE TABLE settlement.attempt (
 tenant_id text NOT NULL,order_id bigint NOT NULL,attempt_ref text NOT NULL UNIQUE CHECK(attempt_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),assessment_id bigint NOT NULL,bank_event_id text NOT NULL,
 PRIMARY KEY(tenant_id,order_id),UNIQUE(tenant_id,attempt_ref),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id),
 FOREIGN KEY(tenant_id,bank_event_id) REFERENCES settlement.bank_event(tenant_id,event_id)
);
CREATE TABLE settlement.provider_event (
 tenant_id text NOT NULL,attempt_ref text NOT NULL,event_id text NOT NULL CHECK(event_id ~ '^[A-Za-z0-9_-]{1,128}$'),
 sequence bigint NOT NULL CHECK(sequence>0),status text NOT NULL CHECK(status IN ('UNKNOWN','FINAL','REORG')),
 asset text NOT NULL,units numeric NOT NULL CHECK(units>0 AND units<=18446744073709551615 AND units=trunc(units)),
 wallet_ref text NOT NULL,observed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,event_id),UNIQUE(tenant_id,attempt_ref,sequence),
 FOREIGN KEY(tenant_id,attempt_ref) REFERENCES settlement.attempt(tenant_id,attempt_ref)
);
CREATE TABLE settlement.reconciliation (
 tenant_id text NOT NULL,order_id bigint NOT NULL,bank_event_id text NOT NULL,provider_event_id text NOT NULL,journal_id bigint,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,order_id),UNIQUE(tenant_id,journal_id),
 FOREIGN KEY(tenant_id,order_id) REFERENCES settlement.attempt(tenant_id,order_id),
 FOREIGN KEY(tenant_id,bank_event_id) REFERENCES settlement.bank_event(tenant_id,event_id),
 FOREIGN KEY(tenant_id,provider_event_id) REFERENCES settlement.provider_event(tenant_id,event_id),
 FOREIGN KEY(tenant_id,journal_id) REFERENCES ledger.journal(tenant_id,journal_id)
);
CREATE TABLE settlement.exception_event (
 tenant_id text NOT NULL,order_id bigint NOT NULL,kind text NOT NULL CHECK(kind IN ('BANK_REVERSED','PROVIDER_REORG')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant_id,order_id,kind),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id)
);
DO $$ DECLARE n text; BEGIN
 FOREACH n IN ARRAY ARRAY['wallet','wallet_revocation','wallet_proof','funding','bank_event','attempt','provider_event','reconciliation','exception_event'] LOOP
 EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.%I FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation()',n);
 END LOOP;
END $$;
GRANT USAGE ON SCHEMA settlement TO dda_executor;
GRANT SELECT ON ALL TABLES IN SCHEMA settlement TO dda_executor;
GRANT INSERT ON settlement.wallet_proof,settlement.funding,settlement.bank_event,settlement.attempt,settlement.provider_event,settlement.reconciliation,settlement.exception_event,settlement.wallet_revocation TO dda_executor;
CREATE FUNCTION settlement.scope(p_kind text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text;
BEGIN
 SELECT s.tenant_id INTO t FROM settlement.source s JOIN identity.organization o USING(tenant_id) WHERE s.login_name=session_user AND s.kind=p_kind AND s.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'source denied' USING ERRCODE='42501'; END IF;
 RETURN t;
END $$;
ALTER FUNCTION settlement.scope(text) OWNER TO dda_executor;
CREATE FUNCTION settlement.lock_order(p_tenant text,p_order bigint) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('settlement-order:'||p_tenant||chr(31)||p_order::text,0));
END $$;
ALTER FUNCTION settlement.lock_order(text,bigint) OWNER TO dda_executor;
CREATE FUNCTION settlement.wallet_context(p_order bigint) RETURNS TABLE(tenant text,quote text,wallet text,asset text,units text,terms_hash text,public_key bytea) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('WALLET');
BEGIN
 RETURN QUERY SELECT o.tenant_id,o.quote_id,q.wallet_ref,q.delivery_asset,q.delivery_units::text,q.terms_hash,w.public_key
 FROM orders.approved_order o JOIN orders.quote_terms q USING(tenant_id,quote_id) JOIN settlement.wallet w ON w.tenant_id=o.tenant_id AND w.wallet_ref=q.wallet_ref AND w.asset=q.delivery_asset
 WHERE o.tenant_id=t AND o.order_id=p_order AND NOT EXISTS(SELECT 1 FROM settlement.wallet_revocation r WHERE r.tenant_id=t AND r.wallet_ref=w.wallet_ref);
END $$;
ALTER FUNCTION settlement.wallet_context(bigint) OWNER TO dda_executor;
-- Only the dedicated verifier login may attest a signature; it is a trusted laboratory boundary.
CREATE FUNCTION settlement.record_wallet_proof(p_order bigint,p_wallet text,p_nonce text,p_hash text,p_signature bytea,p_exp bigint) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('WALLET'); q orders.quote_terms%ROWTYPE; prev settlement.wallet_proof%ROWTYPE; now_epoch bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT v.* INTO q FROM orders.approved_order o JOIN orders.quote_terms v USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND OR q.wallet_ref IS DISTINCT FROM p_wallet OR q.terms_hash IS DISTINCT FROM p_hash THEN RAISE EXCEPTION 'wallet context denied' USING ERRCODE='42501'; END IF;
 -- Wallet-wide lock also serializes revocations against proof creation and simulated submission.
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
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
ALTER FUNCTION settlement.record_wallet_proof(bigint,text,text,text,bytea,bigint) OWNER TO dda_executor;
CREATE FUNCTION settlement.revoke_wallet(p_wallet text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('WALLET');
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
 INSERT INTO settlement.wallet_revocation(tenant_id,wallet_ref) VALUES(t,p_wallet) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
ALTER FUNCTION settlement.revoke_wallet(text) OWNER TO dda_executor;
CREATE FUNCTION settlement.bind_funding(p_order bigint,p_reference text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('BANK'); prev text;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT reference INTO prev FROM settlement.funding WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN IF prev IS DISTINCT FROM p_reference THEN RAISE EXCEPTION 'reference conflict' USING ERRCODE='23505'; END IF; RETURN false; END IF;
 INSERT INTO settlement.funding VALUES(t,p_order,p_reference);
 RETURN true;
END $$;
ALTER FUNCTION settlement.bind_funding(bigint,text) OWNER TO dda_executor;
CREATE FUNCTION settlement.record_bank(p_reference text,p_event text,p_sequence bigint,p_status text,p_asset text,p_units text,p_epoch bigint,p_tag bytea) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('BANK'); oid bigint; q orders.lab_quote%ROWTYPE; prev settlement.bank_event%ROWTYPE; latest settlement.bank_event%ROWTYPE; epoch bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
 SELECT f.order_id INTO oid FROM settlement.funding f WHERE f.tenant_id=t AND f.reference=p_reference;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown funding' USING ERRCODE='42501'; END IF;
 PERFORM settlement.lock_order(t,oid);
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
ALTER FUNCTION settlement.record_bank(text,text,bigint,text,text,text,bigint,bytea) OWNER TO dda_executor;
CREATE FUNCTION settlement.submit_simulation(p_session uuid,p_order bigint,p_attempt text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); q orders.lab_quote%ROWTYPE; terms orders.quote_terms%ROWTYPE; a compliance.assessment%ROWTYPE; bank settlement.bank_event%ROWTYPE;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT b.* INTO q FROM orders.approved_order o JOIN orders.lab_quote b USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown order' USING ERRCODE='42501'; END IF;
 SELECT * INTO terms FROM orders.quote_terms WHERE tenant_id=t AND quote_id=q.quote_id;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||q.case_ref,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||terms.wallet_ref,0));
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
ALTER FUNCTION settlement.submit_simulation(uuid,bigint,text) OWNER TO dda_executor;
CREATE FUNCTION settlement.observe_simulation(p_attempt text,p_event text,p_sequence bigint,p_status text,p_asset text,p_units text,p_wallet text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('SIMULATOR'); oid bigint; q orders.quote_terms%ROWTYPE; prev settlement.provider_event%ROWTYPE; latest settlement.provider_event%ROWTYPE;
BEGIN
 SELECT order_id INTO oid FROM settlement.attempt WHERE tenant_id=t AND attempt_ref=p_attempt;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown attempt' USING ERRCODE='42501'; END IF;
 PERFORM settlement.lock_order(t,oid);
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
ALTER FUNCTION settlement.observe_simulation(text,text,bigint,text,text,text,text) OWNER TO dda_executor;
CREATE FUNCTION settlement.reconcile_simulation(p_session uuid,p_order bigint) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); q orders.lab_quote%ROWTYPE; terms orders.quote_terms%ROWTYPE; bank settlement.bank_event%ROWTYPE; prov settlement.provider_event%ROWTYPE; jid bigint; old settlement.reconciliation%ROWTYPE; lines jsonb;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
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
 IF EXISTS(SELECT 1 FROM ledger.journal j WHERE j.tenant_id=t AND j.idempotency_key='lab-reconcile-'||p_order::text) THEN RAISE EXCEPTION 'unlinked journal; review required' USING ERRCODE='23505'; END IF;
 jid:=ledger.post(t,'lab-reconcile-'||p_order::text,lines);
 INSERT INTO settlement.reconciliation(tenant_id,order_id,bank_event_id,provider_event_id,journal_id) VALUES(t,p_order,bank.event_id,prov.event_id,jid);
 RETURN jid;
END $$;
ALTER FUNCTION settlement.reconcile_simulation(uuid,bigint) OWNER TO dda_executor;
CREATE FUNCTION settlement.bank_tenant(p_reference text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('BANK');
BEGIN IF NOT EXISTS(SELECT 1 FROM settlement.funding f WHERE f.tenant_id=t AND f.reference=p_reference) THEN RAISE EXCEPTION 'unknown funding' USING ERRCODE='42501'; END IF; RETURN t; END $$;
ALTER FUNCTION settlement.bank_tenant(text) OWNER TO dda_executor;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA settlement FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA settlement FROM PUBLIC;
GRANT USAGE ON SCHEMA settlement TO dda_wallet_verifier,dda_bank_observer,dda_lab_settler,dda_finance_runtime;
GRANT EXECUTE ON FUNCTION settlement.wallet_context(bigint),settlement.record_wallet_proof(bigint,text,text,text,bytea,bigint),settlement.revoke_wallet(text) TO dda_wallet_verifier;
GRANT EXECUTE ON FUNCTION settlement.bank_tenant(text),settlement.bind_funding(bigint,text),settlement.record_bank(text,text,bigint,text,text,text,bigint,bytea) TO dda_bank_observer;
GRANT EXECUTE ON FUNCTION settlement.observe_simulation(text,text,bigint,text,text,text,text) TO dda_lab_settler;
GRANT EXECUTE ON FUNCTION settlement.submit_simulation(uuid,bigint,text),settlement.reconcile_simulation(uuid,bigint) TO dda_finance_runtime;
COMMIT;
