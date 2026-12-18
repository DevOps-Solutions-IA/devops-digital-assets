\set ON_ERROR_STOP on
CREATE ROLE lab_api_resolver LOGIN IN ROLE dda_api_resolver;
CREATE ROLE lab_oidc_broker LOGIN IN ROLE dda_identity_broker;
INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa) VALUES ('http://127.0.0.1:55486','synthetic-subject','a','op',true);
INSERT INTO settlement.wallet VALUES('a','lab-wallet','USDT_TRON',decode(repeat('01',32),'hex'));
-- API resolver has no direct access to sessions, quota, or raw order tables.
SET SESSION AUTHORIZATION lab_api_resolver;
DO $$ BEGIN
 BEGIN PERFORM 1 FROM identity.auth_session; RAISE EXCEPTION 'session read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM institutional.quota; RAISE EXCEPTION 'quota read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM orders.lab_quote; RAISE EXCEPTION 'quote read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS resolver role cannot read raw sessions, quota or orders';
