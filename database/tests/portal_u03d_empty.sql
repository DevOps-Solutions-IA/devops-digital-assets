\set ON_ERROR_STOP on
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$
DECLARE x jsonb; h text;
BEGIN
 x:=portal.document_page(repeat('a',43),'',10);
 IF x#>>'{status}' IS DISTINCT FROM '200' OR jsonb_array_length(x#>'{body,items}') IS DISTINCT FROM 0 OR x#>>'{body,mode}' IS DISTINCT FROM 'LAB_ONLY' OR x#>>'{body,real_funds}' IS DISTINCT FROM 'false' THEN RAISE EXCEPTION 'empty document page'; END IF;
 FOREACH h IN ARRAY ARRAY['o','v','n','s'] LOOP
  IF portal.document_page(repeat(h,43),'',10)#>>'{status}' IS DISTINCT FROM '403' OR portal.order_history(repeat(h,43),1)#>>'{status}' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'role/mfa denial'; END IF;
 END LOOP;
 IF portal.document_page(repeat('f',43),'',10)#>>'{status}' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'admin denial'; END IF;
 FOREACH h IN ARRAY ARRAY['r','x','z'] LOOP
  IF portal.document_page(repeat(h,43),'',10)#>>'{status}' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'invalid handle'; END IF;
 END LOOP;
 IF portal.document_page(repeat('a',43),'bad',10)#>>'{status}' IS DISTINCT FROM '400' OR portal.document_page(repeat('a',43),'',21)#>>'{status}' IS DISTINCT FROM '400' THEN RAISE EXCEPTION 'unbounded cursor'; END IF;
 IF portal.document_get(repeat('a',43),2,'INVOICE_LAB')#>>'{status}' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'unreconciled order must not invent invoice'; END IF;
 IF portal.order_history(repeat('a',43),2)#>>'{body,status}' IS DISTINCT FROM 'REVIEW_REQUIRED' OR portal.order_history(repeat('a',43),2)#>>'{body,uncertainty}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'history uncertainty'; END IF;
 IF portal.order_history(repeat('b',43),2)#>>'{status}' IS DISTINCT FROM '404' THEN RAISE EXCEPTION 'cross tenant history'; END IF;
 BEGIN PERFORM 1 FROM financial_policy.lab_document; RAISE EXCEPTION 'raw document granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM portal.document_projection_internal('a',1,'INVOICE_LAB'); RAISE EXCEPTION 'raw helper granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS empty U03D projection: role/MFA, tenant isolation, no fabricated invoice, no raw document access';
END $$;
RESET SESSION AUTHORIZATION;
