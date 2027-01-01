BEGIN;
-- Client history uses approved effective amounts. Original observations remain traceable.
-- Historical 0027 remains unchanged. No destination, reference, source or reviewer leakage.
CREATE OR REPLACE FUNCTION portal.order_history(p_handle text,p_order bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a jsonb; t text; v jsonb; statements jsonb; documents jsonb;
BEGIN
 a:=portal.document_actor(p_handle);
 IF a->>'status' IS DISTINCT FROM '200' THEN RETURN a; END IF;
 IF p_order IS NULL OR p_order<=0 THEN
  RETURN jsonb_build_object('status',400,'body',jsonb_build_object('code','INVALID_INPUT')); END IF;
 t:=a->>'tenant';
 v:=orders.client_projection_internal(t,p_order);
 IF v IS NULL THEN RETURN jsonb_build_object('status',404,'body',jsonb_build_object('code','NOT_FOUND')); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'kind',l.kind,'status',l.status,
   'asset',e.asset,'units',e.units::text,
   'original_asset',l.asset,'original_units',l.units::text,
   'corrected',(e.asset,e.units) IS DISTINCT FROM (l.asset,l.units)
  ) ORDER BY l.kind,l.status),'[]'::jsonb)
  INTO statements
  FROM settlement.statement_line l
  JOIN settlement.effective_statement e USING(tenant_id,order_id,kind,status)
  WHERE l.tenant_id=t AND l.order_id=p_order;
 SELECT coalesce(jsonb_agg(jsonb_build_object('kind',d.kind,'digest',d.digest) ORDER BY d.kind),'[]'::jsonb)
  INTO documents FROM financial_policy.lab_document d
  WHERE d.tenant_id=t AND d.order_id=p_order AND d.digest=encode(sha256(convert_to(d.body::text,'UTF8')),'hex');
 RETURN jsonb_build_object('status',200,'body',jsonb_build_object(
  'order_id',p_order::text,'status',v->>'status',
  'uncertainty',(v->>'status')='REVIEW_REQUIRED',
  'compensated',(v->>'status')='COMPENSATED_LAB' OR EXISTS(SELECT 1 FROM settlement.compensation c WHERE c.tenant_id=t AND c.order_id=p_order),
  'statements',statements,'documents',documents,'mode','LAB_ONLY','real_funds',false));
END $$;
ALTER FUNCTION portal.order_history(text,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.order_history(text,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.order_history(text,bigint) TO dda_web_runtime;
COMMIT;
