\set ON_ERROR_STOP on
-- R01/R02/R04 SQL gates after 0028. Dummy signatures: cryptography is verified in the BFF/Rust path.
CREATE FUNCTION pg_temp.expect_fail(stmt text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 BEGIN
  EXECUTE stmt;
  RAISE EXCEPTION 'expected failure: %', stmt;
 EXCEPTION WHEN OTHERS THEN
  IF SQLERRM LIKE 'expected failure:%' THEN RAISE; END IF;
 END;
END $$;

SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'r01-adverse','eip155:11155111','0x0000000000000000000000000000000000000011','order-case');
SELECT portal.native_issue(repeat('o',43),'r01-adverse',repeat('A',43),'PROOF');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"ADVERSE","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('o',43),'r01-adverse',repeat('A',43),decode(repeat('11',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE wallet_ref='r01-adverse') THEN RAISE EXCEPTION 'FAIL r01 adverse persisted'; END IF; RAISE NOTICE 'PASS r01 adverse'; END $$;

SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '1 hour') AS aid \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_review_a;
SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',:aid,'APPROVE');
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'r01-expired','eip155:11155111','0x0000000000000000000000000000000000000012','order-case');
SELECT portal.native_issue(repeat('o',43),'r01-expired',repeat('B',43),'PROOF');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp(),clock_timestamp()+interval '1 second');
RESET SESSION AUTHORIZATION;
SELECT pg_sleep(1.2);
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('o',43),'r01-expired',repeat('B',43),decode(repeat('12',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE wallet_ref='r01-expired') THEN RAISE EXCEPTION 'FAIL r01 expired persisted'; END IF; RAISE NOTICE 'PASS r01 expired'; END $$;

SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '2 hours') AS aid3 \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_submit(repeat('o',43),'r01-review','eip155:11155111','0x0000000000000000000000000000000000000013','order-case')$q$);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_review_a;
SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',:aid3,'APPROVE');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'r01-review','eip155:11155111','0x0000000000000000000000000000000000000013','order-case');
SELECT portal.native_issue(repeat('o',43),'r01-review',repeat('C',43),'PROOF');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 second',clock_timestamp()+interval '3 hours');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('o',43),'r01-review',repeat('C',43),decode(repeat('13',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE wallet_ref='r01-review') THEN RAISE EXCEPTION 'FAIL r01 review persisted'; END IF; RAISE NOTICE 'PASS r01 invalidated review'; END $$;

SELECT max(assessment_id) AS aid4 FROM compliance.assessment WHERE tenant_id='a' AND case_ref='order-case' \gset
SET SESSION AUTHORIZATION lab_review_a;
SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',:aid4,'APPROVE');
RESET SESSION AUTHORIZATION;

INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at)
VALUES ('00000000-0000-0000-0000-000000000301','a','op',now()-interval '1 minute',now()+interval '1 hour',now()-interval '20 seconds');
SET SESSION AUTHORIZATION lab_oidc_broker;
SELECT identity.bind_web_session(repeat('C',43),'00000000-0000-0000-0000-000000000301');
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'r02-reject','eip155:11155111','0x0000000000000000000000000000000000000021','order-case');
SELECT portal.native_issue(repeat('o',43),'r02-reject',repeat('F',43),'PROOF');
SELECT portal.native_attest(repeat('o',43),'r02-reject',repeat('F',43),decode(repeat('21',65),'hex'));
SELECT portal.native_issue(repeat('o',43),'r02-reject',repeat('G',43),'RENEWAL');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
SELECT portal.native_decide(repeat('j',43),'r02-reject','REJECT');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('o',43),'r02-reject',repeat('G',43),decode(repeat('22',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF (SELECT count(*) FROM portal.native_attestation WHERE wallet_ref='r02-reject')<>1 OR portal.native_status('a','r02-reject')<>'REJECTED' THEN RAISE EXCEPTION 'FAIL r02 reject'; END IF; RAISE NOTICE 'PASS r02 reject after challenge'; END $$;

SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'r02-revoke','eip155:11155111','0x0000000000000000000000000000000000000022','order-case');
SELECT portal.native_issue(repeat('o',43),'r02-revoke',repeat('H',43),'PROOF');
SELECT portal.native_attest(repeat('o',43),'r02-revoke',repeat('H',43),decode(repeat('23',65),'hex'));
SELECT portal.native_issue(repeat('o',43),'r02-revoke',repeat('I',43),'RENEWAL');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
SELECT portal.native_revoke(repeat('j',43),'r02-revoke');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('o',43),'r02-revoke',repeat('I',43),decode(repeat('24',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF (SELECT count(*) FROM portal.native_attestation WHERE wallet_ref='r02-revoke')<>1 THEN RAISE EXCEPTION 'FAIL r02 revoke'; END IF; RAISE NOTICE 'PASS r02 revoke after challenge'; END $$;

SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'r02-expire','eip155:11155111','0x0000000000000000000000000000000000000023','order-case');
RESET SESSION AUTHORIZATION;
INSERT INTO portal.native_challenge(tenant_id,wallet_ref,nonce,handle_hash,purpose,expires_at)
VALUES ('a','r02-expire',repeat('J',43),sha256(convert_to(repeat('o',43),'UTF8')),'PROOF',floor(extract(epoch FROM clock_timestamp()))::bigint-1);
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('o',43),'r02-expire',repeat('J',43),decode(repeat('25',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE wallet_ref='r02-expire') THEN RAISE EXCEPTION 'FAIL r02 expired persisted'; END IF; RAISE NOTICE 'PASS r02 expired challenge'; END $$;

SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('o',43),'r02-replay','eip155:11155111','0x0000000000000000000000000000000000000024','order-case');
SELECT portal.native_issue(repeat('o',43),'r02-replay',repeat('K',43),'PROOF');
SELECT portal.native_issue(repeat('C',43),'r02-replay',repeat('L',43),'PROOF');
SELECT portal.native_attest(repeat('o',43),'r02-replay',repeat('K',43),decode(repeat('26',65),'hex'));
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('o',43),'r02-replay',repeat('K',43),decode(repeat('26',65),'hex'))$q$);
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('C',43),'r02-replay',repeat('L',43),decode(repeat('28',65),'hex'))$q$);
SELECT pg_temp.expect_fail($q$SELECT portal.native_issue(repeat('o',43),'r02-reject',repeat('N',43),'RENEWAL')$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF (SELECT count(*) FROM portal.native_attestation WHERE wallet_ref='r02-replay')<>1 THEN RAISE EXCEPTION 'FAIL r02 dual session'; END IF; RAISE NOTICE 'PASS r02 replay and dual-session challenges'; END $$;

SELECT count(*) AS audit_before FROM portal.native_historical_audit \gset
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
SELECT portal.native_historical_audit(repeat('j',43));
RESET SESSION AUTHORIZATION;
SELECT CASE WHEN count(*)=:audit_before THEN 'PASS r04 get read-only' ELSE 'FAIL r04 get mutated' END FROM portal.native_historical_audit;
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
SELECT portal.native_historical_audit_record(repeat('j',43));
SELECT portal.native_historical_audit_record(repeat('j',43));
SELECT portal.native_historical_audit(repeat('j',43));
RESET SESSION AUTHORIZATION;
SELECT CASE WHEN count(*)> :audit_before AND count(*)=(SELECT count(*) FROM (SELECT DISTINCT tenant_id,source_kind,wallet_ref,finding FROM portal.native_historical_audit) q) THEN 'PASS r04 idempotent unique record' ELSE 'FAIL r04 duplicates' END FROM portal.native_historical_audit;
SET SESSION AUTHORIZATION lab_web_runtime;
SELECT pg_temp.expect_fail($q$SELECT portal.native_historical_audit(repeat('j',43))$q$);
SELECT pg_temp.expect_fail($q$SELECT portal.native_historical_audit_record(repeat('j',43))$q$);
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_historical_audit_record(repeat('j',43))$q$);
RESET SESSION AUTHORIZATION;

INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at)
VALUES ('00000000-0000-0000-0000-000000000304','a','op',now()-interval '1 minute',now()+interval '1 hour',now()-interval '20 seconds');
SET SESSION AUTHORIZATION lab_oidc_broker;
SELECT identity.bind_web_session(repeat('Z',43),'00000000-0000-0000-0000-000000000304');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('Z',43),'r01-session','eip155:11155111','0x0000000000000000000000000000000000000014','order-case');
SELECT portal.native_issue(repeat('Z',43),'r01-session',repeat('D',43),'PROOF');
RESET SESSION AUTHORIZATION;
UPDATE identity.auth_session SET revoked_at=clock_timestamp() WHERE session_id='00000000-0000-0000-0000-000000000304';
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('Z',43),'r01-session',repeat('D',43),decode(repeat('14',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE wallet_ref='r01-session') THEN RAISE EXCEPTION 'FAIL r01 session persisted'; END IF; RAISE NOTICE 'PASS r01 session revocation'; END $$;

SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT portal.native_submit(repeat('C',43),'r01-perm','eip155:11155111','0x0000000000000000000000000000000000000015','order-case');
SELECT portal.native_issue(repeat('C',43),'r01-perm',repeat('E',43),'PROOF');
RESET SESSION AUTHORIZATION;
UPDATE identity.membership SET active=false WHERE tenant_id='a' AND subject='op';
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
SELECT pg_temp.expect_fail($q$SELECT portal.native_attest(repeat('C',43),'r01-perm',repeat('E',43),decode(repeat('15',65),'hex'))$q$);
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM portal.native_attestation WHERE wallet_ref='r01-perm') THEN RAISE EXCEPTION 'FAIL r01 permission persisted'; END IF; RAISE NOTICE 'PASS r01 permission change'; END $$;
UPDATE identity.membership SET active=true WHERE tenant_id='a' AND subject='op';
SELECT 'PASS R01 R02 R04 SQL gates';
