BEGIN;
-- Expand-only replacement of native persist/audit functions. Historical 0026 remains unchanged.
-- Revalidate current KYB, session, membership and wallet status immediately before persist.
CREATE UNIQUE INDEX native_historical_audit_finding_once
 ON portal.native_historical_audit(tenant_id,source_kind,wallet_ref,finding);

CREATE FUNCTION portal.native_persist_guard(h text,p_wallet text,p_nonce text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_lock(h,p_wallet,'PROPOSE'); t text:=c->>'tenant'; r portal.native_wallet%ROWTYPE; ch portal.native_challenge%ROWTYPE; after_wait jsonb; st text;
BEGIN
 SELECT * INTO r FROM portal.native_wallet WHERE tenant_id=t AND wallet_ref=p_wallet;
 IF NOT FOUND OR r.requested_by IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'native wallet denied' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||r.case_ref,0));
 after_wait:=portal.native_actor(h,'PROPOSE');
 IF after_wait->>'tenant' IS DISTINCT FROM t OR after_wait->>'subject' IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM portal.native_revocation WHERE tenant_id=t AND wallet_ref=p_wallet) THEN RAISE EXCEPTION 'revoked' USING ERRCODE='42501'; END IF;
 PERFORM portal.registration_kyb(t,r.case_ref);
 SELECT * INTO ch FROM portal.native_challenge z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet AND z.nonce=p_nonce AND z.handle_hash=sha256(convert_to(h,'UTF8')) AND z.expires_at>floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF NOT FOUND THEN RAISE EXCEPTION 'challenge denied' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE nonce=p_nonce) THEN RAISE EXCEPTION 'proof replay' USING ERRCODE='23505'; END IF;
 st:=portal.native_status(t,p_wallet);
 IF ch.purpose='PROOF' AND st IS DISTINCT FROM 'PENDING_PROOF' THEN RAISE EXCEPTION 'proof not expected' USING ERRCODE='23505'; END IF;
 IF ch.purpose IN ('RENEWAL','REATTEST') AND st NOT IN ('PENDING_REVIEW','ADMITTED_NATIVE') THEN RAISE EXCEPTION 'renewal denied' USING ERRCODE='42501'; END IF;
 IF st IN ('REJECTED','REVOKED') THEN RAISE EXCEPTION 'native wallet denied' USING ERRCODE='42501'; END IF;
 RETURN jsonb_build_object('tenant',t,'wallet_ref',p_wallet,'case_ref',r.case_ref,'chain_id',r.chain_id,'address',r.address,'nonce',ch.nonce,'expires_at',ch.expires_at,'purpose',ch.purpose);
END $$;

CREATE OR REPLACE FUNCTION portal.native_verify_context(h text,p_wallet text,p_nonce text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 RETURN portal.native_persist_guard(h,p_wallet,p_nonce);
END $$;

CREATE OR REPLACE FUNCTION portal.native_attest(h text,p_wallet text,p_nonce text,p_signature bytea) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb; t text; prev text;
BEGIN
 IF p_signature IS NULL OR octet_length(p_signature) NOT IN (64,65) THEN RAISE EXCEPTION 'invalid signature' USING ERRCODE='22023'; END IF;
 ctx:=portal.native_persist_guard(h,p_wallet,p_nonce);
 t:=ctx->>'tenant';
 -- Re-evaluate immediately before INSERT so a committed concurrent mutation cannot persist.
 ctx:=portal.native_persist_guard(h,p_wallet,p_nonce);
 INSERT INTO portal.native_attestation(nonce,tenant_id,wallet_ref,signature) VALUES(p_nonce,t,p_wallet,p_signature);
 IF ctx->>'purpose' IN ('RENEWAL','REATTEST') THEN
  SELECT nonce INTO prev FROM portal.native_attestation WHERE tenant_id=t AND wallet_ref=p_wallet AND nonce<>p_nonce ORDER BY verified_at DESC LIMIT 1;
  IF prev IS NULL THEN RAISE EXCEPTION 'missing prior proof' USING ERRCODE='42501'; END IF;
  INSERT INTO portal.native_reattestation(tenant_id,wallet_ref,nonce,previous_nonce) VALUES(t,p_wallet,p_nonce,prev);
 END IF;
 RETURN jsonb_build_object('wallet_ref',p_wallet,'status',portal.native_status(t,p_wallet),'purpose',ctx->>'purpose','mode','LAB_ONLY','real_funds',false);
END $$;

CREATE OR REPLACE FUNCTION portal.native_historical_audit(h text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_actor(h,'REVIEW'); t text:=c->>'tenant'; result jsonb;
BEGIN
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('source_kind',source_kind,'wallet_ref',wallet_ref,'finding',finding) ORDER BY audit_id),'[]'::jsonb),'mode','LAB_ONLY','real_funds',false,'reattestation','Native chain proof cannot be inferred from historical Ed25519 laboratory keys.')
 INTO result FROM portal.native_historical_audit WHERE tenant_id=t;
 RETURN result;
END $$;

CREATE FUNCTION portal.native_historical_audit_record(h text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_actor(h,'REVIEW'); t text:=c->>'tenant'; after_wait jsonb;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('native-historical-audit:'||t,0));
 after_wait:=portal.native_actor(h,'REVIEW');
 IF after_wait->>'tenant' IS DISTINCT FROM t OR after_wait->>'subject' IS DISTINCT FROM c->>'subject' THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 INSERT INTO portal.native_historical_audit(tenant_id,source_kind,wallet_ref,finding)
 SELECT DISTINCT t,'U03C_LAB_ED25519',w.wallet_ref,'NOT_NATIVE_CHAIN_PROOF'
 FROM portal.wallet_challenge w JOIN portal.wallet_attestation a USING(nonce)
 WHERE w.tenant_id=t
 ON CONFLICT (tenant_id,source_kind,wallet_ref,finding) DO NOTHING;
 INSERT INTO portal.native_historical_audit(tenant_id,source_kind,wallet_ref,finding)
 SELECT DISTINCT t,'NATIVE_CONTROL',a.wallet_ref,'NATIVE_PROOF_RECORDED'
 FROM portal.native_attestation a WHERE a.tenant_id=t
 ON CONFLICT (tenant_id,source_kind,wallet_ref,finding) DO NOTHING;
 RETURN portal.native_historical_audit(h);
END $$;

DO $$ DECLARE f regprocedure; BEGIN
 FOREACH f IN ARRAY ARRAY[
  'portal.native_persist_guard(text,text,text)'::regprocedure,
  'portal.native_verify_context(text,text,text)'::regprocedure,
  'portal.native_attest(text,text,text,bytea)'::regprocedure,
  'portal.native_historical_audit(text)'::regprocedure,
  'portal.native_historical_audit_record(text)'::regprocedure] LOOP
  EXECUTE format('ALTER FUNCTION %s OWNER TO dda_executor',f);
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',f);
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION portal.native_verify_context(text,text,text),portal.native_attest(text,text,text,bytea) TO dda_portal_wallet_verifier;
GRANT EXECUTE ON FUNCTION portal.native_historical_audit(text),portal.native_historical_audit_record(text) TO dda_portal_wallet_registration_reviewer;
COMMIT;
