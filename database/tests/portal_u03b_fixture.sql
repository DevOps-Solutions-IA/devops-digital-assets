\set ON_ERROR_STOP on
-- Restore only the synthetic viewer disabled by the preceding U03A negative check.
UPDATE identity.membership SET active=true WHERE tenant_id='a' AND subject='portal-view';
-- Disable/re-enable legitimately revokes old sessions; issue a fresh synthetic viewer handle.
INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at) VALUES
 ('00000000-0000-0000-0000-000000000106','a','portal-view',clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour');
SET SESSION AUTHORIZATION lab_oidc_broker;
SELECT identity.bind_web_session(repeat('t',43),'00000000-0000-0000-0000-000000000106');
RESET SESSION AUTHORIZATION;
CREATE ROLE lab_portal_quote_resolver LOGIN IN ROLE dda_portal_quote_resolver;
CREATE ROLE lab_portal_c_approver LOGIN IN ROLE dda_client_approver;
INSERT INTO identity.db_principal VALUES ('lab_portal_c_approver','c','portal-ap');
INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa)
 VALUES ('http://127.0.0.1:55486','synthetic-approver','a','ap',true);
INSERT INTO orders.lab_quote(tenant_id,quote_id,case_ref,principal_asset,principal_units,expires_at)
 VALUES ('a','u03b-expired','order-case','USD',10000,clock_timestamp()-interval '1 minute');
INSERT INTO orders.quote_terms VALUES ('a','u03b-expired','lab-wallet','USDT_TRON',100000000,160,10160,160,1,repeat('e',64));
SET SESSION AUTHORIZATION lab_portal_quote_resolver;
DO $$ BEGIN
 IF portal.quote_session(repeat('o',43))<>'00000000-0000-0000-0000-000000000011' THEN RAISE EXCEPTION 'incorrect binding'; END IF;
 BEGIN PERFORM portal.quote_session(repeat('t',43)); RAISE EXCEPTION 'viewer allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.quote_session(repeat('r',43)); RAISE EXCEPTION 'revoked allowed'; EXCEPTION WHEN invalid_authorization_specification THEN NULL; END;
 BEGIN PERFORM portal.quote_session(repeat('x',43)); RAISE EXCEPTION 'expired allowed'; EXCEPTION WHEN invalid_authorization_specification THEN NULL; END;
 BEGIN PERFORM 1 FROM identity.auth_session; RAISE EXCEPTION 'raw sessions allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM identity.web_session; RAISE EXCEPTION 'raw handles allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM orders.approve_quote('00000000-0000-0000-0000-000000000012','x',repeat('f',64),'x'); RAISE EXCEPTION 'write allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN
 BEGIN PERFORM portal.quote_session(repeat('o',43)); RAISE EXCEPTION 'web runtime can resolve'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.quote_options('00000000-0000-0000-0000-000000000011'); RAISE EXCEPTION 'web runtime options allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_api_resolver;
DO $$ BEGIN
 BEGIN PERFORM portal.quote_session(repeat('o',43)); RAISE EXCEPTION 'institutional resolver can resolve web'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS U03B separate resolver, role scope, expired/revoked handles and no raw privileges';
