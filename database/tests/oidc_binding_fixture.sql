\set ON_ERROR_STOP on
CREATE ROLE lab_oidc_broker LOGIN IN ROLE dda_identity_broker;
INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa) VALUES ('https://issuer.local.invalid','synthetic-subject','a','fa',true);
SET SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 BEGIN PERFORM identity.begin_login(repeat('a',43),repeat('b',43),'a','https://issuer.local.invalid'); RAISE EXCEPTION 'finance may provision'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_oidc_broker;
DO $$ BEGIN
 BEGIN PERFORM ledger.pending_local('00000000-0000-0000-0000-000000000001',1); RAISE EXCEPTION 'broker may read ledger'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS: broker and finance roles segregated';
