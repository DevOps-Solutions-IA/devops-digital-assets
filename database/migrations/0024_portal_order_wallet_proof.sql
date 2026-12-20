BEGIN;
-- Share the existing canonical F01 durable proof path, private to dda_executor.
-- No browser role receives raw access or the source-scoped verifier grant.
CREATE FUNCTION settlement.persist_wallet_proof_locked(t text,p_order bigint,p_wallet text,p_nonce text,p_hash text,p_signature bytea,p_exp bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE q orders.quote_terms%ROWTYPE; prev settlement.wallet_proof%ROWTYPE; now_epoch bigint;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT v.* INTO q FROM orders.approved_order o JOIN orders.quote_terms v USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND OR q.wallet_ref IS DISTINCT FROM p_wallet OR q.terms_hash IS DISTINCT FROM p_hash THEN RAISE EXCEPTION 'wallet context denied' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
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
ALTER FUNCTION settlement.persist_wallet_proof_locked(text,bigint,text,text,text,bytea,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.persist_wallet_proof_locked(text,bigint,text,text,text,bytea,bigint) FROM PUBLIC;
CREATE OR REPLACE FUNCTION settlement.record_wallet_proof(p_order bigint,p_wallet text,p_nonce text,p_hash text,p_signature bytea,p_exp bigint) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('WALLET'); q orders.quote_terms%ROWTYPE;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT v.* INTO q FROM orders.approved_order o JOIN orders.quote_terms v USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND OR q.wallet_ref IS DISTINCT FROM p_wallet OR q.terms_hash IS DISTINCT FROM p_hash THEN RAISE EXCEPTION 'wallet context denied' USING ERRCODE='42501'; END IF;
 -- Wallet-wide lock also serializes revocations against proof creation and simulated submission.
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
 IF settlement.scope('WALLET') IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 RETURN settlement.persist_wallet_proof_locked(t,p_order,p_wallet,p_nonce,p_hash,p_signature,p_exp);
END $$;

CREATE TABLE portal.order_wallet_challenge (
 tenant_id text NOT NULL, order_id bigint NOT NULL,
 nonce text PRIMARY KEY CHECK(nonce ~ '^[A-Za-z0-9_-]{43}$'),
 handle_hash bytea NOT NULL REFERENCES identity.web_session(handle_hash),
 expires_at bigint NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id)
);
CREATE INDEX order_wallet_challenge_scope ON portal.order_wallet_challenge(tenant_id,order_id,handle_hash,expires_at DESC);
CREATE TABLE portal.order_wallet_actor (
 tenant_id text NOT NULL, order_id bigint NOT NULL, nonce text NOT NULL UNIQUE,
 PRIMARY KEY(tenant_id,order_id),
 FOREIGN KEY(tenant_id,order_id) REFERENCES settlement.wallet_proof(tenant_id,order_id),
 FOREIGN KEY(nonce) REFERENCES portal.order_wallet_challenge(nonce)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON portal.order_wallet_challenge FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON portal.order_wallet_actor FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON portal.order_wallet_challenge,portal.order_wallet_actor TO dda_executor;

-- Preserve canonical lock order: order -> compliance case -> wallet.
-- The original active client approver, active initiator, latest eligible KYB,
-- revocation and lifecycle state are all revalidated before signing and write.
CREATE FUNCTION portal.order_wallet_context_internal(h text,p_order bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_actor(h,'APPROVE'); q orders.lab_quote%ROWTYPE; v orders.quote_terms%ROWTYPE; o orders.approved_order%ROWTYPE; a compliance.assessment%ROWTYPE; key bytea;
BEGIN
 IF p_order IS NULL OR p_order<=0 THEN RAISE EXCEPTION 'invalid order' USING ERRCODE='22023'; END IF;
 PERFORM settlement.lock_order(t,p_order);
 SELECT * INTO o FROM orders.approved_order WHERE tenant_id=t AND order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM orders.lab_quote WHERE tenant_id=t AND quote_id=o.quote_id;
 SELECT * INTO v FROM orders.quote_terms WHERE tenant_id=t AND quote_id=o.quote_id;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||q.case_ref,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||v.wallet_ref,0));
 IF portal.wallet_actor(h,'APPROVE') IS DISTINCT FROM t OR NOT EXISTS(
 SELECT 1 FROM identity.web_session w JOIN identity.auth_session s USING(session_id)
 JOIN identity.membership ap ON ap.tenant_id=s.tenant_id AND ap.subject=s.subject
 JOIN orders.client_acceptance c ON c.tenant_id=t AND c.quote_id=o.quote_id
 JOIN identity.membership op ON op.tenant_id=c.tenant_id AND op.subject=c.initiator
 WHERE w.handle_hash=sha256(convert_to(h,'UTF8')) AND s.tenant_id=t AND s.subject=o.approver
 AND ap.active AND ap.role='CLIENT_APPROVER' AND op.active AND op.role='CLIENT_OPERATOR' AND c.initiator<>o.approver
 AND c.terms_hash=v.terms_hash)
 OR q.expires_at<=clock_timestamp()
 OR orders.client_projection_internal(t,p_order)->>'status' IS DISTINCT FROM 'AWAITING_WALLET_AND_FUNDING'
 THEN RAISE EXCEPTION 'order authorization denied' USING ERRCODE='42501'; END IF;
 SELECT w.public_key INTO key FROM settlement.wallet w WHERE w.tenant_id=t AND w.wallet_ref=v.wallet_ref AND w.asset=v.delivery_asset
 AND NOT EXISTS(SELECT 1 FROM settlement.wallet_revocation r WHERE r.tenant_id=t AND r.wallet_ref=w.wallet_ref);
 IF key IS NULL THEN RAISE EXCEPTION 'wallet denied' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM compliance.assessment WHERE tenant_id=t AND case_ref=q.case_ref ORDER BY assessment_id DESC LIMIT 1;
 IF NOT FOUND OR a.verdict<>'CLEAR' OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp() OR a.asset<>q.principal_asset OR a.limit_units<q.principal_units OR
 NOT EXISTS(SELECT 1 FROM compliance.review r JOIN identity.membership m ON m.tenant_id=r.tenant_id AND m.subject=r.reviewer WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE' AND m.active AND m.role='COMPLIANCE_REVIEWER') OR
 NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'compliance denied' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM settlement.wallet_proof p WHERE p.tenant_id=t AND p.order_id=p_order) THEN RAISE EXCEPTION 'proof already recorded; reconcile or create new approved order' USING ERRCODE='23505'; END IF;
 RETURN jsonb_build_object('tenant',t,'quote',o.quote_id,'wallet',v.wallet_ref,'asset',v.delivery_asset,'units',v.delivery_units::text,'terms_hash',v.terms_hash,'public_key',encode(key,'hex'),'quote_expires',floor(extract(epoch FROM q.expires_at))::bigint);
END $$;
CREATE FUNCTION portal.order_wallet_issue(h text,p_order bigint,p_nonce text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb:=portal.order_wallet_context_internal(h,p_order); t text:=ctx->>'tenant'; hh bytea:=sha256(convert_to(h,'UTF8')); c portal.order_wallet_challenge%ROWTYPE; ep bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint; expiry bigint:=least(ep+180,(ctx->>'quote_expires')::bigint);
BEGIN
 IF expiry<=ep THEN RAISE EXCEPTION 'expired quote' USING ERRCODE='42501'; END IF;
 SELECT * INTO c FROM portal.order_wallet_challenge z WHERE z.tenant_id=t AND z.order_id=p_order AND z.handle_hash=hh AND z.expires_at>ep ORDER BY z.expires_at DESC LIMIT 1;
 IF NOT FOUND THEN
 INSERT INTO portal.order_wallet_challenge(tenant_id,order_id,nonce,handle_hash,expires_at) VALUES(t,p_order,p_nonce,hh,expiry) RETURNING * INTO c;
 END IF;
 RETURN (ctx-'quote_expires')||jsonb_build_object('nonce',c.nonce,'expires_at',c.expires_at);
END $$;
CREATE FUNCTION portal.order_wallet_verify_context(h text,p_order bigint,p_nonce text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb:=portal.order_wallet_context_internal(h,p_order); c portal.order_wallet_challenge%ROWTYPE;
BEGIN
 SELECT * INTO c FROM portal.order_wallet_challenge z WHERE z.tenant_id=ctx->>'tenant' AND z.order_id=p_order AND z.nonce=p_nonce AND z.handle_hash=sha256(convert_to(h,'UTF8'))
 AND z.expires_at>floor(extract(epoch FROM clock_timestamp()))::bigint AND z.expires_at<=(ctx->>'quote_expires')::bigint;
 IF NOT FOUND THEN RAISE EXCEPTION 'challenge denied' USING ERRCODE='42501'; END IF;
 RETURN (ctx-'quote_expires')||jsonb_build_object('nonce',c.nonce,'expires_at',c.expires_at);
END $$;
CREATE FUNCTION portal.order_wallet_attest(h text,p_order bigint,p_nonce text,p_signature bytea) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb:=portal.order_wallet_verify_context(h,p_order,p_nonce); t text:=ctx->>'tenant';
BEGIN
 IF NOT settlement.persist_wallet_proof_locked(t,p_order,ctx->>'wallet',p_nonce,ctx->>'terms_hash',p_signature,(ctx->>'expires_at')::bigint)
 THEN RAISE EXCEPTION 'proof already recorded' USING ERRCODE='23505'; END IF;
 INSERT INTO portal.order_wallet_actor VALUES(t,p_order,p_nonce);
 RETURN jsonb_build_object('status','LAB_ORDER_AUTHORIZED','mode','LAB_ONLY','transfer_allowed',false);
END $$;
DO $$ DECLARE f regprocedure; BEGIN
 FOREACH f IN ARRAY ARRAY['portal.order_wallet_context_internal(text,bigint)'::regprocedure,'portal.order_wallet_issue(text,bigint,text)'::regprocedure,'portal.order_wallet_verify_context(text,bigint,text)'::regprocedure,'portal.order_wallet_attest(text,bigint,text,bytea)'::regprocedure] LOOP
 EXECUTE format('ALTER FUNCTION %s OWNER TO dda_executor',f);
 EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',f);
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION portal.order_wallet_issue(text,bigint,text),portal.order_wallet_verify_context(text,bigint,text),portal.order_wallet_attest(text,bigint,text,bytea) TO dda_portal_wallet_verifier;
COMMIT;
