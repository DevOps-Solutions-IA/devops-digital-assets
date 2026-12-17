\set ON_ERROR_STOP on
CREATE ROLE lab_fin_a LOGIN IN ROLE dda_finance_runtime;
CREATE ROLE lab_fin_b LOGIN IN ROLE dda_finance_runtime;
CREATE ROLE lab_audit_a LOGIN IN ROLE dda_audit_runtime;
INSERT INTO identity.organization VALUES ('a',true),('b',true);
INSERT INTO identity.membership VALUES ('a','fa','FINANCE_OPERATOR',true),('b','fb','FINANCE_OPERATOR',true),('a','aa','PLATFORM_AUDITOR',true);
INSERT INTO identity.db_principal VALUES ('lab_fin_a','a','fa'),('lab_fin_b','b','fb'),('lab_audit_a','a','aa');
INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at,revoked_at) VALUES
 ('00000000-0000-0000-0000-000000000001','a','fa',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds',null),
 ('00000000-0000-0000-0000-000000000002','b','fb',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds',null),
 ('00000000-0000-0000-0000-000000000003','a','aa',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds',null),
 ('00000000-0000-0000-0000-000000000004','a','fa',now()-interval '2 hours',now()-interval '1 hour',null,null),
 ('00000000-0000-0000-0000-000000000005','a','fa',now()-interval '1 minute',now()+interval '1 hour',null,null),
 ('00000000-0000-0000-0000-000000000006','a','fa',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds',now()),
 ('00000000-0000-0000-0000-000000000007','a','fa',now()-interval '30 minutes',now()+interval '1 hour',now()-interval '20 minutes',null);
SET SESSION AUTHORIZATION lab_fin_a;
DO $$
DECLARE s uuid:='00000000-0000-0000-0000-000000000001'; lines jsonb:='[{"account":"fee_receivable","asset":"USD","side":"D","units":"21"},{"account":"fee_revenue","asset":"USD","side":"C","units":"21"}]'; bad uuid; j bigint; e bigint;
BEGIN
 j:=ledger.post_scoped(s,'scoped',lines);
 IF ledger.post_scoped(s,'scoped',lines)<>j THEN RAISE EXCEPTION 'replay'; END IF;
 FOREACH bad IN ARRAY ARRAY['00000000-0000-0000-0000-000000000002'::uuid,'00000000-0000-0000-0000-000000000004'::uuid,'00000000-0000-0000-0000-000000000005'::uuid,'00000000-0000-0000-0000-000000000006'::uuid,'00000000-0000-0000-0000-000000000007'::uuid] LOOP
  BEGIN PERFORM ledger.post_scoped(bad,'blocked',lines); RAISE EXCEPTION 'invalid session accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 BEGIN PERFORM ledger.post('b','bypass',lines); RAISE EXCEPTION 'raw post'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM count(*) FROM ledger.journal; RAISE EXCEPTION 'raw read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE identity.membership SET active=true; RAISE EXCEPTION 'raw membership write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM ledger.read_journals(s,0,100); RAISE EXCEPTION 'audit privilege'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 SELECT event_id INTO e FROM ledger.pending_local(s,100) WHERE journal_id=j;
 IF e IS NULL OR NOT ledger.record_local_receipt(s,e) OR ledger.record_local_receipt(s,e) THEN RAISE EXCEPTION 'receipt replay'; END IF;
 IF EXISTS(SELECT 1 FROM ledger.pending_local(s,100) WHERE event_id=e) THEN RAISE EXCEPTION 'receipt not durable'; END IF;
 BEGIN PERFORM ledger.record_local_receipt(s,-1); RAISE EXCEPTION 'invalid event'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: scoped post, session expiry, cross-tenant, missing/stale MFA, revocation, restricted raw access and idempotent receipt';
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_audit_a;
DO $$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM ledger.read_journals('00000000-0000-0000-0000-000000000003',0,100);
 IF n<>(3) THEN RAISE EXCEPTION 'auditor tenant leak or wrong count: %',n; END IF;
 BEGIN PERFORM ledger.post_scoped('00000000-0000-0000-0000-000000000003','forbidden','[]'); RAISE EXCEPTION 'audit write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: auditor tenant scope and read-only privileges';
END $$;
RESET SESSION AUTHORIZATION;
UPDATE identity.membership SET active=false WHERE tenant_id='a' AND subject='fa';
SET SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 BEGIN PERFORM ledger.pending_local('00000000-0000-0000-0000-000000000001',10); RAISE EXCEPTION 'inactive allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
UPDATE identity.membership SET active=true WHERE tenant_id='a' AND subject='fa';
SELECT 'PASS: inactive membership fail closed';
