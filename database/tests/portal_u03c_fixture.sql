\set ON_ERROR_STOP on
CREATE ROLE lab_portal_wallet_verifier LOGIN IN ROLE dda_portal_wallet_verifier;
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN
 BEGIN PERFORM portal.wallet_attest(repeat('a',43),'lab-wallet',repeat('z',43),decode(repeat('00',64),'hex')); RAISE EXCEPTION 'web runtime can attest'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.wallet_revoke(repeat('a',43),'lab-wallet'); RAISE EXCEPTION 'web runtime can revoke'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM settlement.wallet; RAISE EXCEPTION 'raw wallet access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM identity.web_session; RAISE EXCEPTION 'raw handle access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM settlement.bind_funding(1,'bad'); RAISE EXCEPTION 'bank authority'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM settlement.record_wallet_proof(1,'lab-wallet','bad',repeat('e',64),decode(repeat('00',64),'hex'),1); RAISE EXCEPTION 'order proof authority'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS U03C dedicated verifier has no raw reads or canonical bank/order proof grants';
