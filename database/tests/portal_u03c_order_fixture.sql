\set ON_ERROR_STOP on
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
DO $$ BEGIN
 BEGIN PERFORM settlement.persist_wallet_proof_locked('a',1,'lab-wallet','nonce',repeat('a',64),decode(repeat('00',64),'hex'),1); RAISE EXCEPTION 'direct canonical proof allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.order_wallet_context_internal(repeat('a',43),1); RAISE EXCEPTION 'internal context allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM portal.order_wallet_challenge; RAISE EXCEPTION 'raw challenge access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN
 BEGIN PERFORM portal.order_wallet_attest(repeat('a',43),1,repeat('z',43),decode(repeat('00',64),'hex')); RAISE EXCEPTION 'web runtime can attest'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS canonical F01 helper internal only; wallet verifier cannot bypass challenge and web runtime cannot attest';
