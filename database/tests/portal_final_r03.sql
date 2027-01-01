\set ON_ERROR_STOP on
-- R03: client history must project approved effective amounts and keep original trace.
SELECT set_config('dda.r03_order',(SELECT order_id::text FROM orders.approved_order WHERE tenant_id='a' AND quote_id='portal-a-1'),false);
INSERT INTO settlement.statement_line(tenant_id,order_id,kind,reference,asset,units,destination,status,source_name)
SELECT 'a', current_setting('dda.r03_order')::bigint, 'BANK', 'r03-bank', 'USD', 1, 'FIAT', 'CONFIRMED', 'lab_bank_statement'
WHERE NOT EXISTS (SELECT 1 FROM settlement.statement_line WHERE tenant_id='a' AND order_id=current_setting('dda.r03_order')::bigint AND kind='BANK' AND status='CONFIRMED');
INSERT INTO settlement.correction(tenant_id,order_id,kind,status,asset,units,destination,source_name)
SELECT 'a', current_setting('dda.r03_order')::bigint, 'BANK', 'CONFIRMED', q.principal_asset, q.principal_units, 'FIAT', 'lab_bank_statement'
FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id)
WHERE o.tenant_id='a' AND o.order_id=current_setting('dda.r03_order')::bigint
ON CONFLICT DO NOTHING;
INSERT INTO settlement.correction_review(tenant_id,order_id,kind,status,reviewer)
VALUES ('a', current_setting('dda.r03_order')::bigint, 'BANK', 'CONFIRMED', 'ra')
ON CONFLICT DO NOTHING;
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$
DECLARE oid bigint:=current_setting('dda.r03_order')::bigint; hist jsonb; line jsonb; dumped text;
BEGIN
 hist:=portal.order_history(repeat('a',43),oid);
 IF hist#>>'{status}' IS DISTINCT FROM '200' THEN RAISE EXCEPTION 'history denied'; END IF;
 line:=hist#>'{body,statements,0}';
 IF line->>'units' IS DISTINCT FROM '10000' OR line->>'original_units' IS DISTINCT FROM '1' OR line->>'corrected' IS DISTINCT FROM 'true' THEN
  RAISE EXCEPTION 'effective history amounts %', hist;
 END IF;
 dumped:=hist::text;
 IF dumped LIKE '%source_name%' OR dumped LIKE '%destination%' OR dumped LIKE '%reference%' OR dumped LIKE '%reviewer%' THEN RAISE EXCEPTION 'history leak'; END IF;
 IF portal.order_history(repeat('b',43),oid)#>>'{status}' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'cross tenant history'; END IF;
 RAISE NOTICE 'PASS R03 effective amounts, original trace and tenant isolation';
END $$;
RESET SESSION AUTHORIZATION;
