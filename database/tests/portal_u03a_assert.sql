\set ON_ERROR_STOP on
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$
DECLARE x jsonb; y jsonb; p jsonb; h text; n integer;
BEGIN
 x:=portal.overview(repeat('a',43));
 IF x#>>'{status}' IS DISTINCT FROM '200' OR x#>>'{body,approved_order_count}' IS DISTINCT FROM '2' OR x#>>'{body,can_read_orders}' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'A approver summary'; END IF;
 IF portal.overview(repeat('b',43))#>>'{body,approved_order_count}' IS DISTINCT FROM '1' OR portal.overview(repeat('e',43))#>>'{body,approved_order_count}' IS DISTINCT FROM '0' THEN RAISE EXCEPTION 'tenant summary'; END IF;
 FOREACH h IN ARRAY ARRAY['o','v','n','s'] LOOP
  IF portal.overview(repeat(h,43))#>>'{body,can_read_orders}' IS DISTINCT FROM 'false' OR portal.order_page(repeat(h,43),0,10)#>>'{status}' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'role/mfa denial'; END IF;
 END LOOP;
 IF portal.overview(repeat('f',43))#>>'{status}' IS DISTINCT FROM '403' OR portal.order_page(repeat('f',43),0,10)#>>'{status}' IS DISTINCT FROM '403' THEN RAISE EXCEPTION 'admin denial'; END IF;
 FOREACH h IN ARRAY ARRAY['r','x','z'] LOOP
  IF portal.overview(repeat(h,43))#>>'{status}' IS DISTINCT FROM '401' OR portal.order_page(repeat(h,43),0,10)#>>'{status}' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'invalid handle allowed'; END IF;
 END LOOP;
 IF portal.overview(NULL)#>>'{status}' IS DISTINCT FROM '401' OR portal.overview('bad')#>>'{status}' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'malformed handle'; END IF;
 RAISE NOTICE 'PASS: role/MFA, admin, unknown/revoked/expired/malformed handles, three tenant summaries';
 x:=portal.order_page(repeat('a',43),0,1); y:=portal.order_page(repeat('a',43),(x#>>'{body,next_before}')::bigint,1);
 IF x#>>'{body,items,0,quote_id}' IS DISTINCT FROM 'portal-a-2' OR x#>>'{body,items,0,status}' IS DISTINCT FROM 'REVIEW_REQUIRED' OR y#>>'{body,items,0,quote_id}' IS DISTINCT FROM 'portal-a-1' OR y#>>'{body,items,0,status}' IS DISTINCT FROM 'AWAITING_WALLET_AND_FUNDING' OR y#>'{body,next_before}' IS DISTINCT FROM 'null'::jsonb THEN RAISE EXCEPTION 'pagination/status'; END IF;
 IF x#>>'{body,items,0,principal_units}' IS DISTINCT FROM '20000' OR x#>>'{body,items,0,delivery_asset}' IS DISTINCT FROM 'USDT_TRON' OR x#>>'{body,items,0,total_units}' IS DISTINCT FROM '20000' THEN RAISE EXCEPTION 'amounts'; END IF;
 p:=portal.order_page(repeat('b',43),0,20);
 IF jsonb_array_length(p#>'{body,items}') IS DISTINCT FROM 1 OR p#>>'{body,items,0,quote_id}' IS DISTINCT FROM 'portal-b-1' OR p#>>'{body,items,0,principal_units}' IS DISTINCT FROM '30000' THEN RAISE EXCEPTION 'cross tenant'; END IF;
 IF jsonb_array_length(portal.order_page(repeat('a',43),1,20)#>'{body,items}') IS DISTINCT FROM 0 THEN RAISE EXCEPTION 'cursor isolation'; END IF;
 SELECT count(*) INTO n FROM jsonb_object_keys(x#>'{body,items,0}');
 IF n IS DISTINCT FROM 10 OR x#>'{body,items,0,terms_hash}' IS NOT NULL OR x#>'{body,items,0,wallet_ref}' IS NOT NULL THEN RAISE EXCEPTION 'leaked fields'; END IF;
 IF portal.order_page(repeat('a',43),0,21)#>>'{status}' IS DISTINCT FROM '400' OR portal.order_page(repeat('a',43),-1,10)#>>'{status}' IS DISTINCT FROM '400' OR portal.order_page(repeat('a',43),NULL,10)#>>'{status}' IS DISTINCT FROM '400' OR portal.order_page(repeat('a',43),0,0)#>>'{status}' IS DISTINCT FROM '400' THEN RAISE EXCEPTION 'unbounded cursor'; END IF;
 RAISE NOTICE 'PASS: ordered pagination, exact amounts, canonical review/awaiting states, isolated rows, bounded cursor, allowlisted fields';
 BEGIN PERFORM orders.client_projection_internal('b',3); RAISE EXCEPTION 'raw helper granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM orders.approved_order; RAISE EXCEPTION 'raw order granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM identity.web_session; RAISE EXCEPTION 'raw handle granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM 1 FROM ledger.journal; RAISE EXCEPTION 'raw ledger granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE orders.approved_order SET state='AWAITING_WALLET_AND_FUNDING'; RAISE EXCEPTION 'write granted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: no raw tenant helper, order, session, ledger or write privileges';
END $$;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_client_approver;
DO $$ BEGIN
 IF orders.client_status('00000000-0000-0000-0000-000000000012',2)->>'status' IS DISTINCT FROM 'REVIEW_REQUIRED' THEN RAISE EXCEPTION 'F01 status regression'; END IF;
 BEGIN PERFORM orders.client_status('00000000-0000-0000-0000-000000000012',3); RAISE EXCEPTION 'F01 cross tenant'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM orders.client_status('00000000-0000-0000-0000-000000000014',1); RAISE EXCEPTION 'F01 MFA'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS: original F01 client status, MFA and cross-tenant denial';
END $$;
RESET SESSION AUTHORIZATION;
UPDATE identity.membership SET active=false WHERE tenant_id='a' AND subject='portal-view';
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN IF portal.overview(repeat('v',43))#>>'{status}' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'inactive membership allowed'; END IF; END $$;
RESET SESSION AUTHORIZATION;
UPDATE identity.organization SET active=false WHERE tenant_id='d';
SET SESSION AUTHORIZATION lab_web_runtime;
DO $$ BEGIN IF portal.overview(repeat('e',43))#>>'{status}' IS DISTINCT FROM '401' THEN RAISE EXCEPTION 'inactive organization allowed'; END IF; END $$;
RESET SESSION AUTHORIZATION;
UPDATE identity.organization SET active=true WHERE tenant_id='d';
SELECT 'PASS: inactive member and organization fail closed';
