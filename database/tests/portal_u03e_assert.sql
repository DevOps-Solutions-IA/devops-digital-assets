\set ON_ERROR_STOP on
-- U03E: current funding snapshot, document pagination, tenant isolation. No bank observation leak.
SELECT set_config('dda.u03e_doc_order',(SELECT order_id::text FROM settlement.reconciliation WHERE tenant_id='a'),false);
SELECT set_config('dda.u03e_fund_order',(SELECT order_id::text FROM orders.approved_order WHERE tenant_id='a' AND quote_id='portal-a-1'),false);
UPDATE identity.auth_session SET mfa_verified_at=clock_timestamp()
 WHERE session_id IN ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000013');
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$
DECLARE
  fund_oid bigint:=current_setting('dda.u03e_fund_order')::bigint;
  doc_oid bigint:=current_setting('dda.u03e_doc_order')::bigint;
  first jsonb; second jsonb; fund jsonb; dumped text;
BEGIN
 first:=portal.document_page(repeat('a',43),'',1);
 IF first#>>'{status}' IS DISTINCT FROM '200' OR jsonb_array_length(first#>'{body,items}')<>1 THEN RAISE EXCEPTION 'document page size'; END IF;
 IF first#>>'{body,next_before}' IS NULL THEN RAISE EXCEPTION 'document pagination missing'; END IF;
 second:=portal.document_page(repeat('a',43),first#>>'{body,next_before}',1);
 IF second#>>'{status}' IS DISTINCT FROM '200' OR jsonb_array_length(second#>'{body,items}')<>1 THEN RAISE EXCEPTION 'document next page'; END IF;
 IF first#>'{body,items,0}' = second#>'{body,items,0}' THEN RAISE EXCEPTION 'document page repeated'; END IF;
 IF portal.document_page(repeat('b',43),'',1)#>'{body,items}' IS DISTINCT FROM '[]'::jsonb THEN RAISE EXCEPTION 'cross tenant documents'; END IF;
 IF portal.order_history(repeat('a',43),doc_oid)#>>'{status}' IS DISTINCT FROM '200' THEN RAISE EXCEPTION 'history'; END IF;
 IF portal.order_history(repeat('b',43),doc_oid)#>>'{status}' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'cross tenant history'; END IF;
 BEGIN PERFORM 1 FROM settlement.bank_event; RAISE EXCEPTION 'raw bank granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.funding_instruction(repeat('a',43),fund_oid); RAISE EXCEPTION 'web runtime funding'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS U03E document pagination, history and tenant isolation';
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_portal_wallet_verifier;
DO $$
DECLARE fund_oid bigint:=current_setting('dda.u03e_fund_order')::bigint; fund jsonb; dumped text;
BEGIN
 fund:=portal.funding_instruction(repeat('a',43),fund_oid);
 dumped:=fund::text;
 IF dumped LIKE '%observed_at%' OR dumped LIKE '%bank_event%' OR dumped LIKE '%account%' THEN RAISE EXCEPTION 'bank observation leak'; END IF;
 IF fund->>'transfer_allowed' IS DISTINCT FROM 'false' OR fund->>'mode' IS DISTINCT FROM 'LAB_ONLY' THEN RAISE EXCEPTION 'funding mode'; END IF;
 BEGIN PERFORM 1 FROM settlement.bank_event; RAISE EXCEPTION 'verifier raw bank'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS U03E current funding snapshot without bank observations';
END $$;
RESET SESSION AUTHORIZATION;
