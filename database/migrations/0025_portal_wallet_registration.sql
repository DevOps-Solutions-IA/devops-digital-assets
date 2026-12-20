BEGIN;
-- Laboratory registration workflow. Only independent compliance reviewer may
-- admit a cryptographically proven, KYB-eligible synthetic key to F01 allowlist.
CREATE ROLE dda_portal_wallet_registration_reviewer NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS NOINHERIT;
GRANT USAGE ON SCHEMA portal TO dda_portal_wallet_registration_reviewer;
CREATE TABLE portal.wallet_registration (
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 wallet_ref text NOT NULL CHECK(wallet_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 asset text NOT NULL CHECK(asset IN ('USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON')),
 public_key bytea NOT NULL CHECK(octet_length(public_key)=32 AND public_key<>decode(repeat('00',32),'hex')),
 case_ref text NOT NULL CHECK(case_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 requested_by text NOT NULL, assessment_id bigint NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref),FOREIGN KEY(tenant_id,requested_by) REFERENCES identity.membership(tenant_id,subject),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id)
);
CREATE TABLE portal.wallet_registration_challenge (
 tenant_id text NOT NULL,wallet_ref text NOT NULL,nonce text PRIMARY KEY CHECK(nonce ~ '^[A-Za-z0-9_-]{43}$'),
 handle_hash bytea NOT NULL REFERENCES identity.web_session(handle_hash),
 expires_at bigint NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(tenant_id,wallet_ref,nonce),FOREIGN KEY(tenant_id,wallet_ref) REFERENCES portal.wallet_registration(tenant_id,wallet_ref)
);
CREATE INDEX wallet_registration_challenge_scope ON portal.wallet_registration_challenge(tenant_id,wallet_ref,handle_hash,expires_at DESC);
CREATE TABLE portal.wallet_registration_proof (
 tenant_id text NOT NULL,wallet_ref text NOT NULL,nonce text NOT NULL UNIQUE,
 signature bytea NOT NULL CHECK(octet_length(signature)=64),verified_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref),FOREIGN KEY(tenant_id,wallet_ref,nonce) REFERENCES portal.wallet_registration_challenge(tenant_id,wallet_ref,nonce)
);
CREATE TABLE portal.wallet_registration_decision (
 tenant_id text NOT NULL,wallet_ref text NOT NULL,decision text NOT NULL CHECK(decision IN ('APPROVE','REJECT')),
 reviewer text NOT NULL, assessment_id bigint,decided_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,wallet_ref),FOREIGN KEY(tenant_id,wallet_ref) REFERENCES portal.wallet_registration(tenant_id,wallet_ref),
 FOREIGN KEY(tenant_id,reviewer) REFERENCES identity.membership(tenant_id,subject),FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id),
 CHECK((decision='APPROVE')=(assessment_id IS NOT NULL))
);
DO $$ DECLARE n text; BEGIN
 FOREACH n IN ARRAY ARRAY['wallet_registration','wallet_registration_challenge','wallet_registration_proof','wallet_registration_decision'] LOOP
 EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON portal.%I FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation()',n);
 END LOOP;
END $$;
GRANT SELECT,INSERT ON portal.wallet_registration,portal.wallet_registration_challenge,portal.wallet_registration_proof,portal.wallet_registration_decision TO dda_executor;
-- Only the NOLOGIN executor can insert via the scoped definer function below.
GRANT INSERT ON settlement.wallet TO dda_executor;

CREATE FUNCTION portal.registration_actor(h text,permission text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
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
CREATE FUNCTION portal.registration_kyb(t text,p_case text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a compliance.assessment%ROWTYPE;
BEGIN
 SELECT * INTO a FROM compliance.assessment WHERE tenant_id=t AND case_ref=p_case ORDER BY assessment_id DESC LIMIT 1;
 IF NOT FOUND OR a.verdict<>'CLEAR' OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp() OR a.asset NOT IN ('USD','COP') OR
 NOT EXISTS(SELECT 1 FROM compliance.review r JOIN identity.membership m ON m.tenant_id=r.tenant_id AND m.subject=r.reviewer WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE' AND m.active AND m.role='COMPLIANCE_REVIEWER') OR
 NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'compliance denied' USING ERRCODE='42501'; END IF;
 RETURN a.assessment_id;
END $$;
CREATE FUNCTION portal.registration_lock(h text,p_wallet text,p_case text,permission text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.registration_actor(h,permission); t text:=c->>'tenant'; after_wait jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 IF p_wallet IS NULL OR p_wallet !~ '^[A-Za-z0-9_-]{1,128}$' OR p_case IS NULL OR p_case !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid registration' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||p_case,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
 after_wait:=portal.registration_actor(h,permission);
 IF after_wait->>'tenant' IS DISTINCT FROM t OR after_wait->>'subject' IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 RETURN after_wait;
END $$;
CREATE FUNCTION portal.registration_submit(h text,p_wallet text,p_asset text,p_key bytea,p_case text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.registration_lock(h,p_wallet,p_case,'PROPOSE'); t text:=c->>'tenant'; a bigint; r portal.wallet_registration%ROWTYPE;
BEGIN
 IF p_asset IS NULL OR p_asset NOT IN ('USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON') OR p_key IS NULL OR octet_length(p_key)<>32 OR p_key=decode(repeat('00',32),'hex') THEN RAISE EXCEPTION 'invalid key or network' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM settlement.wallet w WHERE w.tenant_id=t AND w.wallet_ref=p_wallet) THEN RAISE EXCEPTION 'wallet already exists' USING ERRCODE='23505'; END IF;
 a:=portal.registration_kyb(t,p_case);
 SELECT * INTO r FROM portal.wallet_registration WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF FOUND THEN
  IF (r.requested_by,r.asset,r.public_key,r.case_ref) IS DISTINCT FROM (c->>'subject',p_asset,p_key,p_case) OR EXISTS(SELECT 1 FROM portal.wallet_registration_decision d WHERE d.tenant_id=t AND d.wallet_ref=p_wallet) THEN RAISE EXCEPTION 'registration conflict' USING ERRCODE='23505'; END IF;
 ELSE
 INSERT INTO portal.wallet_registration(tenant_id,wallet_ref,asset,public_key,case_ref,requested_by,assessment_id) VALUES(t,p_wallet,p_asset,p_key,p_case,c->>'subject',a);
 END IF;
 RETURN jsonb_build_object('wallet_ref',p_wallet,'status',CASE WHEN EXISTS(SELECT 1 FROM portal.wallet_registration_proof z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet) THEN 'PENDING_REVIEW' ELSE 'PENDING_PROOF' END,'mode','LAB_ONLY');
END $$;
CREATE FUNCTION portal.registration_proof_context_internal(h text,p_wallet text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.registration_actor(h,'PROPOSE'); t text:=c->>'tenant'; r portal.wallet_registration%ROWTYPE;
BEGIN
 SELECT * INTO r FROM portal.wallet_registration WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF NOT FOUND OR r.requested_by IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'registration denied' USING ERRCODE='42501'; END IF;
 c:=portal.registration_lock(h,p_wallet,r.case_ref,'PROPOSE');
 IF c->>'subject' IS DISTINCT FROM r.requested_by OR EXISTS(SELECT 1 FROM portal.wallet_registration_decision d WHERE d.tenant_id=t AND d.wallet_ref=p_wallet) OR EXISTS(SELECT 1 FROM settlement.wallet w WHERE w.tenant_id=t AND w.wallet_ref=p_wallet) THEN RAISE EXCEPTION 'registration denied' USING ERRCODE='42501'; END IF;
 PERFORM portal.registration_kyb(t,r.case_ref);
 IF EXISTS(SELECT 1 FROM portal.wallet_registration_proof z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet) THEN RAISE EXCEPTION 'proof already recorded' USING ERRCODE='23505'; END IF;
 RETURN jsonb_build_object('tenant',t,'wallet_ref',p_wallet,'asset',r.asset,'case_ref',r.case_ref,'public_key',encode(r.public_key,'hex'),'fingerprint',encode(sha256(r.public_key),'hex'));
END $$;
CREATE FUNCTION portal.registration_challenge_issue(h text,p_wallet text,p_nonce text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb:=portal.registration_proof_context_internal(h,p_wallet); t text:=ctx->>'tenant'; hh bytea:=sha256(convert_to(h,'UTF8')); ch portal.wallet_registration_challenge%ROWTYPE; ep bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
 SELECT * INTO ch FROM portal.wallet_registration_challenge z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet AND z.handle_hash=hh AND z.expires_at>ep ORDER BY z.expires_at DESC LIMIT 1;
 IF NOT FOUND THEN INSERT INTO portal.wallet_registration_challenge(tenant_id,wallet_ref,nonce,handle_hash,expires_at) VALUES(t,p_wallet,p_nonce,hh,ep+180) RETURNING * INTO ch; END IF;
 RETURN jsonb_build_object('nonce',ch.nonce,'expires_at',ch.expires_at,'message','DDA_LAB_NEW_WALLET_V1:'||t||':'||p_wallet||':'||(ctx->>'asset')||':'||(ctx->>'case_ref')||':'||(ctx->>'fingerprint')||':'||ch.nonce||':'||ch.expires_at::text,'mode','LAB_ONLY');
END $$;
CREATE FUNCTION portal.registration_verify_context(h text,p_wallet text,p_nonce text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb:=portal.registration_proof_context_internal(h,p_wallet); t text:=ctx->>'tenant'; ch portal.wallet_registration_challenge%ROWTYPE;
BEGIN
 SELECT * INTO ch FROM portal.wallet_registration_challenge z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet AND z.nonce=p_nonce AND z.handle_hash=sha256(convert_to(h,'UTF8')) AND z.expires_at>floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF NOT FOUND THEN RAISE EXCEPTION 'challenge denied' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('message','DDA_LAB_NEW_WALLET_V1:'||t||':'||p_wallet||':'||(ctx->>'asset')||':'||(ctx->>'case_ref')||':'||(ctx->>'fingerprint')||':'||ch.nonce||':'||ch.expires_at::text,'public_key',ctx->>'public_key');
END $$;
CREATE FUNCTION portal.registration_attest(h text,p_wallet text,p_nonce text,p_signature bytea) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb:=portal.registration_verify_context(h,p_wallet,p_nonce); t text:=portal.registration_actor(h,'PROPOSE')->>'tenant';
BEGIN
 INSERT INTO portal.wallet_registration_proof VALUES(t,p_wallet,p_nonce,p_signature,clock_timestamp());
 RETURN jsonb_build_object('wallet_ref',p_wallet,'status','PENDING_REVIEW','mode','LAB_ONLY');
END $$;
CREATE FUNCTION portal.registration_decide(h text,p_wallet text,p_decision text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.registration_actor(h,'REVIEW'); t text:=c->>'tenant'; r portal.wallet_registration%ROWTYPE; d portal.wallet_registration_decision%ROWTYPE; a bigint;
BEGIN
 IF p_decision IS NULL OR p_decision NOT IN ('APPROVE','REJECT') THEN RAISE EXCEPTION 'invalid decision' USING ERRCODE='22023'; END IF;
 SELECT * INTO r FROM portal.wallet_registration WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF NOT FOUND OR r.requested_by=c->>'subject' THEN RAISE EXCEPTION 'review denied' USING ERRCODE='42501'; END IF;
 c:=portal.registration_lock(h,p_wallet,r.case_ref,'REVIEW');
 SELECT * INTO d FROM portal.wallet_registration_decision WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF FOUND THEN
  IF d.decision<>p_decision OR d.reviewer IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'decision conflict' USING ERRCODE='23505'; END IF;
  RETURN jsonb_build_object('wallet_ref',p_wallet,'status',CASE WHEN d.decision='APPROVE' THEN 'ADMITTED_LAB' ELSE 'REJECTED' END,'mode','LAB_ONLY');
 END IF;
 IF p_decision='APPROVE' THEN
  IF NOT EXISTS(SELECT 1 FROM portal.wallet_registration_proof z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet)
  OR NOT EXISTS(SELECT 1 FROM identity.membership m WHERE m.tenant_id=t AND m.subject=r.requested_by AND m.active AND m.role='CLIENT_OPERATOR')
  OR EXISTS(SELECT 1 FROM settlement.wallet w WHERE w.tenant_id=t AND w.wallet_ref=p_wallet) THEN RAISE EXCEPTION 'admission denied' USING ERRCODE='42501'; END IF;
  a:=portal.registration_kyb(t,r.case_ref);
  INSERT INTO settlement.wallet(tenant_id,wallet_ref,asset,public_key) VALUES(t,p_wallet,r.asset,r.public_key);
 END IF;
 INSERT INTO portal.wallet_registration_decision(tenant_id,wallet_ref,decision,reviewer,assessment_id) VALUES(t,p_wallet,p_decision,c->>'subject',a);
 RETURN jsonb_build_object('wallet_ref',p_wallet,'status',CASE WHEN p_decision='APPROVE' THEN 'ADMITTED_LAB' ELSE 'REJECTED' END,'mode','LAB_ONLY');
END $$;
CREATE FUNCTION portal.registration_page(h text,p_after text,p_limit integer,p_review boolean) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.registration_actor(h,CASE WHEN p_review THEN 'REVIEW' ELSE 'READ' END); t text:=c->>'tenant'; result jsonb;
BEGIN
 IF p_review IS NULL OR p_after IS NULL OR (p_after<>'' AND p_after !~ '^[A-Za-z0-9_-]{1,128}$') OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'invalid page' USING ERRCODE='22023'; END IF;
 WITH ids AS MATERIALIZED (
 SELECT r.wallet_ref,r.asset,r.case_ref,encode(sha256(r.public_key),'hex') AS fingerprint,
 CASE WHEN d.decision='APPROVE' THEN 'ADMITTED_LAB' WHEN d.decision='REJECT' THEN 'REJECTED' WHEN z.nonce IS NOT NULL THEN 'PENDING_REVIEW' ELSE 'PENDING_PROOF' END AS status,
 (NOT p_review AND c->>'role'='CLIENT_OPERATOR' AND c->>'mfa'='true' AND c->>'subject'=r.requested_by AND d.decision IS NULL AND z.nonce IS NULL) AS can_prove,
 (p_review AND c->>'subject'<>r.requested_by AND d.decision IS NULL) AS can_review
 FROM portal.wallet_registration r LEFT JOIN portal.wallet_registration_proof z USING(tenant_id,wallet_ref) LEFT JOIN portal.wallet_registration_decision d USING(tenant_id,wallet_ref)
 WHERE r.tenant_id=t AND r.wallet_ref COLLATE "C">p_after COLLATE "C" ORDER BY r.wallet_ref COLLATE "C" LIMIT p_limit+1
 ), page AS (SELECT * FROM ids ORDER BY wallet_ref COLLATE "C" LIMIT p_limit)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(page) ORDER BY wallet_ref COLLATE "C"),'[]'::jsonb),'next_after',CASE WHEN (SELECT count(*) FROM ids)>p_limit THEN max(wallet_ref COLLATE "C") ELSE NULL END,'mode','LAB_ONLY') INTO result FROM page;
 RETURN result;
END $$;
-- Show cryptographic registration proof without manufacturing a legacy proof.
CREATE OR REPLACE FUNCTION portal.wallet_page(h text,p_after text,p_limit integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_actor(h,'READ'); result jsonb;
BEGIN
 IF p_after IS NULL OR (p_after<>'' AND p_after !~ '^[A-Za-z0-9_-]{1,128}$') OR p_limit NOT BETWEEN 1 AND 20 OR p_limit IS NULL THEN RAISE EXCEPTION 'invalid page' USING ERRCODE='22023'; END IF;
 WITH ids AS MATERIALIZED (
 SELECT w.wallet_ref,w.asset,CASE WHEN r.wallet_ref IS NOT NULL THEN 'REVOKED'
 WHEN EXISTS(SELECT 1 FROM portal.wallet_challenge c JOIN portal.wallet_attestation a USING(nonce) WHERE c.tenant_id=t AND c.wallet_ref=w.wallet_ref)
 OR EXISTS(SELECT 1 FROM portal.wallet_registration_proof z JOIN portal.wallet_registration_decision d USING(tenant_id,wallet_ref) WHERE z.tenant_id=t AND z.wallet_ref=w.wallet_ref AND d.decision='APPROVE') THEN 'LAB_KEY_VERIFIED' ELSE 'ALLOWLISTED' END AS status
 FROM settlement.wallet w LEFT JOIN settlement.wallet_revocation r USING(tenant_id,wallet_ref)
 WHERE w.tenant_id=t AND w.wallet_ref COLLATE "C">p_after COLLATE "C" ORDER BY w.wallet_ref COLLATE "C" LIMIT p_limit+1
 ), page AS (SELECT * FROM ids ORDER BY wallet_ref COLLATE "C" LIMIT p_limit)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('wallet_ref',wallet_ref,'asset',asset,'status',status) ORDER BY wallet_ref COLLATE "C"),'[]'::jsonb),
 'next_after',CASE WHEN (SELECT count(*) FROM ids)>p_limit THEN max(wallet_ref COLLATE "C") ELSE NULL END,'mode','LAB_ONLY') INTO result FROM page;
 RETURN result;
END $$;
DO $$ DECLARE f regprocedure; BEGIN
 FOREACH f IN ARRAY ARRAY['portal.registration_actor(text,text)'::regprocedure,'portal.registration_kyb(text,text)'::regprocedure,'portal.registration_lock(text,text,text,text)'::regprocedure,'portal.registration_submit(text,text,text,bytea,text)'::regprocedure,'portal.registration_proof_context_internal(text,text)'::regprocedure,'portal.registration_challenge_issue(text,text,text)'::regprocedure,'portal.registration_verify_context(text,text,text)'::regprocedure,'portal.registration_attest(text,text,text,bytea)'::regprocedure,'portal.registration_decide(text,text,text)'::regprocedure,'portal.registration_page(text,text,integer,boolean)'::regprocedure] LOOP
 EXECUTE format('ALTER FUNCTION %s OWNER TO dda_executor',f);
 EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',f);
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION portal.registration_submit(text,text,text,bytea,text),portal.registration_challenge_issue(text,text,text),portal.registration_verify_context(text,text,text),portal.registration_attest(text,text,text,bytea),portal.registration_page(text,text,integer,boolean) TO dda_portal_wallet_verifier;
GRANT EXECUTE ON FUNCTION portal.registration_page(text,text,integer,boolean),portal.registration_decide(text,text,text) TO dda_portal_wallet_registration_reviewer;
COMMIT;
