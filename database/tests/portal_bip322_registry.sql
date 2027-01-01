\set ON_ERROR_STOP on
-- Expand-only 0030 registry checks. Cryptography is verified in Rust/BFF.
CREATE FUNCTION pg_temp.expect_fail(stmt text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
  EXECUTE stmt;
  RAISE EXCEPTION 'expected failure: %', stmt;
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM LIKE 'expected failure:%' THEN RAISE; END IF;
 END;
END $$;
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour') AS aid \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_review_a;
SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',:aid,'APPROVE');
RESET SESSION AUTHORIZATION;
INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at)
VALUES ('00000000-0000-0000-0000-000000000307','a','op',now()-interval '1 minute',now()+interval '1 hour',now()-interval '20 seconds');
SET SESSION AUTHORIZATION lab_oidc_broker;
SELECT identity.bind_web_session(repeat('B',43),'00000000-0000-0000-0000-000000000307');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('B',43),'btc-testnet','bip122:000000000933ea01ad0ee984209779ba','tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx','order-case');
SELECT pg_temp.expect_fail($q$SELECT portal.native_submit(repeat('B',43),'btc-unknown','bip122:ffffffffffffffffffffffffffffffff','tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx','order-case')$q$);
SELECT portal.native_issue(repeat('B',43),'btc-testnet',repeat('T',43),'PROOF');
SELECT portal.native_attest(repeat('B',43),'btc-testnet',repeat('T',43),convert_to('smpAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA','UTF8'));
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF portal.native_status('a','btc-testnet')<>'PENDING_REVIEW' THEN RAISE EXCEPTION 'FAIL bip322 persist'; END IF;
 IF EXISTS(SELECT 1 FROM portal.native_wallet WHERE wallet_ref='btc-unknown') THEN RAISE EXCEPTION 'FAIL unknown bitcoin network admitted'; END IF;
 RAISE NOTICE 'PASS bip322 registry expand-only admission';
END $$;
SELECT 'PASS bip322 registry SQL';
