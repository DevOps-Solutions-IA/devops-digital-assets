\set ON_ERROR_STOP on
CREATE ROLE lab_source_a LOGIN IN ROLE dda_compliance_source;
INSERT INTO compliance.source_principal VALUES ('lab_source_a','a',true);
INSERT INTO orders.lab_quote VALUES
 ('a','q1','atomic-case','USD',1000,now()+interval '30 minutes'),
 ('a','q2','atomic-case','USD',1000,now()+interval '30 minutes'),
 ('a','q3','atomic-case','USD',1001,now()+interval '30 minutes'),
 ('a','q4','atomic-case','USD',1000,now()-interval '1 minute'),
 ('b','q-other','atomic-case','USD',1000,now()+interval '30 minutes');
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('atomic-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','1000',clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour') AS new_assessment \gset
DO $$ BEGIN
 BEGIN PERFORM compliance.record_synthetic('bad','{"organization":"CLEAR"}','USD','1000',now(),now()+interval '1 hour'); RAISE EXCEPTION 'incomplete source accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM compliance.review_assessment('00000000-0000-0000-0000-000000000008',1,'APPROVE'); RAISE EXCEPTION 'source may approve'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_review_a;
SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',:new_assessment,'APPROVE');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_fin_a;
DO $$
DECLARE s uuid:='00000000-0000-0000-0000-000000000001'; i bigint;
BEGIN
 i:=orders.admit_lab_intent(s,'q1','key1');
 IF orders.admit_lab_intent(s,'q1','key1')<>i THEN RAISE EXCEPTION 'replay mismatch'; END IF;
 BEGIN PERFORM orders.admit_lab_intent(s,'q2','key1'); RAISE EXCEPTION 'conflicting replay accepted'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM orders.admit_lab_intent(s,'q3','key3'); RAISE EXCEPTION 'limit accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM orders.admit_lab_intent(s,'q4','key4'); RAISE EXCEPTION 'expired accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM orders.admit_lab_intent(s,'q-other','key5'); RAISE EXCEPTION 'cross tenant accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM compliance.record_synthetic('atomic-case','{}','USD','1',now(),now()+interval '1 hour'); RAISE EXCEPTION 'finance may ingest'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('atomic-case','{"organization":"CLEAR","beneficiaries":"UNKNOWN","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','1000',clock_timestamp(),clock_timestamp()+interval '1 hour');
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 BEGIN PERFORM orders.admit_lab_intent('00000000-0000-0000-0000-000000000001','q2','key2'); RAISE EXCEPTION 'unknown supersession accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM orders.lab_intent)<>1 THEN RAISE EXCEPTION 'unexpected intent'; END IF;
 IF (SELECT count(*) FROM compliance.source_evidence)<>2 THEN RAISE EXCEPTION 'evidence loss'; END IF;
 IF EXISTS(SELECT 1 FROM compliance.source_evidence e JOIN compliance.assessment a USING(tenant_id,assessment_id) WHERE a.evidence_sha256<>encode(sha256(convert_to(e.document::text,'UTF8')),'hex')) THEN RAISE EXCEPTION 'hash mismatch'; END IF;
END $$;
SELECT 'PASS: synthetic source, evidence hash, scoped review, serialized admission, replay, limit, expiry, cross tenant and supersession';
