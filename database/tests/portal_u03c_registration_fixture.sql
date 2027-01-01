\set ON_ERROR_STOP on
CREATE ROLE lab_portal_wallet_registration_reviewer LOGIN IN ROLE dda_portal_wallet_registration_reviewer;
INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa) VALUES ('http://127.0.0.1:55486','synthetic-reviewer','a','ra',true);
INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at) VALUES
 ('00000000-0000-0000-0000-000000000201','b','portal-review',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds'),
 ('00000000-0000-0000-0000-000000000202','a','ra',now()-interval '1 minute',now()+interval '1 hour',null);
-- Bind the current MFA reviewer session. Historical labs keep 008; lifecycle
-- revocation leaves a later valid reviewer session that must be used instead.
SELECT s.session_id AS reviewer_session FROM identity.auth_session s
 JOIN identity.membership m USING(tenant_id,subject)
 WHERE s.tenant_id='a' AND s.subject='ra' AND s.revoked_at IS NULL
  AND s.issued_at<=clock_timestamp() AND s.expires_at>clock_timestamp()
  AND s.mfa_verified_at IS NOT NULL AND m.active
 ORDER BY s.issued_at DESC, s.session_id DESC LIMIT 1
\gset
SET SESSION AUTHORIZATION lab_oidc_broker;
SELECT identity.bind_web_session(repeat('j',43),:'reviewer_session');
SELECT identity.bind_web_session(repeat('k',43),'00000000-0000-0000-0000-000000000201');
SELECT identity.bind_web_session(repeat('m',43),'00000000-0000-0000-0000-000000000202');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
DO $$ BEGIN
 BEGIN PERFORM portal.registration_decide(repeat('j',43),'new','APPROVE'); RAISE EXCEPTION 'verifier can admit'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO settlement.wallet VALUES('a','unauthorized','USDT_TRON',decode(repeat('01',32),'hex')); RAISE EXCEPTION 'raw allowlist write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_registration_reviewer;
DO $$ BEGIN
 BEGIN PERFORM portal.registration_attest(repeat('o',43),'new',repeat('z',43),decode(repeat('00',64),'hex')); RAISE EXCEPTION 'reviewer can attest'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM portal.wallet_registration; RAISE EXCEPTION 'raw proposals allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN
 BEGIN PERFORM portal.registration_submit(repeat('o',43),'new','USDT_TRON',decode(repeat('01',32),'hex'),'order-case'); RAISE EXCEPTION 'web can submit direct'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS independent registration reviewer, verifier and web runtime ACL; no raw allowlist or proposal writes';
