BEGIN;
-- Expand-only BIP-322 Bitcoin admission. Historical 0001-0029 remain unchanged.
-- Proof of Bitcoin key control is not chain-state, custody, settlement or funds.
DO $$
DECLARE def text;
BEGIN
 SELECT pg_get_constraintdef(oid) INTO def FROM pg_constraint
  WHERE conrelid='portal.native_wallet'::regclass AND contype='c'
    AND pg_get_constraintdef(oid) LIKE '%chain_id%';
 IF def IS NULL THEN RAISE EXCEPTION 'missing native_wallet chain_id check'; END IF;
 EXECUTE 'ALTER TABLE portal.native_wallet DROP CONSTRAINT '||quote_ident((
  SELECT conname FROM pg_constraint
   WHERE conrelid='portal.native_wallet'::regclass AND contype='c'
     AND pg_get_constraintdef(oid) LIKE '%chain_id%' LIMIT 1));
 SELECT pg_get_constraintdef(oid) INTO def FROM pg_constraint
  WHERE conrelid='portal.native_attestation'::regclass AND contype='c'
    AND pg_get_constraintdef(oid) LIKE '%octet_length(signature)%';
 IF def IS NULL THEN RAISE EXCEPTION 'missing native_attestation signature check'; END IF;
 EXECUTE 'ALTER TABLE portal.native_attestation DROP CONSTRAINT '||quote_ident((
  SELECT conname FROM pg_constraint
   WHERE conrelid='portal.native_attestation'::regclass AND contype='c'
     AND pg_get_constraintdef(oid) LIKE '%octet_length(signature)%' LIMIT 1));
END $$;
ALTER TABLE portal.native_wallet ADD CONSTRAINT native_wallet_chain_id_check CHECK(chain_id IN (
  'eip155:1','eip155:137','eip155:56','eip155:42161','eip155:10','eip155:8453','eip155:43114','eip155:11155111',
  'tron:0x2b6653dc','tron:0x94a9059e','tron:0xcd8690dc',
  'solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp','solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1','solana:4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z',
  'bip122:000000000019d6689c085ae165831e93','bip122:000000000933ea01ad0ee984209779ba','bip122:00000008819873e925422c1ff0f99f7c'));
ALTER TABLE portal.native_attestation ADD CONSTRAINT native_attestation_signature_check
 CHECK(octet_length(signature) IN (64,65) OR octet_length(signature) BETWEEN 8 AND 4096);

CREATE OR REPLACE FUNCTION portal.native_submit(h text,p_wallet text,p_chain text,p_address text,p_case text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb:=portal.native_lock(h,p_wallet,'PROPOSE'); t text:=c->>'tenant'; a bigint; r portal.native_wallet%ROWTYPE;
BEGIN
 IF p_chain IS NULL OR p_chain NOT IN (
  'eip155:1','eip155:137','eip155:56','eip155:42161','eip155:10','eip155:8453','eip155:43114','eip155:11155111',
  'tron:0x2b6653dc','tron:0x94a9059e','tron:0xcd8690dc',
  'solana:5eykt4UsFv8P8NJdTREpY1vzqKqZKvdp','solana:EtWTRABZaYq6iMfeYKouRu166VU2xqa1','solana:4uhcVJyU9pJkvQyS88uRDiswHXSCkY3z',
  'bip122:000000000019d6689c085ae165831e93','bip122:000000000933ea01ad0ee984209779ba','bip122:00000008819873e925422c1ff0f99f7c')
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

CREATE OR REPLACE FUNCTION portal.native_attest(h text,p_wallet text,p_nonce text,p_signature bytea) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE ctx jsonb; t text; prev text;
BEGIN
 IF p_signature IS NULL OR NOT (octet_length(p_signature) IN (64,65) OR octet_length(p_signature) BETWEEN 8 AND 4096) THEN RAISE EXCEPTION 'invalid signature' USING ERRCODE='22023'; END IF;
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

ALTER FUNCTION portal.native_submit(text,text,text,text,text) OWNER TO dda_executor;
ALTER FUNCTION portal.native_attest(text,text,text,bytea) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.native_submit(text,text,text,text,text) FROM PUBLIC;
REVOKE ALL ON FUNCTION portal.native_attest(text,text,text,bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.native_submit(text,text,text,text,text),portal.native_attest(text,text,text,bytea) TO dda_portal_wallet_verifier;
COMMIT;
