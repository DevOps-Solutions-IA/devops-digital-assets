BEGIN;
-- Share canonical F01 lifecycle projection without granting tenant-selectable access.
CREATE FUNCTION orders.client_projection_internal(t text,p_order bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE result jsonb;
BEGIN
 SELECT jsonb_build_object('order_id',o.order_id::text,'quote_id',o.quote_id,'principal_asset',q.principal_asset,'principal_units',q.principal_units::text,'delivery_asset',v.delivery_asset,'delivery_units',v.delivery_units::text,'fee_units',v.fee_units::text,'total_units',v.total_units::text,'wallet_ref',v.wallet_ref,'terms_hash',v.terms_hash,
 'status',CASE WHEN EXISTS(SELECT 1 FROM settlement.return_event u WHERE u.tenant_id=t AND u.order_id=p_order AND u.stage='RETURNED_LAB') THEN 'RETURNED_LAB'
 WHEN EXISTS(SELECT 1 FROM settlement.return_event u WHERE u.tenant_id=t AND u.order_id=p_order) THEN 'REVIEW_REQUIRED'
 WHEN cp.order_id IS NOT NULL THEN 'COMPENSATED_LAB' WHEN settlement.adverse_statement(t,p_order) OR EXISTS(SELECT 1 FROM settlement.exception_event x WHERE x.tenant_id=t AND x.order_id=p_order) THEN 'REVIEW_REQUIRED' WHEN c.order_id IS NOT NULL THEN 'CANCELLED' WHEN r.order_id IS NOT NULL THEN 'RECONCILED_LAB' WHEN a.order_id IS NOT NULL THEN 'SIMULATION_PENDING' ELSE 'AWAITING_WALLET_AND_FUNDING' END)
 INTO result FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) JOIN orders.quote_terms v USING(tenant_id,quote_id)
 LEFT JOIN settlement.cancellation c USING(tenant_id,order_id) LEFT JOIN settlement.compensation cp USING(tenant_id,order_id)
 LEFT JOIN settlement.reconciliation r USING(tenant_id,order_id) LEFT JOIN settlement.attempt a USING(tenant_id,order_id)
 WHERE o.tenant_id=t AND o.order_id=p_order;
 RETURN result;
END $$;
ALTER FUNCTION orders.client_projection_internal(text,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION orders.client_projection_internal(text,bigint) FROM PUBLIC;
-- Preserve exact F01 signature, ACL, role/MFA requirement and denial.
CREATE OR REPLACE FUNCTION orders.client_status(p_session uuid,p_order bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true); result jsonb;
BEGIN
 result:=orders.client_projection_internal(t,p_order);
 IF result IS NULL THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF;
 RETURN result;
END $$;
CREATE SCHEMA portal;
REVOKE ALL ON SCHEMA portal FROM PUBLIC;
GRANT USAGE ON SCHEMA portal TO dda_executor,dda_web_runtime;
-- All active client roles may read their own aggregate approved-order count.
CREATE FUNCTION portal.overview(p_handle text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb; t text; total text;
BEGIN
 c:=identity.web_context(p_handle);
 IF c IS NULL THEN RETURN jsonb_build_object('status',401,'body',jsonb_build_object('code','UNAUTHENTICATED')); END IF;
 IF c->>'client' IS DISTINCT FROM 'true' THEN RETURN jsonb_build_object('status',403,'body',jsonb_build_object('code','FORBIDDEN')); END IF;
 t:=c->>'tenant';
 SELECT count(*)::text INTO total FROM orders.approved_order WHERE tenant_id=t;
 RETURN jsonb_build_object('status',200,'body',jsonb_build_object('approved_order_count',total,'can_read_orders',c->>'role'='CLIENT_APPROVER' AND c->>'mfa'='true','mode','LAB_ONLY','real_funds',false));
END $$;
ALTER FUNCTION portal.overview(text) OWNER TO dda_executor;
-- Detailed orders retain F01 approver/fresh MFA permission and bounded keyset pagination.
CREATE FUNCTION portal.order_page(p_handle text,p_before bigint,p_limit integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb; t text; payload jsonb;
BEGIN
 c:=identity.web_context(p_handle);
 IF c IS NULL THEN RETURN jsonb_build_object('status',401,'body',jsonb_build_object('code','UNAUTHENTICATED')); END IF;
 IF c->>'role' IS DISTINCT FROM 'CLIENT_APPROVER' OR c->>'mfa' IS DISTINCT FROM 'true' THEN
  RETURN jsonb_build_object('status',403,'body',jsonb_build_object('code','FORBIDDEN')); END IF;
 IF p_before IS NULL OR p_before<0 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 THEN
  RETURN jsonb_build_object('status',400,'body',jsonb_build_object('code','INVALID_INPUT')); END IF;
 t:=c->>'tenant';
 WITH ids AS MATERIALIZED (
  SELECT order_id,approved_at FROM orders.approved_order WHERE tenant_id=t AND (p_before=0 OR order_id<p_before)
   ORDER BY order_id DESC LIMIT p_limit+1
 ), visible AS MATERIALIZED (
  SELECT order_id,approved_at,orders.client_projection_internal(t,order_id) AS v
  FROM (SELECT * FROM ids ORDER BY order_id DESC LIMIT p_limit) z
 )
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(jsonb_build_object(
  'order_id',v->'order_id','quote_id',v->'quote_id','approved_at',floor(extract(epoch FROM approved_at))::bigint,
  'principal_asset',v->'principal_asset','principal_units',v->'principal_units',
  'delivery_asset',v->'delivery_asset','delivery_units',v->'delivery_units',
  'fee_units',v->'fee_units','total_units',v->'total_units','status',v->'status'
 ) ORDER BY order_id DESC),'[]'::jsonb),
 'next_before',CASE WHEN (SELECT count(*) FROM ids)>p_limit THEN min(order_id)::text ELSE NULL END)
 INTO payload FROM visible;
 RETURN jsonb_build_object('status',200,'body',payload);
END $$;
ALTER FUNCTION portal.order_page(text,bigint,integer) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.overview(text),portal.order_page(text,bigint,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.overview(text),portal.order_page(text,bigint,integer) TO dda_web_runtime;
COMMIT;
