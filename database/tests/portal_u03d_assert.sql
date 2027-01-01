\set ON_ERROR_STOP on
SELECT set_config('dda.u03d_order',(SELECT order_id::text FROM settlement.reconciliation WHERE tenant_id='a'),false);
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$
DECLARE oid bigint:=current_setting('dda.u03d_order')::bigint; page jsonb; inv jsonb; cred jsonb; hist jsonb; dumped text;
BEGIN
 page:=portal.document_page(repeat('a',43),'',10);
 IF page#>>'{status}' IS DISTINCT FROM '200' OR jsonb_array_length(page#>'{body,items}')<2 THEN RAISE EXCEPTION 'real invoice page'; END IF;
 inv:=portal.document_get(repeat('a',43),oid,'INVOICE_LAB');
 cred:=portal.document_get(repeat('a',43),oid,'CREDIT_LAB');
 IF inv#>>'{status}' IS DISTINCT FROM '200' OR cred#>>'{status}' IS DISTINCT FROM '200' THEN RAISE EXCEPTION 'authorized download'; END IF;
 IF inv#>>'{body,principal_units}' IS DISTINCT FROM '100000000' OR inv#>>'{body,fee_units}' IS DISTINCT FROM '2100000' OR inv#>>'{body,iva_units}' IS DISTINCT FROM '399000' OR inv#>>'{body,legal_invoice}' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'client amounts'; END IF;
 IF cred#>>'{body,reverses_digest}' IS DISTINCT FROM inv#>>'{body,digest}' THEN RAISE EXCEPTION 'credit link'; END IF;
 dumped:=inv::text||cred::text||page::text;
 IF dumped LIKE '%estimated_own_cost%' OR dumped LIKE '%income_tax%' OR dumped LIKE '%"net"%' OR dumped LIKE '%"route"%' OR dumped LIKE '%"journal"%' OR dumped LIKE '%"ica"%' OR dumped LIKE '%"gmf"%' OR dumped LIKE '%terms%' THEN RAISE EXCEPTION 'private fiscal leak'; END IF;
 hist:=portal.order_history(repeat('a',43),oid);
 IF hist#>>'{status}' IS DISTINCT FROM '200' OR hist#>>'{body,compensated}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'compensation history'; END IF;
 IF jsonb_array_length(hist#>'{body,statements}')<2 OR jsonb_array_length(hist#>'{body,documents}')<>2 THEN RAISE EXCEPTION 'history statements/documents'; END IF;
 IF hist::text LIKE '%source_name%' OR hist::text LIKE '%destination%' OR hist::text LIKE '%reference%' THEN RAISE EXCEPTION 'statement leak'; END IF;
 IF portal.document_get(repeat('b',43),oid,'INVOICE_LAB')#>>'{status}' IS DISTINCT FROM '404' OR portal.document_page(repeat('b',43),'',10)#>'{body,items}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'cross tenant documents'; END IF;
 IF portal.document_page(repeat('o',43),'',10)#>>'{status}' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'operator documents'; END IF;
 BEGIN PERFORM 1 FROM financial_policy.lab_document; RAISE EXCEPTION 'raw document granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM ledger.journal; RAISE EXCEPTION 'raw ledger granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS authentic U03D invoice/credit projection, compensation history, tenant isolation, no private fiscal fields';
END $$;
RESET SESSION AUTHORIZATION;
