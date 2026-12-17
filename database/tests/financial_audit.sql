\set ON_ERROR_STOP on
SELECT order_id AS oid FROM settlement.reconciliation WHERE tenant_id='a' \gset
SET SESSION AUTHORIZATION lab_audit_a;
SELECT settlement.audit_reconciliation('00000000-0000-0000-0000-000000000003',:oid)->>'result'='ORIGINAL_MATCH_COMPENSATED' AND (settlement.audit_reconciliation('00000000-0000-0000-0000-000000000003',:oid)->>'compensation_match')::boolean AS verified \gset
\if :verified
\else
\quit 1
\endif
SELECT orders.read_route_evidence('00000000-0000-0000-0000-000000000003','order-q1')->'document'->>'cost_units'='160000' AS cost_ok \gset
\if :cost_ok
\else
\quit 1
\endif
SELECT orders.read_route_evidence('00000000-0000-0000-0000-000000000003','order-q1')->'document'->>'expected_numerator'='16490000000' AS expected_ok \gset
\if :expected_ok
\else
\quit 1
\endif
RESET SESSION AUTHORIZATION;
SELECT set_config('dda.test.audit_order',:'oid',false);
SET SESSION AUTHORIZATION lab_quote_source;
DO $$ BEGIN
 BEGIN PERFORM orders.publish_quote('bypass-q','order-case','lab-wallet','USD','100000000','USDT_TRON','1000000000000','2100000','102100000',210,1,extract(epoch FROM clock_timestamp())::bigint+180); RAISE EXCEPTION 'unaudited quote allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM orders.publish_audited_quote('invalid-q','order-case','lab-wallet','USD','100000000','USDT_TRON','1000000000000','2100000','102100000',210,1,extract(epoch FROM clock_timestamp())::bigint+180,'{}'); RAISE EXCEPTION 'invalid evidence accepted'; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN IF EXISTS(SELECT 1 FROM orders.lab_quote WHERE quote_id IN('bypass-q','invalid-q')) THEN RAISE EXCEPTION 'non-atomic quote publication'; END IF; END $$;
SET SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 BEGIN PERFORM settlement.audit_reconciliation('00000000-0000-0000-0000-000000000001',current_setting('dda.test.audit_order')::bigint); RAISE EXCEPTION 'finance audit allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_client_approver;
DO $$ BEGIN
 BEGIN PERFORM orders.read_route_evidence('00000000-0000-0000-0000-000000000012','order-q1'); RAISE EXCEPTION 'customer route disclosure'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
DO $$ BEGIN
 IF (SELECT count(*) FROM orders.route_evidence)<>5 THEN RAISE EXCEPTION 'route count'; END IF;
 BEGIN UPDATE orders.route_evidence SET document='{}'; RAISE EXCEPTION 'mutable route'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END $$;
SELECT 'PASS: immutable RFQ provenance and separate-role original journal reconciliation; compensated status preserved; private costs denied to customer';
