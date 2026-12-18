DO $$
DECLARE x jsonb; y jsonb; h text;
BEGIN
 SELECT body,digest INTO STRICT x,h FROM financial_policy.lab_document WHERE kind='INVOICE_LAB';
 SELECT body INTO STRICT y FROM financial_policy.lab_document WHERE kind='CREDIT_LAB';
 IF NOT x @> '{"asset":"USD","external_principal":"100000000","own_fee":"2100000","estimated_own_cost":"160000","iva":"399000","ica":"21000","gmf":"640","income_tax":"671426","net":"1246934","legal_invoice":false}'::jsonb
 OR y->>'reverses_digest' IS DISTINCT FROM h OR y->>'journal'=x->>'journal'
 OR (y-'kind'-'journal'-'reverses_digest') IS DISTINCT FROM (x-'kind'-'journal')
 THEN RAISE EXCEPTION 'incorrect fiscal calculation or credit'; END IF;
 IF (SELECT count(*) FROM ledger.asset_definition WHERE scale=CASE WHEN network='FIAT' THEN 2 ELSE 6 END)<>5
 OR EXISTS(SELECT 1 FROM ledger.outbox e LEFT JOIN ledger.delivery_receipt r USING(tenant_id,event_id)
 LEFT JOIN ledger.local_summary z USING(tenant_id,event_id) WHERE e.tenant_id='a' AND (z.debit IS NULL OR r.consumer IS NULL))
 THEN RAISE EXCEPTION 'registry or ledger projection mismatch'; END IF;
 BEGIN UPDATE financial_policy.lab_document SET body='{}'; RAISE EXCEPTION 'mutable invoice'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END $$;
SELECT set_config('dda.order',(SELECT order_id::text FROM settlement.reconciliation),false);
SET SESSION AUTHORIZATION lab_audit_a;
DO $$ BEGIN
 IF (SELECT count(*) FROM financial_policy.audit_documents('00000000-0000-0000-0000-000000000003',current_setting('dda.order')::bigint))<>2 THEN RAISE EXCEPTION 'audit incomplete'; END IF;
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 BEGIN PERFORM ledger.post_scoped('00000000-0000-0000-0000-000000000001','fake-fee','[{"account":"fee_receivable","side":"D","asset":"USD","units":"1"},{"account":"fee_revenue","side":"C","asset":"USD","units":"1"}]');
 RAISE EXCEPTION 'fabricated fee'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
BEGIN;
UPDATE identity.membership SET active=false WHERE tenant_id='a' AND subject='fa';
UPDATE identity.membership SET active=true WHERE tenant_id='a' AND subject='fa';
SET SESSION AUTHORIZATION lab_fin_a;
DO $$ BEGIN
 BEGIN PERFORM ledger.consume_verified('00000000-0000-0000-0000-000000000001',1);
 RAISE EXCEPTION 'resurrected session'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
SELECT 'PASS fiscal invoice and linked credit, exact taxes, restricted postings, registry, ledger receipts, monotonic revocation';
