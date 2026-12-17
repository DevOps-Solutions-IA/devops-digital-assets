BEGIN;
CREATE TABLE settlement.cancellation (
 tenant_id text NOT NULL,order_id bigint NOT NULL,actor text NOT NULL,reason text NOT NULL CHECK(reason IN ('CLIENT_REQUEST','QUOTE_EXPIRED')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant_id,order_id),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id),
 FOREIGN KEY(tenant_id,actor) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TABLE settlement.compensation_review (
 tenant_id text NOT NULL,order_id bigint NOT NULL,reviewer text NOT NULL,original_journal bigint NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant_id,order_id),
 FOREIGN KEY(tenant_id,order_id) REFERENCES settlement.reconciliation(tenant_id,order_id),
 FOREIGN KEY(tenant_id,reviewer) REFERENCES identity.membership(tenant_id,subject),
 FOREIGN KEY(tenant_id,original_journal) REFERENCES ledger.journal(tenant_id,journal_id)
);
CREATE TABLE settlement.compensation (
 tenant_id text NOT NULL,order_id bigint NOT NULL,actor text NOT NULL,journal_id bigint NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant_id,order_id),UNIQUE(tenant_id,journal_id),
 FOREIGN KEY(tenant_id,order_id) REFERENCES settlement.compensation_review(tenant_id,order_id),
 FOREIGN KEY(tenant_id,actor) REFERENCES identity.membership(tenant_id,subject),
 FOREIGN KEY(tenant_id,journal_id) REFERENCES ledger.journal(tenant_id,journal_id)
);
ALTER TABLE orders.order_outbox ADD CONSTRAINT order_outbox_scope_event UNIQUE(tenant_id,order_id,event_id);
CREATE TABLE orders.local_projection (
 tenant_id text NOT NULL,order_id bigint NOT NULL,event_id bigint NOT NULL UNIQUE,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),PRIMARY KEY(tenant_id,order_id),
 FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id),
 FOREIGN KEY(tenant_id,order_id,event_id) REFERENCES orders.order_outbox(tenant_id,order_id,event_id)
);
DO $$ DECLARE n text; BEGIN
 FOREACH n IN ARRAY ARRAY['cancellation','compensation_review','compensation'] LOOP
 EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON settlement.%I FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation()',n);
 END LOOP;
END $$;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON orders.local_projection FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON settlement.cancellation,settlement.compensation_review,settlement.compensation,orders.local_projection TO dda_executor;
CREATE FUNCTION settlement.cancel_lab(p_session uuid,p_order bigint,p_reason text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true); who text; prev settlement.cancellation%ROWTYPE;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF NOT EXISTS(SELECT 1 FROM orders.approved_order WHERE tenant_id=t AND order_id=p_order) THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF;
 IF p_reason IS NULL OR p_reason NOT IN ('CLIENT_REQUEST','QUOTE_EXPIRED') THEN RAISE EXCEPTION 'invalid reason' USING ERRCODE='22023'; END IF;
 SELECT * INTO prev FROM settlement.cancellation WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN
  IF prev.actor<>who OR prev.reason<>p_reason THEN RAISE EXCEPTION 'cancellation conflict' USING ERRCODE='23505'; END IF; RETURN false;
 END IF;
 IF p_reason='QUOTE_EXPIRED' AND NOT EXISTS(SELECT 1 FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) WHERE o.tenant_id=t AND o.order_id=p_order AND q.expires_at<=clock_timestamp()) THEN RAISE EXCEPTION 'quote still current' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM settlement.attempt WHERE tenant_id=t AND order_id=p_order)
 OR EXISTS(SELECT 1 FROM settlement.funding f WHERE f.tenant_id=t AND f.order_id=p_order AND NOT EXISTS(
 SELECT 1 FROM settlement.bank_event e WHERE e.tenant_id=t AND e.reference=f.reference AND e.status IN ('FAILED','REVERSED')))
 THEN RAISE EXCEPTION 'funding or attempt requires review' USING ERRCODE='42501'; END IF;
 INSERT INTO settlement.cancellation(tenant_id,order_id,actor,reason) VALUES(t,p_order,who,p_reason); RETURN true;
END $$;
ALTER FUNCTION settlement.cancel_lab(uuid,bigint,text) OWNER TO dda_executor;
CREATE FUNCTION settlement.reject_cancelled() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 PERFORM settlement.lock_order(NEW.tenant_id,NEW.order_id);
 IF EXISTS(SELECT 1 FROM settlement.cancellation c WHERE c.tenant_id=NEW.tenant_id AND c.order_id=NEW.order_id) THEN RAISE EXCEPTION 'cancelled order' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION settlement.reject_cancelled() OWNER TO dda_executor;
CREATE TRIGGER cancel_gate BEFORE INSERT ON settlement.attempt FOR EACH ROW EXECUTE FUNCTION settlement.reject_cancelled();
CREATE TRIGGER cancel_gate BEFORE INSERT ON settlement.funding FOR EACH ROW EXECUTE FUNCTION settlement.reject_cancelled();
CREATE TRIGGER cancel_gate BEFORE INSERT ON settlement.wallet_proof FOR EACH ROW EXECUTE FUNCTION settlement.reject_cancelled();
CREATE FUNCTION settlement.review_compensation(p_session uuid,p_order bigint) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'COMPLIANCE_REVIEWER',true); who text; original bigint; prev settlement.compensation_review%ROWTYPE;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 SELECT journal_id INTO original FROM settlement.reconciliation WHERE tenant_id=t AND order_id=p_order;
 IF NOT FOUND OR original IS NULL OR (SELECT count(*) FROM settlement.exception_event WHERE tenant_id=t AND order_id=p_order AND kind IN ('BANK_REVERSED','PROVIDER_REORG'))<>2 THEN RAISE EXCEPTION 'both invalidated observations required' USING ERRCODE='42501'; END IF;
 SELECT * INTO prev FROM settlement.compensation_review WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN IF prev.reviewer<>who OR prev.original_journal<>original THEN RAISE EXCEPTION 'review conflict' USING ERRCODE='23505'; END IF; RETURN false; END IF;
 INSERT INTO settlement.compensation_review(tenant_id,order_id,reviewer,original_journal) VALUES(t,p_order,who,original);RETURN true;
END $$;
ALTER FUNCTION settlement.review_compensation(uuid,bigint) OWNER TO dda_executor;
CREATE FUNCTION settlement.apply_compensation(p_session uuid,p_order bigint) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); who text; r settlement.compensation_review%ROWTYPE; prev settlement.compensation%ROWTYPE; lines jsonb; jid bigint;
BEGIN
 PERFORM settlement.lock_order(t,p_order);
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 SELECT * INTO r FROM settlement.compensation_review WHERE tenant_id=t AND order_id=p_order;
 IF NOT FOUND OR r.reviewer=who OR NOT EXISTS(SELECT 1 FROM identity.membership m WHERE m.tenant_id=t AND m.subject=r.reviewer AND m.active AND m.role='COMPLIANCE_REVIEWER') THEN RAISE EXCEPTION 'distinct active review required' USING ERRCODE='42501'; END IF;
 SELECT * INTO prev FROM settlement.compensation WHERE tenant_id=t AND order_id=p_order;
 IF FOUND THEN IF prev.actor<>who THEN RAISE EXCEPTION 'compensation conflict' USING ERRCODE='23505'; END IF;RETURN prev.journal_id; END IF;
 SELECT jsonb_agg(jsonb_build_object('account',account_id,'asset',asset,'side',CASE side WHEN 'D' THEN 'C' ELSE 'D' END,'units',units::text) ORDER BY line_no) INTO lines FROM ledger.posting WHERE tenant_id=t AND journal_id=r.original_journal;
 IF lines IS NULL THEN RAISE EXCEPTION 'missing postings' USING ERRCODE='23514'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(t||chr(31)||'lab-compensate-'||p_order::text,0));
 IF EXISTS(SELECT 1 FROM ledger.journal WHERE tenant_id=t AND (idempotency_key='lab-compensate-'||p_order::text OR reverses_id=r.original_journal)) THEN RAISE EXCEPTION 'unlinked compensation requires review' USING ERRCODE='23505'; END IF;
 jid:=ledger.post(t,'lab-compensate-'||p_order::text,lines,r.original_journal);
 INSERT INTO settlement.compensation(tenant_id,order_id,actor,journal_id) VALUES(t,p_order,who,jid);
 RETURN jid;
END $$;
ALTER FUNCTION settlement.apply_compensation(uuid,bigint) OWNER TO dda_executor;
CREATE FUNCTION orders.consume_local(p_session uuid,p_limit integer) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); n integer;
BEGIN
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid batch' USING ERRCODE='22023'; END IF;
 INSERT INTO orders.local_projection(tenant_id,order_id,event_id)
 SELECT e.tenant_id,e.order_id,e.event_id FROM orders.order_outbox e WHERE e.tenant_id=t AND NOT EXISTS(SELECT 1 FROM orders.local_projection p WHERE p.tenant_id=t AND p.order_id=e.order_id) ORDER BY e.event_id LIMIT p_limit ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT;RETURN n;
END $$;
ALTER FUNCTION orders.consume_local(uuid,integer) OWNER TO dda_executor;
CREATE FUNCTION orders.client_status(p_session uuid,p_order bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true); result jsonb;
BEGIN
 SELECT jsonb_build_object('order_id',o.order_id::text,'quote_id',o.quote_id,'principal_asset',q.principal_asset,'principal_units',q.principal_units::text,'delivery_asset',v.delivery_asset,'delivery_units',v.delivery_units::text,'fee_units',v.fee_units::text,'total_units',v.total_units::text,'wallet_ref',v.wallet_ref,'terms_hash',v.terms_hash,
 'status',CASE WHEN cp.order_id IS NOT NULL THEN 'COMPENSATED_LAB' WHEN EXISTS(SELECT 1 FROM settlement.exception_event x WHERE x.tenant_id=t AND x.order_id=p_order) THEN 'REVIEW_REQUIRED' WHEN c.order_id IS NOT NULL THEN 'CANCELLED' WHEN r.order_id IS NOT NULL THEN 'RECONCILED_LAB' WHEN a.order_id IS NOT NULL THEN 'SIMULATION_PENDING' ELSE 'AWAITING_WALLET_AND_FUNDING' END)
 INTO result FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id) JOIN orders.quote_terms v USING(tenant_id,quote_id)
 LEFT JOIN settlement.cancellation c USING(tenant_id,order_id) LEFT JOIN settlement.compensation cp USING(tenant_id,order_id)
 LEFT JOIN settlement.reconciliation r USING(tenant_id,order_id) LEFT JOIN settlement.attempt a USING(tenant_id,order_id)
 WHERE o.tenant_id=t AND o.order_id=p_order;
 IF NOT FOUND THEN RAISE EXCEPTION 'order denied' USING ERRCODE='42501'; END IF; RETURN result;
END $$;
ALTER FUNCTION orders.client_status(uuid,bigint) OWNER TO dda_executor;
CREATE OR REPLACE FUNCTION ledger.post_scoped(p_session uuid,p_key text,p_lines jsonb,p_reverse bigint DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text;
BEGIN
 v_tenant:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
 IF p_key LIKE 'lab-reconcile-%' OR p_key LIKE 'lab-compensate-%' OR
 (p_reverse IS NOT NULL AND (EXISTS(SELECT 1 FROM settlement.reconciliation r WHERE r.tenant_id=v_tenant AND r.journal_id=p_reverse)
 OR EXISTS(SELECT 1 FROM settlement.compensation c WHERE c.tenant_id=v_tenant AND c.journal_id=p_reverse)))
 THEN RAISE EXCEPTION 'settlement journal requires domain workflow' USING ERRCODE='42501'; END IF;
 RETURN ledger.post(v_tenant,p_key,p_lines,p_reverse);
END $$;
REVOKE ALL ON FUNCTION settlement.cancel_lab(uuid,bigint,text),settlement.reject_cancelled(),settlement.review_compensation(uuid,bigint),settlement.apply_compensation(uuid,bigint),orders.consume_local(uuid,integer),orders.client_status(uuid,bigint) FROM PUBLIC;
GRANT USAGE ON SCHEMA settlement TO dda_client_approver,dda_compliance_runtime;
GRANT EXECUTE ON FUNCTION settlement.cancel_lab(uuid,bigint,text) TO dda_client_approver;
GRANT EXECUTE ON FUNCTION settlement.review_compensation(uuid,bigint) TO dda_compliance_runtime;
GRANT EXECUTE ON FUNCTION settlement.apply_compensation(uuid,bigint) TO dda_finance_runtime;
GRANT USAGE ON SCHEMA orders TO dda_finance_runtime;
GRANT EXECUTE ON FUNCTION orders.consume_local(uuid,integer) TO dda_finance_runtime;
GRANT EXECUTE ON FUNCTION orders.client_status(uuid,bigint) TO dda_client_approver;
COMMIT;
