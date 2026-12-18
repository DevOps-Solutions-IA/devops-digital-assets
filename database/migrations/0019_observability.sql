BEGIN;
CREATE SCHEMA observability;
REVOKE ALL ON SCHEMA observability FROM PUBLIC;
CREATE ROLE dda_observer NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
GRANT USAGE ON SCHEMA observability TO dda_executor,dda_observer,dda_api_resolver;
ALTER TABLE orders.order_outbox ADD CONSTRAINT order_outbox_tenant_event UNIQUE(tenant_id,event_id);
-- One durable audit entry per attempted local projection; no payload or raw error detail.
CREATE TABLE observability.delivery_attempt (
 attempt_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 kind text NOT NULL CHECK(kind IN ('orders','ledger')),
 tenant_id text NOT NULL,
 order_event bigint,
 journal_event bigint,
 outcome text NOT NULL CHECK(outcome IN ('PROJECTED','LOCK_TIMEOUT','INVARIANT','LOCAL_ERROR')),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK((kind='orders' AND order_event IS NOT NULL AND journal_event IS NULL) OR
       (kind='ledger' AND journal_event IS NOT NULL AND order_event IS NULL)),
 FOREIGN KEY(tenant_id,order_event) REFERENCES orders.order_outbox(tenant_id,event_id),
 FOREIGN KEY(tenant_id,journal_event) REFERENCES ledger.outbox(tenant_id,event_id)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON observability.delivery_attempt FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON observability.delivery_attempt TO dda_executor;
GRANT USAGE ON SEQUENCE observability.delivery_attempt_attempt_id_seq TO dda_executor;
CREATE INDEX attempt_order ON observability.delivery_attempt(tenant_id,order_event,attempt_id DESC);
CREATE INDEX attempt_ledger ON observability.delivery_attempt(tenant_id,journal_event,attempt_id DESC);
-- The prior consumers now share this one serialized, tenant-scoped implementation.
CREATE FUNCTION observability.consume(s uuid, k text, n integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'FINANCE_OPERATOR',true); x record; result text; processed integer:=0; state text;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 IF k IS NULL OR k NOT IN ('orders','ledger') OR n IS NULL OR n NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid batch' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(CASE WHEN k='ledger' THEN 'ledger-consumer:' ELSE 'orders-consumer:' END||t,0));
 IF identity.authorized_scope(s,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
 FOR x IN
  SELECT e.event_id,e.order_id AS related FROM orders.order_outbox e
    WHERE k='orders' AND e.tenant_id=t AND NOT EXISTS(SELECT 1 FROM orders.local_projection p WHERE p.tenant_id=t AND p.event_id=e.event_id)
  UNION ALL
  SELECT e.event_id,e.journal_id FROM ledger.outbox e
    WHERE k='ledger' AND e.tenant_id=t AND NOT EXISTS(SELECT 1 FROM ledger.local_summary p WHERE p.tenant_id=t AND p.event_id=e.event_id)
  ORDER BY event_id LIMIT n
 LOOP
  IF identity.authorized_scope(s,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
  result:='PROJECTED';
  BEGIN
   IF k='orders' THEN
    INSERT INTO orders.local_projection(tenant_id,order_id,event_id) VALUES(t,x.related,x.event_id);
   ELSE
    INSERT INTO ledger.local_summary SELECT t,x.event_id,p.asset,sum(p.units) FILTER(WHERE p.side='D'),sum(p.units) FILTER(WHERE p.side='C')
      FROM ledger.posting p WHERE p.tenant_id=t AND p.journal_id=x.related GROUP BY p.asset;
    IF NOT FOUND THEN RAISE EXCEPTION 'journal without postings' USING ERRCODE='23514'; END IF;
    PERFORM ledger.record_local_receipt(s,x.event_id);
   END IF;
  EXCEPTION WHEN insufficient_privilege OR invalid_authorization_specification THEN RAISE;
   WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS state=RETURNED_SQLSTATE;
    result:=CASE WHEN state='55P03' THEN 'LOCK_TIMEOUT' WHEN left(state,2)='23' THEN 'INVARIANT' ELSE 'LOCAL_ERROR' END;
  END;
  IF identity.authorized_scope(s,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
  INSERT INTO observability.delivery_attempt(kind,tenant_id,order_event,journal_event,outcome)
   VALUES(k,t,CASE WHEN k='orders' THEN x.event_id END,CASE WHEN k='ledger' THEN x.event_id END,result);
  IF identity.authorized_scope(s,'FINANCE_OPERATOR',true) IS DISTINCT FROM t THEN RAISE EXCEPTION 'scope changed' USING ERRCODE='42501'; END IF;
  -- One failed event stops its ordered batch. Retry is explicit and never executes funds.
  IF result<>'PROJECTED' THEN RETURN processed; END IF;
  processed:=processed+1;
 END LOOP;
 RETURN processed;
END $$;
ALTER FUNCTION observability.consume(uuid,text,integer) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION observability.consume(uuid,text,integer) FROM PUBLIC;
CREATE OR REPLACE FUNCTION orders.consume_local(p_session uuid,p_limit integer) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT observability.consume(p_session,'orders',p_limit)
$$;
CREATE OR REPLACE FUNCTION ledger.consume_verified(s uuid,n integer) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT observability.consume(s,'ledger',n)
$$;
-- Observer receives only aggregate numbers, not identifiers or business payloads.
CREATE FUNCTION observability.snapshot() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 WITH pending AS (
  SELECT 'orders'::text AS kind,e.tenant_id,e.event_id,e.created_at
  FROM orders.order_outbox e WHERE NOT EXISTS(SELECT 1 FROM orders.local_projection p WHERE p.tenant_id=e.tenant_id AND p.event_id=e.event_id)
  UNION ALL
  SELECT 'ledger',e.tenant_id,e.event_id,e.created_at
  FROM ledger.outbox e WHERE NOT EXISTS(SELECT 1 FROM ledger.local_summary p WHERE p.tenant_id=e.tenant_id AND p.event_id=e.event_id)
 ), kinds(kind) AS (VALUES ('orders'),('ledger'))
 SELECT jsonb_object_agg(k.kind,jsonb_build_object(
  'pending',(SELECT count(*) FROM pending p WHERE p.kind=k.kind),
  'failed_pending',(SELECT count(*) FROM pending p WHERE p.kind=k.kind AND EXISTS(SELECT 1 FROM observability.delivery_attempt a WHERE a.kind=p.kind AND a.tenant_id=p.tenant_id AND coalesce(a.order_event,a.journal_event)=p.event_id AND a.outcome<>'PROJECTED')),
  'failed_attempts',(SELECT count(*) FROM observability.delivery_attempt a WHERE a.kind=k.kind AND a.outcome<>'PROJECTED'),
  'projected_attempts',(SELECT count(*) FROM observability.delivery_attempt a WHERE a.kind=k.kind AND a.outcome='PROJECTED'),
  'oldest_seconds',coalesce((SELECT greatest(0,floor(extract(epoch FROM clock_timestamp()-min(p.created_at)))::bigint) FROM pending p WHERE p.kind=k.kind),0)
 )) FROM kinds k
$$;
ALTER FUNCTION observability.snapshot() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION observability.snapshot() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION observability.snapshot() TO dda_observer;
CREATE FUNCTION observability.api_ready() RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT to_regclass('observability.delivery_attempt') IS NOT NULL
 AND to_regclass('institutional.quota') IS NOT NULL AND to_regclass('identity.auth_session') IS NOT NULL
 AND to_regclass('orders.order_outbox') IS NOT NULL AND to_regclass('ledger.outbox') IS NOT NULL
 AND to_regprocedure('institutional.authorize(uuid)') IS NOT NULL
$$;
ALTER FUNCTION observability.api_ready() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION observability.api_ready() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION observability.api_ready() TO dda_api_resolver;
COMMIT;
