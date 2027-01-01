BEGIN;
-- Client-safe documents and order history. Never project auditor cost, route, journal or tax internals.
CREATE FUNCTION portal.document_actor(p_handle text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c jsonb;
BEGIN
 c:=identity.web_context(p_handle);
 IF c IS NULL THEN RETURN jsonb_build_object('status',401,'body',jsonb_build_object('code','UNAUTHENTICATED')); END IF;
 IF c->>'role' IS DISTINCT FROM 'CLIENT_APPROVER' OR c->>'mfa' IS DISTINCT FROM 'true' THEN
  RETURN jsonb_build_object('status',403,'body',jsonb_build_object('code','FORBIDDEN')); END IF;
 RETURN jsonb_build_object('status',200,'tenant',c->>'tenant');
END $$;
ALTER FUNCTION portal.document_actor(text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.document_actor(text) FROM PUBLIC;

CREATE FUNCTION portal.document_projection_internal(t text,p_order bigint,p_kind text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE d financial_policy.lab_document%ROWTYPE; v jsonb; status text;
BEGIN
 SELECT * INTO d FROM financial_policy.lab_document WHERE tenant_id=t AND order_id=p_order AND kind=p_kind
  AND digest=encode(sha256(convert_to(body::text,'UTF8')),'hex');
 IF NOT FOUND THEN RETURN NULL; END IF;
 v:=orders.client_projection_internal(t,p_order);
 IF v IS NULL THEN RETURN NULL; END IF;
 status:=v->>'status';
 RETURN jsonb_build_object(
  'order_id',p_order::text,'kind',d.kind,'digest',d.digest,'legal_invoice',false,
  'status',status,'asset',d.body->>'asset',
  'principal_units',d.body->>'external_principal','fee_units',d.body->>'own_fee','iva_units',d.body->>'iva',
  'rounding',d.body->>'rounding',
  'reverses_digest',CASE WHEN d.kind='CREDIT_LAB' THEN d.body->>'reverses_digest' ELSE NULL END,
  'mode','LAB_ONLY','real_funds',false);
END $$;
ALTER FUNCTION portal.document_projection_internal(text,bigint,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION portal.document_projection_internal(text,bigint,text) FROM PUBLIC;

CREATE FUNCTION portal.document_page(p_handle text,p_before text,p_limit integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a jsonb; t text; payload jsonb; b_order bigint:=0; b_kind text:='';
BEGIN
 a:=portal.document_actor(p_handle);
 IF a->>'status' IS DISTINCT FROM '200' THEN RETURN a; END IF;
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 20 OR p_before IS NULL THEN
  RETURN jsonb_build_object('status',400,'body',jsonb_build_object('code','INVALID_INPUT')); END IF;
 IF p_before<>'' THEN
  IF p_before !~ '^[1-9][0-9]{0,18}:(INVOICE_LAB|CREDIT_LAB)$' THEN
   RETURN jsonb_build_object('status',400,'body',jsonb_build_object('code','INVALID_INPUT')); END IF;
  b_order:=split_part(p_before,':',1)::bigint; b_kind:=split_part(p_before,':',2);
 END IF;
 t:=a->>'tenant';
 WITH ids AS MATERIALIZED (
  SELECT d.order_id,d.kind FROM financial_policy.lab_document d
  WHERE d.tenant_id=t AND d.digest=encode(sha256(convert_to(d.body::text,'UTF8')),'hex')
   AND (p_before='' OR (d.order_id,d.kind)<(b_order,b_kind))
  ORDER BY d.order_id DESC,d.kind DESC LIMIT p_limit+1
 ), visible AS MATERIALIZED (
  SELECT order_id,kind,portal.document_projection_internal(t,order_id,kind) AS v
  FROM (SELECT * FROM ids ORDER BY order_id DESC,kind DESC LIMIT p_limit) z
 )
 SELECT jsonb_build_object(
  'items',coalesce(jsonb_agg(jsonb_build_object(
   'order_id',v->'order_id','kind',v->'kind','digest',v->'digest','legal_invoice',false,
   'status',v->'status','asset',v->'asset','principal_units',v->'principal_units',
   'fee_units',v->'fee_units','iva_units',v->'iva_units'
  ) ORDER BY order_id DESC,kind DESC),'[]'::jsonb),
  'next_before',CASE WHEN (SELECT count(*) FROM ids)>p_limit THEN (SELECT order_id::text||':'||kind FROM visible ORDER BY order_id ASC, kind ASC LIMIT 1) ELSE NULL END,
  'mode','LAB_ONLY','real_funds',false)
 INTO payload FROM visible;
 RETURN jsonb_build_object('status',200,'body',payload);
END $$;
ALTER FUNCTION portal.document_page(text,text,integer) OWNER TO dda_executor;

CREATE FUNCTION portal.document_get(p_handle text,p_order bigint,p_kind text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a jsonb; t text; v jsonb;
BEGIN
 a:=portal.document_actor(p_handle);
 IF a->>'status' IS DISTINCT FROM '200' THEN RETURN a; END IF;
 IF p_order IS NULL OR p_order<=0 OR p_kind IS NULL OR p_kind NOT IN ('INVOICE_LAB','CREDIT_LAB') THEN
  RETURN jsonb_build_object('status',400,'body',jsonb_build_object('code','INVALID_INPUT')); END IF;
 t:=a->>'tenant';
 IF NOT EXISTS(SELECT 1 FROM orders.approved_order WHERE tenant_id=t AND order_id=p_order) THEN
  RETURN jsonb_build_object('status',404,'body',jsonb_build_object('code','NOT_FOUND')); END IF;
 v:=portal.document_projection_internal(t,p_order,p_kind);
 IF v IS NULL THEN RETURN jsonb_build_object('status',404,'body',jsonb_build_object('code','NOT_FOUND')); END IF;
 RETURN jsonb_build_object('status',200,'body',v);
END $$;
ALTER FUNCTION portal.document_get(text,bigint,text) OWNER TO dda_executor;

CREATE FUNCTION portal.order_history(p_handle text,p_order bigint) RETURNS jsonb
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
 SELECT coalesce(jsonb_agg(jsonb_build_object('kind',l.kind,'status',l.status,'asset',l.asset,'units',l.units::text) ORDER BY l.kind,l.status),'[]'::jsonb)
  INTO statements FROM settlement.statement_line l WHERE l.tenant_id=t AND l.order_id=p_order;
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

REVOKE ALL ON FUNCTION portal.document_page(text,text,integer),portal.document_get(text,bigint,text),portal.order_history(text,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.document_page(text,text,integer),portal.document_get(text,bigint,text),portal.order_history(text,bigint) TO dda_web_runtime;
COMMIT;
