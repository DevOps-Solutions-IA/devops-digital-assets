BEGIN;
-- Projection and receipt commit in one transaction, including historical receipts.
CREATE TABLE ledger.local_summary(
 tenant_id text NOT NULL,event_id bigint NOT NULL,asset text NOT NULL REFERENCES ledger.asset_definition,
 debit numeric NOT NULL CHECK(debit>0),credit numeric NOT NULL CHECK(credit=debit),
 PRIMARY KEY(tenant_id,event_id,asset),FOREIGN KEY(tenant_id,event_id) REFERENCES ledger.outbox(tenant_id,event_id)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON ledger.local_summary FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON ledger.local_summary TO dda_executor;
CREATE FUNCTION ledger.consume_verified(s uuid,n integer) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'FINANCE_OPERATOR',true); x record; processed integer:=0;
BEGIN
 IF n IS NULL OR n NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid batch' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('ledger-consumer:'||t,0));
 FOR x IN SELECT e.* FROM ledger.outbox e WHERE e.tenant_id=t AND NOT EXISTS(
 SELECT 1 FROM ledger.local_summary z WHERE z.tenant_id=t AND z.event_id=e.event_id) ORDER BY e.event_id LIMIT n LOOP
  INSERT INTO ledger.local_summary SELECT t,x.event_id,p.asset,sum(p.units) FILTER(WHERE p.side='D'),sum(p.units) FILTER(WHERE p.side='C')
   FROM ledger.posting p WHERE p.tenant_id=t AND p.journal_id=x.journal_id GROUP BY p.asset;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal without postings' USING ERRCODE='23514'; END IF;
  PERFORM ledger.record_local_receipt(s,x.event_id);
  processed:=processed+1;
 END LOOP;
 RETURN processed;
END $$;
ALTER FUNCTION ledger.consume_verified(uuid,integer) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION ledger.consume_verified(uuid,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION ledger.consume_verified(uuid,integer) TO dda_finance_runtime;

-- No-value lab chain. Simulator attests to inclusion and tip, gas stays in synthetic gas units.
CREATE TABLE settlement.lab_finality(
 tenant_id text NOT NULL,attempt_ref text NOT NULL,event_id text NOT NULL,
 block_hash text NOT NULL CHECK(block_hash ~ '^[a-f0-9]{64}$'),
 inclusion bigint NOT NULL CHECK(inclusion>0),tip bigint NOT NULL CHECK(tip-inclusion>=2),
 gas_units bigint NOT NULL CHECK(gas_units BETWEEN 1 AND 30000000),
 PRIMARY KEY(tenant_id,attempt_ref),UNIQUE(tenant_id,event_id),
 FOREIGN KEY(tenant_id,event_id) REFERENCES settlement.provider_event(tenant_id,event_id),
 FOREIGN KEY(tenant_id,attempt_ref) REFERENCES settlement.attempt(tenant_id,attempt_ref)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.lab_finality FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON settlement.lab_finality TO dda_executor;
CREATE FUNCTION settlement.finalize_lab(a text,e text,seq bigint,asset_code text,amount text,w text,h text,b bigint,tip_height bigint,gas bigint)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=settlement.scope('SIMULATOR'); fresh boolean;
BEGIN
 fresh:=settlement.observe_simulation(a,e,seq,'FINAL',asset_code,amount,w);
 IF fresh THEN INSERT INTO settlement.lab_finality VALUES(t,a,e,h,b,tip_height,gas);
 ELSIF NOT EXISTS(SELECT 1 FROM settlement.lab_finality z WHERE z.tenant_id=t AND z.attempt_ref=a AND z.event_id=e
 AND z.block_hash=h AND z.inclusion=b AND z.tip=tip_height AND z.gas_units=gas)
 THEN RAISE EXCEPTION 'finality conflict' USING ERRCODE='23505'; END IF;
 RETURN fresh;
END $$;
ALTER FUNCTION settlement.finalize_lab(text,text,bigint,text,text,text,text,bigint,bigint,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.finalize_lab(text,text,bigint,text,text,text,text,bigint,bigint,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION settlement.finalize_lab(text,text,bigint,text,text,text,text,bigint,bigint,bigint) TO dda_lab_settler;
CREATE FUNCTION settlement.require_finality() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM settlement.lab_finality f JOIN settlement.attempt a USING(tenant_id,attempt_ref)
 WHERE a.tenant_id=NEW.tenant_id AND a.order_id=NEW.order_id AND f.event_id=NEW.provider_event_id)
 THEN RAISE EXCEPTION 'missing finality' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION settlement.require_finality() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.require_finality() FROM PUBLIC;
CREATE TRIGGER require_finality BEFORE INSERT ON settlement.reconciliation FOR EACH ROW EXECUTE FUNCTION settlement.require_finality();

-- Keep the single-event adapter functional, with the same verified projection.
CREATE FUNCTION ledger.project_receipt() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 INSERT INTO ledger.local_summary SELECT NEW.tenant_id,NEW.event_id,p.asset,
 sum(p.units) FILTER(WHERE p.side='D'),sum(p.units) FILTER(WHERE p.side='C')
 FROM ledger.outbox e JOIN ledger.posting p USING(tenant_id,journal_id)
 WHERE e.tenant_id=NEW.tenant_id AND e.event_id=NEW.event_id GROUP BY p.asset ON CONFLICT DO NOTHING;
 IF NOT EXISTS(SELECT 1 FROM ledger.local_summary WHERE tenant_id=NEW.tenant_id AND event_id=NEW.event_id)
 THEN RAISE EXCEPTION 'missing summary' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION ledger.project_receipt() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION ledger.project_receipt() FROM PUBLIC;
CREATE TRIGGER project_receipt AFTER INSERT ON ledger.delivery_receipt FOR EACH ROW EXECUTE FUNCTION ledger.project_receipt();
CREATE FUNCTION settlement.check_final_event() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NEW.status='FINAL' AND NOT EXISTS(SELECT 1 FROM settlement.lab_finality f WHERE f.tenant_id=NEW.tenant_id AND f.event_id=NEW.event_id AND f.attempt_ref=NEW.attempt_ref)
 THEN RAISE EXCEPTION 'finality evidence required' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION settlement.check_final_event() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION settlement.check_final_event() FROM PUBLIC;
CREATE CONSTRAINT TRIGGER final_event AFTER INSERT ON settlement.provider_event DEFERRABLE INITIALLY DEFERRED
 FOR EACH ROW EXECUTE FUNCTION settlement.check_final_event();
COMMIT;
