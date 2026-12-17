\set ON_ERROR_STOP on
CREATE ROLE lab_review_a LOGIN IN ROLE dda_compliance_runtime;
INSERT INTO identity.membership VALUES ('a','ra','COMPLIANCE_REVIEWER',true);
INSERT INTO identity.db_principal VALUES ('lab_review_a','a','ra');
INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at) VALUES ('00000000-0000-0000-0000-000000000008','a','ra',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds');
INSERT INTO compliance.assessment(tenant_id,case_ref,verdict,evidence_sha256,source,asset,limit_units,observed_at,expires_at) VALUES
 ('a','case-clear','CLEAR',repeat('a',64),'SYNTHETIC_V1','USD',1000,now()-interval '1 minute',now()+interval '1 hour'),
 ('a','case-adverse','ADVERSE',repeat('b',64),'SYNTHETIC_V1','USD',1000,now()-interval '1 minute',now()+interval '1 hour'),
 ('b','case-clear','CLEAR',repeat('c',64),'SYNTHETIC_V1','USD',1000,now()-interval '1 minute',now()+interval '1 hour'),
 ('a','case-expired','CLEAR',repeat('d',64),'SYNTHETIC_V1','USD',1000,now()-interval '2 hours',now()-interval '1 hour');
SET SESSION AUTHORIZATION lab_review_a;
DO $$
DECLARE s uuid:='00000000-0000-0000-0000-000000000008';
BEGIN
 IF NOT compliance.review_assessment(s,1,'APPROVE') OR compliance.review_assessment(s,1,'APPROVE') THEN RAISE EXCEPTION 'approval replay'; END IF;
 BEGIN PERFORM compliance.review_assessment(s,1,'REJECT'); RAISE EXCEPTION 'conflicting review'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM compliance.review_assessment(s,2,'APPROVE'); RAISE EXCEPTION 'adverse approved'; EXCEPTION WHEN check_violation THEN NULL; END;
 IF NOT compliance.review_assessment(s,2,'REJECT') THEN RAISE EXCEPTION 'reject not recorded'; END IF;
 BEGIN PERFORM compliance.review_assessment(s,3,'APPROVE'); RAISE EXCEPTION 'cross tenant review'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM compliance.review_assessment(s,4,'APPROVE'); RAISE EXCEPTION 'expired approved'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN UPDATE compliance.assessment SET verdict='CLEAR'; RAISE EXCEPTION 'assessment mutation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: scoped reviewer, immutable decision, replay, adverse, expired and cross-tenant rejection';
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_fin_a;
DO $$
DECLARE s uuid:='00000000-0000-0000-0000-000000000001';
BEGIN
 IF NOT compliance.eligible(s,'case-clear','USD','1000') THEN RAISE EXCEPTION 'eligible denied'; END IF;
 IF compliance.eligible(s,'case-clear','USD','1001') OR compliance.eligible(s,'case-clear','COP','1') OR compliance.eligible(s,'case-adverse','USD','1') OR compliance.eligible(s,'case-missing','USD','1') OR compliance.eligible(s,'case-clear','USD','00') THEN RAISE EXCEPTION 'fail open'; END IF;
 BEGIN PERFORM compliance.review_assessment(s,1,'APPROVE'); RAISE EXCEPTION 'finance reviewer'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
INSERT INTO compliance.assessment(tenant_id,case_ref,verdict,evidence_sha256,source,asset,limit_units,observed_at,expires_at) VALUES ('a','case-clear','UNKNOWN',repeat('e',64),'SYNTHETIC_V1','USD',1000,now(),now()+interval '1 hour');
SET SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 IF compliance.eligible('00000000-0000-0000-0000-000000000001','case-clear','USD','1') THEN RAISE EXCEPTION 'superseded approval still eligible'; END IF;
 RAISE NOTICE 'PASS: eligibility amount/asset checks and new unknown observation invalidates previous approval';
END $$;
RESET SESSION AUTHORIZATION;
SELECT 'PASS: persistent compliance review slice';
