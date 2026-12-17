\set ON_ERROR_STOP on
INSERT INTO orders.lab_quote VALUES ('a','q-race','race-case','USD',1000,now()+interval '30 minutes');
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('race-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','1000',clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour') AS race_assessment \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_review_a;
SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',:race_assessment,'APPROVE');
RESET SESSION AUTHORIZATION;
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 BEGIN PERFORM orders.admit_lab_intent('00000000-0000-0000-0000-000000000001','q-race','race-iso'); RAISE EXCEPTION 'repeatable read accepted'; EXCEPTION WHEN invalid_transaction_state THEN NULL; END;
END $$;
ROLLBACK;
SELECT 'PASS: stale-snapshot isolation rejected';
