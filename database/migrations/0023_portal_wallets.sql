BEGIN;
-- U03C laboratory: explicit proof of control of an administratively allowlisted
-- Ed25519 key. Network is a synthetic asset designation, never a chain address.
CREATE ROLE dda_portal_wallet_verifier NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS NOINHERIT;
GRANT USAGE ON SCHEMA portal TO dda_portal_wallet_verifier;
CREATE TABLE portal.wallet_challenge (
 tenant_id text NOT NULL, wallet_ref text NOT NULL, nonce text PRIMARY KEY CHECK(nonce ~ '^[A-Za-z0-9_-]{43}$'),
 handle_hash bytea NOT NULL REFERENCES identity.web_session(handle_hash),
 expires_at bigint NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(tenant_id,wallet_ref) REFERENCES settlement.wallet(tenant_id,wallet_ref)
);
CREATE INDEX wallet_challenge_scope ON portal.wallet_challenge(tenant_id,wallet_ref,handle_hash,expires_at DESC);
CREATE TABLE portal.wallet_attestation (
 nonce text PRIMARY KEY REFERENCES portal.wallet_challenge(nonce),
 signature bytea NOT NULL CHECK(octet_length(signature)=64), verified_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE portal.wallet_revocation_actor (
 tenant_id text NOT NULL, wallet_ref text NOT NULL, handle_hash bytea NOT NULL REFERENCES identity.web_session(handle_hash),
 PRIMARY KEY(tenant_id,wallet_ref), FOREIGN KEY(tenant_id,wallet_ref) REFERENCES settlement.wallet_revocation(tenant_id,wallet_ref)
);
DO $$ DECLARE n text; BEGIN
 FOREACH n IN ARRAY ARRAY['wallet_challenge','wallet_attestation','wallet_revocation_actor'] LOOP
  EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON portal.%I FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation()',n);
 END LOOP;
END $$;
GRANT SELECT,INSERT ON portal.wallet_challenge,portal.wallet_attestation,portal.wallet_revocation_actor TO dda_executor;

CREATE FUNCTION portal.wallet_actor(h text,permission text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=identity.web_context(h);
BEGIN
 IF c IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE='28000'; END IF;
 IF c->>'client' IS DISTINCT FROM 'true' OR permission NOT IN ('READ','PROVE','APPROVE') OR
 (permission='PROVE' AND (c->>'role' NOT IN ('CLIENT_OPERATOR','CLIENT_APPROVER') OR c->>'mfa' IS DISTINCT FROM 'true')) OR
 (permission='APPROVE' AND (c->>'role' IS DISTINCT FROM 'CLIENT_APPROVER' OR c->>'mfa' IS DISTINCT FROM 'true'))
 THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 RETURN c->>'tenant';
END $$;
CREATE FUNCTION portal.wallet_page(h text,p_after text,p_limit integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_actor(h,'READ'); result jsonb;
BEGIN
 IF p_after IS NULL OR (p_after<>'' AND p_after !~ '^[A-Za-z0-9_-]{1,128}$') OR p_limit NOT BETWEEN 1 AND 20 OR p_limit IS NULL THEN RAISE EXCEPTION 'invalid page' USING ERRCODE='22023'; END IF;
 WITH ids AS MATERIALIZED (
 SELECT w.wallet_ref,w.asset,CASE WHEN r.wallet_ref IS NOT NULL THEN 'REVOKED'
 WHEN EXISTS(SELECT 1 FROM portal.wallet_challenge c JOIN portal.wallet_attestation a USING(nonce) WHERE c.tenant_id=t AND c.wallet_ref=w.wallet_ref) THEN 'LAB_KEY_VERIFIED' ELSE 'ALLOWLISTED' END AS status
 FROM settlement.wallet w LEFT JOIN settlement.wallet_revocation r USING(tenant_id,wallet_ref)
 WHERE w.tenant_id=t AND w.wallet_ref COLLATE "C">p_after COLLATE "C" ORDER BY w.wallet_ref COLLATE "C" LIMIT p_limit+1
 ), page AS (SELECT * FROM ids ORDER BY wallet_ref COLLATE "C" LIMIT p_limit)
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object('wallet_ref',wallet_ref,'asset',asset,'status',status) ORDER BY wallet_ref COLLATE "C"),'[]'::jsonb),
 'next_after',CASE WHEN (SELECT count(*) FROM ids)>p_limit THEN max(wallet_ref COLLATE "C") ELSE NULL END,'mode','LAB_ONLY') INTO result FROM page;
 RETURN result;
END $$;
CREATE FUNCTION portal.wallet_lock(h text,p_wallet text,permission text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_actor(h,permission);
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 IF p_wallet IS NULL OR p_wallet !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid wallet' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||p_wallet,0));
 IF portal.wallet_actor(h,permission) IS DISTINCT FROM t OR NOT EXISTS(SELECT 1 FROM settlement.wallet w WHERE w.tenant_id=t AND w.wallet_ref=p_wallet)
 THEN RAISE EXCEPTION 'wallet denied' USING ERRCODE='42501'; END IF;
 RETURN t;
END $$;
CREATE FUNCTION portal.wallet_challenge_issue(h text,p_wallet text,p_nonce text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_lock(h,p_wallet,'PROVE'); c portal.wallet_challenge%ROWTYPE; a text; hh bytea:=sha256(convert_to(h,'UTF8')); ep bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
 IF EXISTS(SELECT 1 FROM settlement.wallet_revocation WHERE tenant_id=t AND wallet_ref=p_wallet) THEN RAISE EXCEPTION 'revoked' USING ERRCODE='42501'; END IF;
 SELECT asset INTO a FROM settlement.wallet WHERE tenant_id=t AND wallet_ref=p_wallet;
 SELECT * INTO c FROM portal.wallet_challenge z WHERE z.tenant_id=t AND z.wallet_ref=p_wallet AND z.handle_hash=hh AND z.expires_at>ep
 AND NOT EXISTS(SELECT 1 FROM portal.wallet_attestation v WHERE v.nonce=z.nonce) ORDER BY z.expires_at DESC LIMIT 1;
 IF NOT FOUND THEN
  IF EXISTS(SELECT 1 FROM portal.wallet_challenge z JOIN portal.wallet_attestation v USING(nonce) WHERE z.tenant_id=t AND z.wallet_ref=p_wallet) THEN RAISE EXCEPTION 'already verified' USING ERRCODE='23505'; END IF;
  INSERT INTO portal.wallet_challenge(tenant_id,wallet_ref,nonce,handle_hash,expires_at) VALUES(t,p_wallet,p_nonce,hh,ep+180) RETURNING * INTO c;
 END IF;
 RETURN jsonb_build_object('nonce',c.nonce,'expires_at',c.expires_at,'message','DDA_LAB_KEY_CONTROL_V1:'||t||':'||p_wallet||':'||a||':'||c.nonce||':'||c.expires_at::text,'mode','LAB_ONLY');
END $$;
-- Private verifier receives public key and exact message only after authorization.
CREATE FUNCTION portal.wallet_challenge_context(h text,p_wallet text,p_nonce text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_lock(h,p_wallet,'PROVE'); result jsonb;
BEGIN
 IF EXISTS(SELECT 1 FROM settlement.wallet_revocation WHERE tenant_id=t AND wallet_ref=p_wallet) THEN RAISE EXCEPTION 'revoked' USING ERRCODE='42501'; END IF;
 SELECT jsonb_build_object('message','DDA_LAB_KEY_CONTROL_V1:'||t||':'||p_wallet||':'||w.asset||':'||c.nonce||':'||c.expires_at::text,'public_key',encode(w.public_key,'hex'))
 INTO result FROM portal.wallet_challenge c JOIN settlement.wallet w USING(tenant_id,wallet_ref)
 WHERE c.tenant_id=t AND c.wallet_ref=p_wallet AND c.handle_hash=sha256(convert_to(h,'UTF8')) AND c.nonce=p_nonce AND c.expires_at>floor(extract(epoch FROM clock_timestamp()))::bigint;
 IF result IS NULL THEN RAISE EXCEPTION 'challenge denied' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM portal.wallet_attestation WHERE nonce=p_nonce) OR EXISTS(SELECT 1 FROM portal.wallet_challenge z JOIN portal.wallet_attestation v USING(nonce) WHERE z.tenant_id=t AND z.wallet_ref=p_wallet) THEN RAISE EXCEPTION 'proof replay' USING ERRCODE='23505'; END IF;
 RETURN result;
END $$;
CREATE FUNCTION portal.wallet_attest(h text,p_wallet text,p_nonce text,p_signature bytea) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 -- Trusted verifier only; recheck scope, expiry, revocation and replay at write.
 PERFORM portal.wallet_challenge_context(h,p_wallet,p_nonce);
 INSERT INTO portal.wallet_attestation(nonce,signature) VALUES(p_nonce,p_signature);
 RETURN jsonb_build_object('status','LAB_KEY_VERIFIED','mode','LAB_ONLY');
END $$;
CREATE FUNCTION portal.wallet_revoke(h text,p_wallet text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_lock(h,p_wallet,'APPROVE');
BEGIN
 INSERT INTO settlement.wallet_revocation(tenant_id,wallet_ref) VALUES(t,p_wallet) ON CONFLICT DO NOTHING;
 IF FOUND THEN INSERT INTO portal.wallet_revocation_actor VALUES(t,p_wallet,sha256(convert_to(h,'UTF8'))); END IF;
 RETURN jsonb_build_object('status','REVOKED','mode','LAB_ONLY');
END $$;
-- Exact immutable contract and actual bank-side reference (if one exists).
-- Never create funding, expose account/chain details, or permit transfer.
CREATE FUNCTION portal.funding_instruction(h text,p_order bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=portal.wallet_actor(h,'APPROVE'); result jsonb;
BEGIN
 SELECT jsonb_build_object('order_id',o.order_id::text,'quote_id',o.quote_id,'wallet_ref',v.wallet_ref,
 'principal_asset',q.principal_asset,'principal_units',q.principal_units::text,'fee_units',v.fee_units::text,'total_units',v.total_units::text,
 'delivery_asset',v.delivery_asset,'delivery_units',v.delivery_units::text,'expires_at',floor(extract(epoch FROM q.expires_at))::bigint,
 'reference',f.reference,'order_status',orders.client_projection_internal(t,p_order)->>'status',
 'wallet_status',CASE WHEN r.wallet_ref IS NOT NULL THEN 'REVOKED' WHEN w.wallet_ref IS NULL THEN 'UNAVAILABLE' ELSE 'ALLOWLISTED' END,
 'order_proof_active',EXISTS(SELECT 1 FROM settlement.wallet_proof p WHERE p.tenant_id=t AND p.order_id=p_order AND p.terms_hash=v.terms_hash AND p.expires_at>clock_timestamp() AND r.wallet_ref IS NULL AND w.wallet_ref IS NOT NULL AND q.expires_at>clock_timestamp()),
 'mode','LAB_ONLY','transfer_allowed',false)
 INTO result FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) JOIN orders.quote_terms v USING(tenant_id,quote_id)
 LEFT JOIN settlement.funding f USING(tenant_id,order_id)
 LEFT JOIN settlement.wallet w ON w.tenant_id=o.tenant_id AND w.wallet_ref=v.wallet_ref AND w.asset=v.delivery_asset
 LEFT JOIN settlement.wallet_revocation r ON r.tenant_id=w.tenant_id AND r.wallet_ref=w.wallet_ref
 WHERE o.tenant_id=t AND o.order_id=p_order;
 IF result IS NULL THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF;
 RETURN result;
END $$;
DO $$ DECLARE f regprocedure; BEGIN
 FOREACH f IN ARRAY ARRAY['portal.wallet_actor(text,text)'::regprocedure,'portal.wallet_page(text,text,integer)'::regprocedure,
 'portal.wallet_lock(text,text,text)'::regprocedure,'portal.wallet_challenge_issue(text,text,text)'::regprocedure,
 'portal.wallet_challenge_context(text,text,text)'::regprocedure,'portal.wallet_attest(text,text,text,bytea)'::regprocedure,
 'portal.wallet_revoke(text,text)'::regprocedure,'portal.funding_instruction(text,bigint)'::regprocedure] LOOP
  EXECUTE format('ALTER FUNCTION %s OWNER TO dda_executor',f);
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC',f);
 END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION portal.wallet_page(text,text,integer),portal.wallet_challenge_issue(text,text,text),portal.wallet_challenge_context(text,text,text),portal.wallet_attest(text,text,text,bytea),portal.wallet_revoke(text,text),portal.funding_instruction(text,bigint) TO dda_portal_wallet_verifier;
COMMIT;
