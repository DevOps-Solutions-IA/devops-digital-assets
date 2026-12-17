BEGIN;
CREATE ROLE dda_quote_source NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE dda_client_operator NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE ROLE dda_client_approver NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE orders.quote_source (
 login_name name PRIMARY KEY, tenant_id text NOT NULL REFERENCES identity.organization(tenant_id), active boolean NOT NULL DEFAULT true
);
CREATE TABLE orders.quote_terms (
 tenant_id text NOT NULL, quote_id text NOT NULL,
 wallet_ref text NOT NULL CHECK(wallet_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 delivery_asset text NOT NULL CHECK(delivery_asset IN ('USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON')),
 delivery_units numeric NOT NULL CHECK(delivery_units>0 AND delivery_units<=18446744073709551615 AND delivery_units=trunc(delivery_units)),
 fee_units numeric NOT NULL CHECK(fee_units>=0 AND fee_units<=18446744073709551615 AND fee_units=trunc(fee_units)),
 total_units numeric NOT NULL CHECK(total_units>0 AND total_units<=18446744073709551615 AND total_units=trunc(total_units)),
 bps integer NOT NULL CHECK(bps BETWEEN 0 AND 10000), policy_version bigint NOT NULL CHECK(policy_version>0),
 terms_hash text NOT NULL CHECK(terms_hash ~ '^[0-9a-f]{64}$'),
 PRIMARY KEY(tenant_id,quote_id), UNIQUE(tenant_id,quote_id,terms_hash),
 FOREIGN KEY(tenant_id,quote_id) REFERENCES orders.lab_quote(tenant_id,quote_id)
);
CREATE TABLE orders.client_acceptance (
 tenant_id text NOT NULL, quote_id text NOT NULL, terms_hash text NOT NULL, initiator text NOT NULL,
 accepted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,quote_id),
 FOREIGN KEY(tenant_id,quote_id,terms_hash) REFERENCES orders.quote_terms(tenant_id,quote_id,terms_hash),
 FOREIGN KEY(tenant_id,initiator) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TABLE orders.approved_order (
 order_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, tenant_id text NOT NULL, quote_id text NOT NULL,
 assessment_id bigint NOT NULL, approver text NOT NULL, idempotency_key text NOT NULL CHECK(idempotency_key ~ '^[A-Za-z0-9_-]{1,128}$'),
 state text NOT NULL CHECK(state='AWAITING_WALLET_AND_FUNDING'), approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(tenant_id,order_id),UNIQUE(tenant_id,quote_id),UNIQUE(tenant_id,idempotency_key),
 FOREIGN KEY(tenant_id,quote_id) REFERENCES orders.client_acceptance(tenant_id,quote_id),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id),
 FOREIGN KEY(tenant_id,approver) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TABLE orders.order_outbox (
 event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, tenant_id text NOT NULL, order_id bigint NOT NULL,
 event_type text NOT NULL CHECK(event_type='order.client_approved.v1'), created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(tenant_id,order_id), FOREIGN KEY(tenant_id,order_id) REFERENCES orders.approved_order(tenant_id,order_id)
);
CREATE TRIGGER quote_terms_immutable BEFORE UPDATE OR DELETE ON orders.quote_terms FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER acceptance_immutable BEFORE UPDATE OR DELETE ON orders.client_acceptance FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER approved_order_immutable BEFORE UPDATE OR DELETE ON orders.approved_order FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER order_outbox_immutable BEFORE UPDATE OR DELETE ON orders.order_outbox FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT ON orders.quote_source,orders.quote_terms,orders.client_acceptance,orders.approved_order,orders.order_outbox TO dda_executor;
GRANT INSERT ON orders.lab_quote,orders.quote_terms,orders.client_acceptance,orders.approved_order,orders.order_outbox TO dda_executor;
GRANT USAGE ON SEQUENCE orders.approved_order_order_id_seq,orders.order_outbox_event_id_seq TO dda_executor;
CREATE FUNCTION orders.publish_quote(p_quote text,p_case text,p_wallet text,p_principal_asset text,p_principal text,p_delivery_asset text,p_delivery text,p_fee text,p_total text,p_bps integer,p_policy bigint,p_exp bigint)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; h text; n numeric; f numeric; total numeric; now_epoch bigint:=floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
 SELECT s.tenant_id INTO t FROM orders.quote_source s JOIN identity.organization o ON o.tenant_id=s.tenant_id WHERE s.login_name=session_user AND s.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'source denied' USING ERRCODE='42501'; END IF;
 IF p_quote IS NULL OR p_case IS NULL OR p_wallet IS NULL OR p_quote !~ '^[A-Za-z0-9_-]{1,128}$' OR p_case !~ '^[A-Za-z0-9_-]{1,128}$' OR p_wallet !~ '^[A-Za-z0-9_-]{1,128}$'
 OR p_principal_asset IS NULL OR p_principal_asset NOT IN ('USD','COP') OR p_delivery_asset IS NULL OR p_delivery_asset NOT IN ('USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON')
 OR p_principal IS NULL OR p_delivery IS NULL OR p_fee IS NULL OR p_total IS NULL OR p_principal !~ '^[1-9][0-9]{0,19}$' OR p_delivery !~ '^[1-9][0-9]{0,19}$' OR p_fee !~ '^(0|[1-9][0-9]{0,19})$' OR p_total !~ '^[1-9][0-9]{0,19}$'
 OR p_bps IS NULL OR p_bps NOT BETWEEN 0 AND 10000 OR p_policy IS NULL OR p_policy<=0 OR p_exp IS NULL OR p_exp<=now_epoch OR p_exp>now_epoch+300 THEN RAISE EXCEPTION 'invalid quote' USING ERRCODE='22023'; END IF;
 n:=p_principal::numeric; f:=p_fee::numeric; total:=p_total::numeric;
 IF total>18446744073709551615 OR p_delivery::numeric>18446744073709551615 OR f<>round(n*p_bps/10000) OR total<>n+f THEN RAISE EXCEPTION 'invalid monetary terms' USING ERRCODE='23514'; END IF;
 h:=encode(sha256(convert_to(jsonb_build_object('schema','DDA_LAB_QUOTE_V1','tenant',t,'quote',p_quote,'case',p_case,'wallet',p_wallet,'principal_asset',p_principal_asset,'principal',p_principal,'delivery_asset',p_delivery_asset,'delivery',p_delivery,'fee',p_fee,'total',p_total,'bps',p_bps,'policy',p_policy,'expiry',p_exp)::text,'UTF8')),'hex');
 INSERT INTO orders.lab_quote VALUES(t,p_quote,p_case,p_principal_asset,n,to_timestamp(p_exp));
 INSERT INTO orders.quote_terms VALUES(t,p_quote,p_wallet,p_delivery_asset,p_delivery::numeric,f,total,p_bps,p_policy,h);
 RETURN h;
END $$;
ALTER FUNCTION orders.publish_quote(text,text,text,text,text,text,text,text,text,integer,bigint,bigint) OWNER TO dda_executor;
CREATE FUNCTION orders.accept_quote(p_session uuid,p_quote text,p_hash text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; who text; prior orders.client_acceptance%ROWTYPE;
BEGIN
 t:=identity.authorized_scope(p_session,'CLIENT_OPERATOR',true);
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF NOT EXISTS(SELECT 1 FROM orders.quote_terms v JOIN orders.lab_quote q USING(tenant_id,quote_id) WHERE v.tenant_id=t AND v.quote_id=p_quote AND v.terms_hash=p_hash AND q.expires_at>clock_timestamp()) THEN RAISE EXCEPTION 'quote denied' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('accept:'||t||chr(31)||p_quote,0));
 SELECT * INTO prior FROM orders.client_acceptance WHERE tenant_id=t AND quote_id=p_quote;
 IF FOUND THEN
  IF prior.initiator<>who OR prior.terms_hash<>p_hash THEN RAISE EXCEPTION 'acceptance conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 INSERT INTO orders.client_acceptance(tenant_id,quote_id,terms_hash,initiator) VALUES(t,p_quote,p_hash,who);
 RETURN true;
END $$;
ALTER FUNCTION orders.accept_quote(uuid,text,text) OWNER TO dda_executor;
CREATE FUNCTION orders.approve_quote(p_session uuid,p_quote text,p_hash text,p_key text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; who text; q orders.lab_quote%ROWTYPE; c orders.client_acceptance%ROWTYPE; a compliance.assessment%ROWTYPE; prior orders.approved_order%ROWTYPE; oid bigint;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 t:=identity.authorized_scope(p_session,'CLIENT_APPROVER',true);
 SELECT subject INTO who FROM identity.db_principal WHERE login_name=session_user AND tenant_id=t;
 IF p_key IS NULL OR p_key !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid key' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM orders.client_acceptance WHERE tenant_id=t AND quote_id=p_quote AND terms_hash=p_hash;
 IF NOT FOUND OR c.initiator=who THEN RAISE EXCEPTION 'separate acceptance required' USING ERRCODE='42501'; END IF;
 SELECT * INTO q FROM orders.lab_quote WHERE tenant_id=t AND quote_id=p_quote;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||q.case_ref,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('approved:'||t||chr(31)||p_key,0));
 SELECT * INTO prior FROM orders.approved_order WHERE tenant_id=t AND idempotency_key=p_key;
 IF FOUND THEN
  IF prior.quote_id<>p_quote OR prior.approver<>who THEN RAISE EXCEPTION 'approval conflict' USING ERRCODE='23505'; END IF;
  RETURN prior.order_id;
 END IF;
 SELECT * INTO a FROM compliance.assessment x WHERE x.tenant_id=t AND x.case_ref=q.case_ref ORDER BY x.assessment_id DESC LIMIT 1;
 IF NOT FOUND OR q.expires_at<=clock_timestamp() OR a.verdict<>'CLEAR' OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp()
 OR a.asset<>q.principal_asset OR a.limit_units<q.principal_units
 OR NOT EXISTS(SELECT 1 FROM identity.membership m WHERE m.tenant_id=t AND m.subject=c.initiator AND m.active AND m.role='CLIENT_OPERATOR')
 OR NOT EXISTS(SELECT 1 FROM compliance.review r WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE')
 OR NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'approval denied' USING ERRCODE='42501'; END IF;
 INSERT INTO orders.approved_order(tenant_id,quote_id,assessment_id,approver,idempotency_key,state) VALUES(t,p_quote,a.assessment_id,who,p_key,'AWAITING_WALLET_AND_FUNDING') RETURNING order_id INTO oid;
 INSERT INTO orders.order_outbox(tenant_id,order_id,event_type) VALUES(t,oid,'order.client_approved.v1');
 RETURN oid;
END $$;
ALTER FUNCTION orders.approve_quote(uuid,text,text,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION orders.publish_quote(text,text,text,text,text,text,text,text,text,integer,bigint,bigint),orders.accept_quote(uuid,text,text),orders.approve_quote(uuid,text,text,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA orders TO dda_quote_source,dda_client_operator,dda_client_approver;
GRANT EXECUTE ON FUNCTION orders.publish_quote(text,text,text,text,text,text,text,text,text,integer,bigint,bigint) TO dda_quote_source;
GRANT EXECUTE ON FUNCTION orders.accept_quote(uuid,text,text) TO dda_client_operator;
GRANT EXECUTE ON FUNCTION orders.approve_quote(uuid,text,text,text) TO dda_client_approver;
COMMIT;
