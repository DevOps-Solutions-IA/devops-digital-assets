BEGIN;
-- An original observation is never replaced. Its source can submit a matching
-- correction and compliance can admit it before the financial transition.
CREATE TABLE settlement.correction(
 tenant_id text NOT NULL,order_id bigint NOT NULL,kind text NOT NULL,status text NOT NULL,
 asset text NOT NULL REFERENCES ledger.asset_definition,units numeric NOT NULL,destination text NOT NULL,
 source_name name NOT NULL REFERENCES settlement.feed,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,order_id,kind,status),
 FOREIGN KEY(tenant_id,order_id,kind,status) REFERENCES settlement.statement_line
);
CREATE TABLE settlement.correction_review(
 tenant_id text NOT NULL,order_id bigint NOT NULL,kind text NOT NULL,status text NOT NULL,reviewer text NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,order_id,kind,status),
 FOREIGN KEY(tenant_id,order_id,kind,status) REFERENCES settlement.correction,
 FOREIGN KEY(tenant_id,reviewer) REFERENCES identity.membership
);
CREATE TABLE settlement.single_leg_review(
 tenant_id text NOT NULL,order_id bigint NOT NULL,kind text NOT NULL,reviewer text NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,order_id),FOREIGN KEY(tenant_id,order_id,kind) REFERENCES settlement.exception_event,
 FOREIGN KEY(tenant_id,reviewer) REFERENCES identity.membership
);
GRANT SELECT,INSERT ON settlement.correction,settlement.correction_review,settlement.single_leg_review TO dda_executor;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.correction FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.correction_review FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.single_leg_review FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();

CREATE FUNCTION settlement.correct_line(ref text,st text,code text,qty text,dest text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text;k text;oid bigint; original settlement.statement_line%ROWTYPE; expected record;
BEGIN
 SELECT f.tenant_id,f.kind INTO STRICT t,k FROM settlement.feed f JOIN identity.organization o USING(tenant_id)
 WHERE f.login_name=session_user AND f.active AND o.active;
 SELECT l.* INTO original FROM settlement.statement_line l WHERE l.tenant_id=t AND l.kind=k AND l.reference=ref AND l.status=st AND l.source_name=session_user;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown statement' USING ERRCODE='42501'; END IF;
 oid:=original.order_id;
 PERFORM settlement.lock_order(t,oid);
 SELECT CASE WHEN k='BANK' THEN q.principal_asset ELSE v.delivery_asset END AS asset,
 CASE WHEN k='BANK' THEN q.principal_units ELSE v.delivery_units END AS units,
 CASE WHEN k='BANK' THEN 'FIAT' ELSE v.wallet_ref END AS destination INTO STRICT expected
 FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) JOIN orders.quote_terms v USING(tenant_id,quote_id)
 WHERE o.tenant_id=t AND o.order_id=oid;
 IF (code,qty,dest) IS DISTINCT FROM (expected.asset,expected.units::text,expected.destination)
 OR (original.asset,original.units,original.destination) IS NOT DISTINCT FROM (expected.asset,expected.units,expected.destination)
 THEN RAISE EXCEPTION 'invalid correction' USING ERRCODE='23514'; END IF;
 INSERT INTO settlement.correction(tenant_id,order_id,kind,status,asset,units,destination,source_name)
 VALUES(t,oid,k,st,code,expected.units,dest,session_user) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
CREATE FUNCTION settlement.review_line(s uuid,oid bigint,k text,st text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'COMPLIANCE_REVIEWER',true);who text;
BEGIN
 PERFORM settlement.lock_order(t,oid);
 SELECT subject INTO STRICT who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF NOT EXISTS(SELECT 1 FROM settlement.correction c JOIN settlement.feed f ON f.login_name=c.source_name
 WHERE c.tenant_id=t AND c.order_id=oid AND c.kind=k AND c.status=st AND f.active AND f.tenant_id=t AND f.kind=k AND f.login_name<>session_user)
 THEN RAISE EXCEPTION 'correction missing' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.correction_review(tenant_id,order_id,kind,status,reviewer) VALUES(t,oid,k,st,who) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
CREATE FUNCTION settlement.hold_single_leg(s uuid,oid bigint) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'COMPLIANCE_REVIEWER',true);who text;k text;
BEGIN
 PERFORM settlement.lock_order(t,oid);
 SELECT subject INTO STRICT who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 SELECT min(kind) INTO k FROM settlement.exception_event WHERE tenant_id=t AND order_id=oid HAVING count(*)=1;
 IF k IS NULL OR NOT EXISTS(SELECT 1 FROM settlement.attempt WHERE tenant_id=t AND order_id=oid)
 THEN RAISE EXCEPTION 'single discrepancy required' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.single_leg_review(tenant_id,order_id,kind,reviewer) VALUES(t,oid,k,who) ON CONFLICT DO NOTHING;
 RETURN FOUND;
END $$;
ALTER FUNCTION settlement.correct_line(text,text,text,text,text) OWNER TO dda_executor;
ALTER FUNCTION settlement.review_line(uuid,bigint,text,text) OWNER TO dda_executor;
ALTER FUNCTION settlement.hold_single_leg(uuid,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.correct_line(text,text,text,text,text),settlement.review_line(uuid,bigint,text,text),settlement.hold_single_leg(uuid,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION settlement.correct_line(text,text,text,text,text) TO dda_statement_source;
GRANT EXECUTE ON FUNCTION settlement.review_line(uuid,bigint,text,text),settlement.hold_single_leg(uuid,bigint) TO dda_compliance_runtime;
CREATE VIEW settlement.effective_statement WITH (security_invoker=true) AS
 SELECT l.tenant_id,l.order_id,l.kind,l.status,l.reference,
 coalesce(c.asset,l.asset) AS asset,coalesce(c.units,l.units) AS units,coalesce(c.destination,l.destination) AS destination
 FROM settlement.statement_line l LEFT JOIN settlement.correction_review r USING(tenant_id,order_id,kind,status)
 LEFT JOIN settlement.correction c ON c.tenant_id=r.tenant_id AND c.order_id=r.order_id AND c.kind=r.kind AND c.status=r.status;
GRANT SELECT ON settlement.effective_statement TO dda_executor;
CREATE OR REPLACE FUNCTION settlement.require_statements() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE reversing boolean:=TG_TABLE_NAME='compensation'; matched integer;
BEGIN
 SELECT count(*) INTO matched FROM settlement.effective_statement l
 JOIN settlement.funding f USING(tenant_id,order_id) JOIN settlement.attempt a USING(tenant_id,order_id)
 JOIN orders.approved_order o USING(tenant_id,order_id) JOIN orders.lab_quote q USING(tenant_id,quote_id)
 JOIN orders.quote_terms v USING(tenant_id,quote_id)
 WHERE l.tenant_id=NEW.tenant_id AND l.order_id=NEW.order_id AND (
 (l.kind='BANK' AND l.status=CASE WHEN reversing THEN 'REVERSED' ELSE 'CONFIRMED' END
 AND l.reference=f.reference AND l.asset=q.principal_asset AND l.units=q.principal_units)
 OR (l.kind='PROVIDER' AND l.status=CASE WHEN reversing THEN 'REORG' ELSE 'FINAL' END
 AND l.reference=a.attempt_ref AND l.asset=v.delivery_asset AND l.units=v.delivery_units AND l.destination=v.wallet_ref));
 IF matched<>2 OR (NOT reversing AND EXISTS(SELECT 1 FROM settlement.effective_statement l
 WHERE l.tenant_id=NEW.tenant_id AND l.order_id=NEW.order_id AND l.status IN ('REVERSED','REORG')))
 THEN RAISE EXCEPTION 'independent statement review required' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION settlement.return_lab(s uuid,oid bigint,step text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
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
 OR NOT EXISTS(SELECT 1 FROM settlement.effective_statement l WHERE l.tenant_id=t AND l.order_id=oid AND l.kind='BANK'
 AND l.status=b.status AND l.asset=b.asset AND l.units=b.units AND l.reference=b.reference)
 OR (step<>'RETURNED_LAB' AND EXISTS(SELECT 1 FROM settlement.effective_statement WHERE tenant_id=t AND order_id=oid AND status='REVERSED'))
 THEN RAISE EXCEPTION 'bank mismatch' USING ERRCODE='42501'; END IF;
 IF step='AUTHORIZED' AND NOT EXISTS(SELECT 1 FROM settlement.return_event r JOIN identity.membership m ON m.tenant_id=r.tenant_id AND m.subject=r.actor
 WHERE r.tenant_id=t AND r.order_id=oid AND r.stage='REVIEW' AND r.actor<>who AND m.active AND m.role='COMPLIANCE_REVIEWER')
 THEN RAISE EXCEPTION 'review required' USING ERRCODE='42501'; END IF;
 IF step='RETURNED_LAB' AND NOT EXISTS(SELECT 1 FROM settlement.return_event WHERE tenant_id=t AND order_id=oid AND stage='AUTHORIZED')
 THEN RAISE EXCEPTION 'authorization required' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.return_event(tenant_id,order_id,stage,actor,bank_event_id) VALUES(t,oid,step,who,b.event_id);
 RETURN true;
END $$;
COMMIT;
