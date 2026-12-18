BEGIN;
-- Independent lab feeds cannot read settlement events or write journals.
CREATE ROLE dda_statement_source NOLOGIN;
CREATE TABLE settlement.feed(login_name name PRIMARY KEY,tenant_id text NOT NULL REFERENCES identity.organization,
 kind text NOT NULL CHECK(kind IN ('BANK','PROVIDER')),active boolean NOT NULL DEFAULT true);
CREATE TABLE settlement.statement_line(
 tenant_id text NOT NULL,order_id bigint NOT NULL,kind text NOT NULL CHECK(kind IN ('BANK','PROVIDER')),
 reference text NOT NULL,asset text NOT NULL REFERENCES ledger.asset_definition,
 units numeric NOT NULL CHECK(units=trunc(units) AND units BETWEEN 1 AND 18446744073709551615),
 destination text NOT NULL, status text NOT NULL,source_name name NOT NULL REFERENCES settlement.feed,
 CHECK((kind='BANK' AND status IN ('CONFIRMED','REVERSED') AND destination='FIAT')
 OR (kind='PROVIDER' AND status IN ('FINAL','REORG'))),
 PRIMARY KEY(tenant_id,order_id,kind,status),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.statement_line FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT ON settlement.feed TO dda_executor;
GRANT SELECT,INSERT ON settlement.statement_line TO dda_executor;
CREATE FUNCTION settlement.attest_line(ref text,code text,qty text,dest text,st text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text;k text;oid bigint;old settlement.statement_line%ROWTYPE;
BEGIN
 SELECT f.tenant_id,f.kind INTO t,k FROM settlement.feed f JOIN identity.organization o USING(tenant_id)
 WHERE f.login_name=session_user AND f.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'feed denied' USING ERRCODE='42501'; END IF;
 IF k='BANK' THEN SELECT order_id INTO oid FROM settlement.funding WHERE tenant_id=t AND reference=ref;
 ELSE SELECT order_id INTO oid FROM settlement.attempt WHERE tenant_id=t AND attempt_ref=ref; END IF;
 IF oid IS NULL THEN RAISE EXCEPTION 'unknown reference' USING ERRCODE='42501'; END IF;
 PERFORM settlement.lock_order(t,oid);
 IF qty IS NULL OR qty !~ '^[1-9][0-9]{0,19}$' OR dest IS NULL OR dest !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid statement' USING ERRCODE='22023'; END IF;
 SELECT * INTO old FROM settlement.statement_line WHERE tenant_id=t AND order_id=oid AND kind=k AND status=st;
 IF FOUND THEN
  IF (old.reference,old.asset,old.units,old.destination,old.source_name) IS DISTINCT FROM (ref,code,qty::numeric,dest,session_user)
  THEN RAISE EXCEPTION 'statement conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 INSERT INTO settlement.statement_line VALUES(t,oid,k,ref,code,qty::numeric,dest,st,session_user);
 RETURN true;
END $$;
ALTER FUNCTION settlement.attest_line(text,text,text,text,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.attest_line(text,text,text,text,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA settlement TO dda_statement_source;
GRANT EXECUTE ON FUNCTION settlement.attest_line(text,text,text,text,text) TO dda_statement_source;
CREATE FUNCTION settlement.require_statements() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE reversing boolean:=TG_TABLE_NAME='compensation'; matched integer;
BEGIN
 SELECT count(*) INTO matched FROM settlement.statement_line l
 JOIN settlement.funding f USING(tenant_id,order_id) JOIN settlement.attempt a USING(tenant_id,order_id)
 JOIN orders.approved_order o USING(tenant_id,order_id) JOIN orders.lab_quote q USING(tenant_id,quote_id)
 JOIN orders.quote_terms v USING(tenant_id,quote_id)
 WHERE l.tenant_id=NEW.tenant_id AND l.order_id=NEW.order_id AND (
 (l.kind='BANK' AND l.status=CASE WHEN reversing THEN 'REVERSED' ELSE 'CONFIRMED' END
 AND l.reference=f.reference AND l.asset=q.principal_asset AND l.units=q.principal_units)
 OR (l.kind='PROVIDER' AND l.status=CASE WHEN reversing THEN 'REORG' ELSE 'FINAL' END
 AND l.reference=a.attempt_ref AND l.asset=v.delivery_asset AND l.units=v.delivery_units AND l.destination=v.wallet_ref));
 IF matched<>2 OR (NOT reversing AND EXISTS(SELECT 1 FROM settlement.statement_line l
 WHERE l.tenant_id=NEW.tenant_id AND l.order_id=NEW.order_id AND l.status IN ('REVERSED','REORG')))
 THEN RAISE EXCEPTION 'independent statement review required' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION settlement.require_statements() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.require_statements() FROM PUBLIC;
CREATE TRIGGER statements BEFORE INSERT ON settlement.reconciliation FOR EACH ROW EXECUTE FUNCTION settlement.require_statements();
CREATE TRIGGER statements BEFORE INSERT ON settlement.compensation FOR EACH ROW EXECUTE FUNCTION settlement.require_statements();

-- Before any attempt, a confirmed deposit can be returned only to its originating reference.
CREATE TABLE settlement.return_event(
 tenant_id text NOT NULL,order_id bigint NOT NULL,stage text NOT NULL CHECK(stage IN ('REVIEW','AUTHORIZED','RETURNED_LAB')),
 actor text NOT NULL,bank_event_id text NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,order_id,stage),FOREIGN KEY(tenant_id,order_id) REFERENCES settlement.funding(tenant_id,order_id),
 FOREIGN KEY(tenant_id,actor) REFERENCES identity.membership(tenant_id,subject),
 FOREIGN KEY(tenant_id,bank_event_id) REFERENCES settlement.bank_event(tenant_id,event_id)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.return_event FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON settlement.return_event TO dda_executor;
CREATE FUNCTION settlement.return_lab(s uuid,oid bigint,step text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text;who text;b settlement.bank_event%ROWTYPE;old_actor text;
BEGIN
 IF step IS NULL OR step NOT IN ('REVIEW','AUTHORIZED','RETURNED_LAB') THEN RAISE EXCEPTION 'invalid stage' USING ERRCODE='22023'; END IF;
 t:=identity.authorized_scope(s,CASE WHEN step='REVIEW' THEN 'COMPLIANCE_REVIEWER' ELSE 'FINANCE_OPERATOR' END,true);
 PERFORM settlement.lock_order(t,oid);
 SELECT subject INTO STRICT who FROM identity.db_principal WHERE tenant_id=t AND login_name=session_user;
 SELECT actor INTO old_actor FROM settlement.return_event WHERE tenant_id=t AND order_id=oid AND stage=step;
 IF FOUND THEN
  IF who<>old_actor THEN RAISE EXCEPTION 'actor conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 IF EXISTS(SELECT 1 FROM settlement.attempt WHERE tenant_id=t AND order_id=oid)
 OR EXISTS(SELECT 1 FROM settlement.cancellation WHERE tenant_id=t AND order_id=oid)
 THEN RAISE EXCEPTION 'return denied' USING ERRCODE='42501'; END IF;
 SELECT e.* INTO b FROM settlement.funding f JOIN settlement.bank_event e USING(tenant_id,reference)
 WHERE f.tenant_id=t AND f.order_id=oid ORDER BY sequence DESC LIMIT 1;
 IF NOT FOUND OR b.status<>(CASE WHEN step='RETURNED_LAB' THEN 'REVERSED' ELSE 'CONFIRMED' END)
 OR NOT EXISTS(SELECT 1 FROM settlement.statement_line l WHERE l.tenant_id=t AND l.order_id=oid AND l.kind='BANK'
 AND l.status=b.status AND l.asset=b.asset AND l.units=b.units AND l.reference=b.reference)
 OR (step<>'RETURNED_LAB' AND EXISTS(SELECT 1 FROM settlement.statement_line WHERE tenant_id=t AND order_id=oid AND status='REVERSED'))
 THEN RAISE EXCEPTION 'bank mismatch' USING ERRCODE='42501'; END IF;
 IF step='AUTHORIZED' AND NOT EXISTS(SELECT 1 FROM settlement.return_event r JOIN identity.membership m ON m.tenant_id=r.tenant_id AND m.subject=r.actor
 WHERE r.tenant_id=t AND r.order_id=oid AND r.stage='REVIEW' AND r.actor<>who AND m.active AND m.role='COMPLIANCE_REVIEWER')
 THEN RAISE EXCEPTION 'review required' USING ERRCODE='42501'; END IF;
 IF step='RETURNED_LAB' AND NOT EXISTS(SELECT 1 FROM settlement.return_event WHERE tenant_id=t AND order_id=oid AND stage='AUTHORIZED')
 THEN RAISE EXCEPTION 'authorization required' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.return_event(tenant_id,order_id,stage,actor,bank_event_id) VALUES(t,oid,step,who,b.event_id);
 RETURN true;
END $$;
ALTER FUNCTION settlement.return_lab(uuid,bigint,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.return_lab(uuid,bigint,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION settlement.return_lab(uuid,bigint,text) TO dda_compliance_runtime,dda_finance_runtime;
CREATE FUNCTION settlement.block_return_conflict() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 PERFORM settlement.lock_order(NEW.tenant_id,NEW.order_id);
 IF EXISTS(SELECT 1 FROM settlement.return_event WHERE tenant_id=NEW.tenant_id AND order_id=NEW.order_id)
 OR EXISTS(SELECT 1 FROM settlement.statement_line WHERE tenant_id=NEW.tenant_id AND order_id=NEW.order_id AND status='REVERSED')
 THEN RAISE EXCEPTION 'return in progress' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION settlement.block_return_conflict() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.block_return_conflict() FROM PUBLIC;
CREATE TRIGGER return_gate BEFORE INSERT ON settlement.attempt FOR EACH ROW EXECUTE FUNCTION settlement.block_return_conflict();
CREATE TRIGGER return_gate BEFORE INSERT ON settlement.cancellation FOR EACH ROW EXECUTE FUNCTION settlement.block_return_conflict();
CREATE OR REPLACE FUNCTION orders.client_status(p_session uuid,p_order bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true); result jsonb;
BEGIN
 SELECT jsonb_build_object('order_id',o.order_id::text,'quote_id',o.quote_id,'principal_asset',q.principal_asset,'principal_units',q.principal_units::text,'delivery_asset',v.delivery_asset,'delivery_units',v.delivery_units::text,'fee_units',v.fee_units::text,'total_units',v.total_units::text,'wallet_ref',v.wallet_ref,'terms_hash',v.terms_hash,
 'status',CASE WHEN EXISTS(SELECT 1 FROM settlement.return_event u WHERE u.tenant_id=t AND u.order_id=p_order AND u.stage='RETURNED_LAB') THEN 'RETURNED_LAB'
 WHEN EXISTS(SELECT 1 FROM settlement.return_event u WHERE u.tenant_id=t AND u.order_id=p_order) THEN 'REVIEW_REQUIRED'
 WHEN cp.order_id IS NOT NULL THEN 'COMPENSATED_LAB' WHEN EXISTS(SELECT 1 FROM settlement.exception_event x WHERE x.tenant_id=t AND x.order_id=p_order) THEN 'REVIEW_REQUIRED' WHEN c.order_id IS NOT NULL THEN 'CANCELLED' WHEN r.order_id IS NOT NULL THEN 'RECONCILED_LAB' WHEN a.order_id IS NOT NULL THEN 'SIMULATION_PENDING' ELSE 'AWAITING_WALLET_AND_FUNDING' END)
 INTO result FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) JOIN orders.quote_terms v USING(tenant_id,quote_id)
 LEFT JOIN settlement.cancellation c USING(tenant_id,order_id) LEFT JOIN settlement.compensation cp USING(tenant_id,order_id)
 LEFT JOIN settlement.reconciliation r USING(tenant_id,order_id) LEFT JOIN settlement.attempt a USING(tenant_id,order_id)
 WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF; RETURN result;
END $$;
COMMIT;
