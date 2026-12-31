BEGIN;
-- D011 native wallet registry. Distinct from historical U03C Ed25519 lab keys.
-- Proof of key control is not chain-state, custody, settlement or fund authorization.
CREATE ROLE dda_portal_native_wallet NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS NOINHERIT;
GRANT USAGE ON SCHEMA portal TO dda_portal_native_wallet;
CREATE TABLE portal.native_wallet (
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 wallet_ref text NOT NULL CHECK(wallet_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 chain_id text NOT NULL CHECK(chain_id IN (
  'eip155:1','eip155:137','eip155:56','eip155:42161','eip155:10','eip155:8453','eip155:43114','eip155:11155111',
  'tron:0x2b6653dc','tron:0x94a9059e','tron:0xcd8690dc',
  'solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp','solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1','solana:4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z')),
 address text NOT NULL CHECK(char_length(address) BETWEEN 26 AND 64),
 case_ref text NOT NULL CHECK(case_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 requested_by text NOT NULL,
 assessment_id bigint NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref),
 FOREIGN KEY(tenant_id,requested_by) REFERENCES identity.membership(tenant_id,subject),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id)
);
CREATE TABLE portal.native_challenge (
 tenant_id text NOT NULL,
 wallet_ref text NOT NULL,
 nonce text PRIMARY KEY CHECK(nonce ~ '^[A-Za-z0-9_-]{43}$'),
 handle_hash bytea NOT NULL REFERENCES identity.web_session(handle_hash),
 purpose text NOT NULL CHECK(purpose IN ('PROOF','RENEWAL','REATTEST')),
 expires_at bigint NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(tenant_id,wallet_ref,nonce),
 FOREIGN KEY(tenant_id,wallet_ref) REFERENCES portal.native_wallet(tenant_id,wallet_ref)
);
CREATE INDEX native_challenge_scope ON portal.native_challenge(tenant_id,wallet_ref,handle_hash,expires_at DESC);
CREATE TABLE portal.native_attestation (
 nonce text PRIMARY KEY REFERENCES portal.native_challenge(nonce),
 tenant_id text NOT NULL,
 wallet_ref text NOT NULL,
 signature bytea NOT NULL CHECK(octet_length(signature) IN (64,65)),
 verified_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(tenant_id,wallet_ref) REFERENCES portal.native_wallet(tenant_id,wallet_ref)
);
CREATE TABLE portal.native_decision (
 tenant_id text NOT NULL,
 wallet_ref text NOT NULL,
 decision text NOT NULL CHECK(decision IN ('APPROVE','REJECT')),
 reviewer text NOT NULL,
 assessment_id bigint,
 decided_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref),
 FOREIGN KEY(tenant_id,wallet_ref) REFERENCES portal.native_wallet(tenant_id,wallet_ref),
 FOREIGN KEY(tenant_id,reviewer) REFERENCES identity.membership(tenant_id,subject),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id),
 CHECK((decision='APPROVE')=(assessment_id IS NOT NULL))
);
CREATE TABLE portal.native_revocation (
 tenant_id text NOT NULL,
 wallet_ref text NOT NULL,
 revoked_by text NOT NULL,
 revoked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref),
 FOREIGN KEY(tenant_id,wallet_ref) REFERENCES portal.native_wallet(tenant_id,wallet_ref),
 FOREIGN KEY(tenant_id,revoked_by) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TABLE portal.native_reattestation (
 tenant_id text NOT NULL,
 wallet_ref text NOT NULL,
 nonce text NOT NULL UNIQUE REFERENCES portal.native_challenge(nonce),
 previous_nonce text NOT NULL REFERENCES portal.native_attestation(nonce),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref,nonce),
 FOREIGN KEY(tenant_id,wallet_ref) REFERENCES portal.native_wallet(tenant_id,wallet_ref)
);
CREATE TABLE portal.native_historical_audit (
 audit_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 tenant_id text NOT NULL,
 source_kind text NOT NULL CHECK(source_kind IN ('U03C_LAB_ED25519','NATIVE_CONTROL')),
 wallet_ref text NOT NULL,
 finding text NOT NULL CHECK(finding IN ('NOT_NATIVE_CHAIN_PROOF','NATIVE_PROOF_RECORDED','REATTESTATION_REQUIRED')),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
DO $$ DECLARE n text; BEGIN
 FOREACH n IN ARRAY ARRAY['native_wallet','native_challenge','native_attestation','native_decision','native_revocation','native_reattestation','native_historical_audit'] LOOP
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON portal.%I FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation()',n);
 END LOOP;
END $$;
GRANT SELECT,INSERT ON portal.native_wallet,portal.native_challenge,portal.native_attestation,portal.native_decision,portal.native_revocation,portal.native_reattestation,portal.native_historical_audit TO dda_executor;

CREATE FUNCTION portal.native_actor(h text,permission text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=identity.web_context(h); who text;
BEGIN
 IF c IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE='28000'; END IF;
 IF permission='READ' THEN
  IF c->>'client' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 ELSIF permission='PROPOSE' THEN
  IF c->>'role' IS DISTINCT FROM 'CLIENT_OPERATOR' OR c->>'mfa' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 ELSIF permission='REVIEW' THEN
  IF c->>'role' IS DISTINCT FROM 'COMPLIANCE_REVIEWER' OR c->>'mfa' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 ELSE RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 SELECT s.subject INTO who FROM identity.web_session w JOIN identity.auth_session s USING(session_id)
 WHERE w.handle_hash=sha256(convert_to(h,'UTF8')) AND s.tenant_id=c->>'tenant';
 IF NOT FOUND THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 RETURN c||jsonb_build_object('subject',who);
END $$;

CREATE FUNCTION portal.native_lock(h text,p_wallet text,permission text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_actor(h,permission); t text:=c->>'tenant'; after_wait jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 IF p_wallet IS NULL OR p_wallet !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid wallet' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('native-wallet:'||t||chr(31)||p_wallet,0));
 after_wait:=portal.native_actor(h,permission);
 IF after_wait->>'tenant' IS DISTINCT FROM t OR after_wait->>'subject' IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 RETURN after_wait;
END $$;

CREATE FUNCTION portal.native_status(t text,p_wallet text) RETURNS text LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT CASE
  WHEN EXISTS(SELECT 1 FROM portal.native_revocation r WHERE r.tenant_id=t AND r.wallet_ref=p_wallet) THEN 'REVOKED'
  WHEN EXISTS(SELECT 1 FROM portal.native_decision d WHERE d.tenant_id=t AND d.wallet_ref=p_wallet AND d.decision='REJECT') THEN 'REJECTED'
  WHEN EXISTS(SELECT 1 FROM portal.native_decision d WHERE d.tenant_id=t AND d.wallet_ref=p_wallet AND d.decision='APPROVE') THEN 'ADMITTED_NATIVE'
  WHEN EXISTS(SELECT 1 FROM portal.native_attestation a WHERE a.tenant_id=t AND a.wallet_ref=p_wallet) THEN 'PENDING_REVIEW'
  ELSE 'PENDING_PROOF' END
$$;

CREATE FUNCTION portal.native_submit(h text,p_wallet text,p_chain text,p_address text,p_case text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_lock(h,p_wallet,'PROPOSE'); t text:=c->>'tenant'; a bigint; r portal.native_wallet%ROWTYPE;
BEGIN
 IF p_chain IS NULL OR p_chain NOT IN (
  'eip155:1','eip155:137','eip155:56','eip155:42161','eip155:10','eip155:8453','eip155:43114','eip155:11155111',
  'tron:0x2b6653dc','tron:0x94a9059e','tron:0xcd8690dc',
  'solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp','solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1','solana:4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z')
 OR p_address IS NULL OR char_length(p_address) NOT BETWEEN 26 AND 64 OR p_case IS NULL OR p_case !~ '^[A-Za-z0-9_-]{1,128}$'
 THEN RAISE EXCEPTION 'invalid native wallet' USING ERRCODE='22023'; END IF;
 a:=portal.registration_kyb(t,p_case);
 SELECT * INTO r FROM portal.native_wallet WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF FOUND THEN
  IF (r.requested_by,r.chain_id,r.address,r.case_ref) IS DISTINCT FROM (c->>'subject',p_chain,p_address,p_case)
  OR EXISTS(SELECT 1 FROM portal.native_decision d WHERE d.tenant_id=t AND d.wallet_ref=p_wallet)
  THEN RAISE EXCEPTION 'native registration conflict' USING ERRCODE='23505'; END IF;
 ELSE
  INSERT INTO portal.native_wallet(tenant_id,wallet_ref,chain_id,address,case_ref,requested_by,assessment_id)
  VALUES(t,p_wallet,p_chain,p_address,p_case,c->>'subject',a);
 END IF;
 RETURN jsonb_build_object('wallet_ref',p_wallet,'chain_id',p_chain,'address',p_address,'status',portal.native_status(t,p_wallet),'mode','LAB_ONLY','real_funds',false);
END $$;

CREATE FUNCTION portal.native_issue(h text,p_wallet text,p_nonce text,p_purpose text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_lock(h,p_wallet,'PROPOSE'); t text:=c->>'tenant'; r portal.native_wallet%ROWTYPE; ch portal.native_challenge%ROWTYPE; hh bytea:=sha256(convert_to(h,'UTF8')); ep bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint; st text;
BEGIN
 IF p_nonce IS NULL OR p_nonce !~ '^[A-Za-z0-9_-]{43}$' OR p_purpose NOT IN ('PROOF','RENEWAL','REATTEST') THEN RAISE EXCEPTION 'invalid challenge' USING ERRCODE='22023'; END IF;
 SELECT * INTO r FROM portal.native_wallet WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF NOT FOUND OR r.requested_by IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'native wallet denied' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM portal.native_revocation WHERE tenant_id=t AND wallet_ref=p_wallet) THEN RAISE EXCEPTION 'revoked' USING ERRCODE='42501'; END IF;
 PERFORM portal.registration_kyb(t,r.case_ref);
 st:=portal.native_status(t,p_wallet);
 IF p_purpose='PROOF' AND st IS DISTINCT FROM 'PENDING_PROOF' THEN RAISE EXCEPTION 'proof not expected' USING ERRCODE='23505'; END IF;
 IF p_purpose IN ('RENEWAL','REATTEST') AND st NOT IN ('PENDING_REVIEW','ADMITTED_NATIVE') THEN RAISE EXCEPTION 'renewal denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO ch FROM portal.native_challenge z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet AND z.handle_hash=hh AND z.purpose=p_purpose AND z.expires_at>ep
  AND NOT EXISTS(SELECT 1 FROM portal.native_attestation a WHERE a.nonce=z.nonce) ORDER BY z.expires_at DESC LIMIT 1;
 IF NOT FOUND THEN
  INSERT INTO portal.native_challenge(tenant_id,wallet_ref,nonce,handle_hash,purpose,expires_at) VALUES(t,p_wallet,p_nonce,hh,p_purpose,ep+180) RETURNING * INTO ch;
 END IF;
 RETURN jsonb_build_object('tenant',t,'wallet_ref',p_wallet,'case_ref',r.case_ref,'chain_id',r.chain_id,'address',r.address,'nonce',ch.nonce,'expires_at',ch.expires_at,'purpose',ch.purpose);
END $$;

CREATE FUNCTION portal.native_verify_context(h text,p_wallet text,p_nonce text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_lock(h,p_wallet,'PROPOSE'); t text:=c->>'tenant'; r portal.native_wallet%ROWTYPE; ch portal.native_challenge%ROWTYPE;
BEGIN
 SELECT * INTO r FROM portal.native_wallet WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF NOT FOUND OR r.requested_by IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'native wallet denied' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM portal.native_revocation WHERE tenant_id=t AND wallet_ref=p_wallet) THEN RAISE EXCEPTION 'revoked' USING ERRCODE='42501'; END IF;
 SELECT * INTO ch FROM portal.native_challenge z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet AND z.nonce=p_nonce AND z.handle_hash=sha256(convert_to(h,'UTF8')) AND z.expires_at>floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF NOT FOUND THEN RAISE EXCEPTION 'challenge denied' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE nonce=p_nonce) THEN RAISE EXCEPTION 'proof replay' USING ERRCODE='23505'; END IF;
 RETURN jsonb_build_object('tenant',t,'wallet_ref',p_wallet,'case_ref',r.case_ref,'chain_id',r.chain_id,'address',r.address,'nonce',ch.nonce,'expires_at',ch.expires_at,'purpose',ch.purpose);
END $$;

CREATE FUNCTION portal.native_attest(h text,p_wallet text,p_nonce text,p_signature bytea) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb:=portal.native_verify_context(h,p_wallet,p_nonce); t text:=ctx->>'tenant'; prev text;
BEGIN
 IF p_signature IS NULL OR octet_length(p_signature) NOT IN (64,65) THEN RAISE EXCEPTION 'invalid signature' USING ERRCODE='22023'; END IF;
 INSERT INTO portal.native_attestation(nonce,tenant_id,wallet_ref,signature) VALUES(p_nonce,t,p_wallet,p_signature);
 IF ctx->>'purpose' IN ('RENEWAL','REATTEST') THEN
  SELECT nonce INTO prev FROM portal.native_attestation WHERE tenant_id=t AND wallet_ref=p_wallet AND nonce<>p_nonce ORDER BY verified_at DESC LIMIT 1;
  IF prev IS NULL THEN RAISE EXCEPTION 'missing prior proof' USING ERRCODE='42501'; END IF;
  INSERT INTO portal.native_reattestation(tenant_id,wallet_ref,nonce,previous_nonce) VALUES(t,p_wallet,p_nonce,prev);
 END IF;
 RETURN jsonb_build_object('wallet_ref',p_wallet,'status',portal.native_status(t,p_wallet),'purpose',ctx->>'purpose','mode','LAB_ONLY','real_funds',false);
END $$;

CREATE FUNCTION portal.native_decide(h text,p_wallet text,p_decision text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_lock(h,p_wallet,'REVIEW'); t text:=c->>'tenant'; r portal.native_wallet%ROWTYPE; d portal.native_decision%ROWTYPE; a bigint;
BEGIN
 IF p_decision IS NULL OR p_decision NOT IN ('APPROVE','REJECT') THEN RAISE EXCEPTION 'invalid decision' USING ERRCODE='22023'; END IF;
 SELECT * INTO r FROM portal.native_wallet WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF NOT FOUND OR r.requested_by=c->>'subject' THEN RAISE EXCEPTION 'review denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO d FROM portal.native_decision WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF FOUND THEN
  IF d.decision<>p_decision OR d.reviewer IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'decision conflict' USING ERRCODE='23505'; END IF;
  RETURN jsonb_build_object('wallet_ref',p_wallet,'status',portal.native_status(t,p_wallet),'mode','LAB_ONLY','real_funds',false);
 END IF;
 IF EXISTS(SELECT 1 FROM portal.native_revocation WHERE tenant_id=t AND wallet_ref=p_wallet) THEN RAISE EXCEPTION 'revoked' USING ERRCODE='42501'; END IF;
 IF p_decision='APPROVE' THEN
  IF NOT EXISTS(SELECT 1 FROM portal.native_attestation z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet)
  OR NOT EXISTS(SELECT 1 FROM identity.membership m WHERE m.tenant_id=t AND m.subject=r.requested_by AND m.active AND m.role='CLIENT_OPERATOR')
  THEN RAISE EXCEPTION 'admission denied' USING ERRCODE='42501'; END IF;
  a:=portal.registration_kyb(t,r.case_ref);
 END IF;
 INSERT INTO portal.native_decision(tenant_id,wallet_ref,decision,reviewer,assessment_id) VALUES(t,p_wallet,p_decision,c->>'subject',a);
 RETURN jsonb_build_object('wallet_ref',p_wallet,'status',portal.native_status(t,p_wallet),'mode','LAB_ONLY','real_funds',false);
END $$;

CREATE FUNCTION portal.native_revoke(h text,p_wallet text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_lock(h,p_wallet,'REVIEW'); t text:=c->>'tenant';
BEGIN
 IF NOT EXISTS(SELECT 1 FROM portal.native_wallet WHERE tenant_id=t AND wallet_ref=p_wallet) THEN RAISE EXCEPTION 'native wallet denied' USING ERRCODE='42501'; END IF;
 INSERT INTO portal.native_revocation(tenant_id,wallet_ref,revoked_by) VALUES(t,p_wallet,c->>'subject') ON CONFLICT DO NOTHING;
 RETURN jsonb_build_object('wallet_ref',p_wallet,'status','REVOKED','mode','LAB_ONLY','real_funds',false);
END $$;

CREATE FUNCTION portal.native_page(h text,p_after text,p_limit integer,p_review boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_actor(h,CASE WHEN p_review THEN 'REVIEW' ELSE 'READ' END); t text:=c->>'tenant'; result jsonb;
BEGIN
 IF p_review IS NULL OR p_after IS NULL OR (p_after<>'' AND p_after !~ '^[A-Za-z0-9_-]{1,128}$') OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'invalid page' USING ERRCODE='22023'; END IF;
 WITH ids AS MATERIALIZED (
  SELECT w.wallet_ref,w.chain_id,w.address,w.case_ref,portal.native_status(t,w.wallet_ref) AS status,
  (NOT p_review AND c->>'role'='CLIENT_OPERATOR' AND c->>'mfa'='true' AND c->>'subject'=w.requested_by AND portal.native_status(t,w.wallet_ref)='PENDING_PROOF') AS can_prove,
  (NOT p_review AND c->>'role'='CLIENT_OPERATOR' AND c->>'mfa'='true' AND c->>'subject'=w.requested_by AND portal.native_status(t,w.wallet_ref) IN ('PENDING_REVIEW','ADMITTED_NATIVE')) AS can_renew,
  (NOT p_review AND c->>'role'='CLIENT_OPERATOR' AND c->>'mfa'='true' AND c->>'subject'=w.requested_by AND portal.native_status(t,w.wallet_ref) IN ('PENDING_REVIEW','ADMITTED_NATIVE')) AS can_reattest,
  (p_review AND c->>'subject'<>w.requested_by AND portal.native_status(t,w.wallet_ref)='PENDING_REVIEW') AS can_review,
  (p_review AND c->>'subject'<>w.requested_by AND portal.native_status(t,w.wallet_ref) NOT IN ('REVOKED','REJECTED')) AS can_revoke
  FROM portal.native_wallet w
  WHERE w.tenant_id=t AND w.wallet_ref COLLATE "C">p_after COLLATE "C" ORDER BY w.wallet_ref COLLATE "C" LIMIT p_limit+1
 ), page AS (SELECT * FROM ids ORDER BY wallet_ref COLLATE "C" LIMIT p_limit)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(page) ORDER BY wallet_ref COLLATE "C"),'[]'::jsonb),'next_after',CASE WHEN (SELECT count(*) FROM ids)>p_limit THEN max(wallet_ref COLLATE "C") ELSE NULL END,'mode','LAB_ONLY','real_funds',false) INTO result FROM page;
 RETURN result;
END $$;

CREATE FUNCTION portal.native_historical_audit(h text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_actor(h,'REVIEW'); t text:=c->>'tenant'; result jsonb;
BEGIN
 INSERT INTO portal.native_historical_audit(tenant_id,source_kind,wallet_ref,finding)
 SELECT t,'U03C_LAB_ED25519',c.wallet_ref,'NOT_NATIVE_CHAIN_PROOF'
 FROM portal.wallet_challenge c JOIN portal.wallet_attestation a USING(nonce)
 WHERE c.tenant_id=t
 AND NOT EXISTS(SELECT 1 FROM portal.native_historical_audit z WHERE z.tenant_id=t AND z.source_kind='U03C_LAB_ED25519' AND z.wallet_ref=c.wallet_ref AND z.finding='NOT_NATIVE_CHAIN_PROOF');
 INSERT INTO portal.native_historical_audit(tenant_id,source_kind,wallet_ref,finding)
 SELECT t,'NATIVE_CONTROL',a.wallet_ref,'NATIVE_PROOF_RECORDED'
 FROM portal.native_attestation a WHERE a.tenant_id=t
 AND NOT EXISTS(SELECT 1 FROM portal.native_historical_audit z WHERE z.tenant_id=t AND z.source_kind='NATIVE_CONTROL' AND z.wallet_ref=a.wallet_ref AND z.finding='NATIVE_PROOF_RECORDED');
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('source_kind',source_kind,'wallet_ref',wallet_ref,'finding',finding) ORDER BY audit_id),'[]'::jsonb),'mode','LAB_ONLY','real_funds',false,'reattestation','Native chain proof cannot be inferred from historical Ed25519 laboratory keys.')
 INTO result FROM portal.native_historical_audit WHERE tenant_id=t;
 RETURN result;
END $$;

DO $$ DECLARE f regprocedure; BEGIN
 FOREACH f IN ARRAY ARRAY[
  'portal.native_actor(text,text)'::regprocedure,'portal.native_lock(text,text,text)'::regprocedure,'portal.native_status(text,text)'::regprocedure,
  'portal.native_submit(text,text,text,text,text)'::regprocedure,'portal.native_issue(text,text,text,text)'::regprocedure,
  'portal.native_verify_context(text,text,text)'::regprocedure,'portal.native_attest(text,text,text,bytea)'::regprocedure,
  'portal.native_decide(text,text,text)'::regprocedure,'portal.native_revoke(text,text)'::regprocedure,
  'portal.native_page(text,text,integer,boolean)'::regprocedure,'portal.native_historical_audit(text)'::regprocedure] LOOP
  EXECUTE format('ALTER FUNCTION %s OWNER TO dda_executor',f);
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',f);
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION portal.native_submit(text,text,text,text,text),portal.native_issue(text,text,text,text),portal.native_verify_context(text,text,text),portal.native_attest(text,text,text,bytea),portal.native_page(text,text,integer,boolean) TO dda_portal_wallet_verifier;
GRANT EXECUTE ON FUNCTION portal.native_page(text,text,integer,boolean),portal.native_decide(text,text,text),portal.native_revoke(text,text),portal.native_historical_audit(text) TO dda_portal_wallet_registration_reviewer;
GRANT USAGE ON SCHEMA portal TO dda_portal_wallet_verifier,dda_portal_wallet_registration_reviewer;
COMMIT;
