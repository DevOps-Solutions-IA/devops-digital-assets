\set ON_ERROR_STOP on
CREATE ROLE lab_portal_native_wallet LOGIN IN ROLE dda_portal_native_wallet;
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN
 BEGIN PERFORM portal.native_attest(repeat('o',43),'native-wallet',repeat('z',43),decode(repeat('00',65),'hex')); RAISE EXCEPTION 'web runtime can attest native'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.native_decide(repeat('j',43),'native-wallet','APPROVE'); RAISE EXCEPTION 'web runtime can decide native'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM portal.native_wallet; RAISE EXCEPTION 'raw native wallet access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.native_decide(repeat('j',43),'native-wallet','APPROVE'); RAISE EXCEPTION 'verifier can admit native'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
DO $$ BEGIN
 BEGIN PERFORM portal.native_attest(repeat('o',43),'native-wallet',repeat('z',43),decode(repeat('00',65),'hex')); RAISE EXCEPTION 'reviewer can attest native'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM portal.native_challenge; RAISE EXCEPTION 'raw native challenge access'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS native wallet verifier/reviewer/web runtime ACL; no raw registry writes';
