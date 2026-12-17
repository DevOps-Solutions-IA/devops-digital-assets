BEGIN;
CREATE ROLE dda_compliance_source NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE compliance.source_principal (
 login_name name PRIMARY KEY,
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 active boolean NOT NULL DEFAULT true
);
CREATE TABLE compliance.source_evidence (
 tenant_id text NOT NULL,
 assessment_id bigint NOT NULL,
 document jsonb NOT NULL,
 PRIMARY KEY(tenant_id,assessment_id),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id)
);
CREATE TRIGGER source_evidence_immutable BEFORE UPDATE OR DELETE ON compliance.source_evidence FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT ON compliance.source_principal,compliance.source_evidence TO dda_executor;
GRANT INSERT ON compliance.assessment,compliance.source_evidence TO dda_executor;
GRANT USAGE ON SEQUENCE compliance.assessment_assessment_id_seq TO dda_executor;
-- The same case lock serializes source ingestion and intent admission.
CREATE FUNCTION compliance.lock_assessment_case() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||NEW.tenant_id||chr(31)||NEW.case_ref,0));
 IF EXISTS(SELECT 1 FROM compliance.assessment a WHERE a.tenant_id=NEW.tenant_id AND a.case_ref=NEW.case_ref AND
 (a.assessment_id>=NEW.assessment_id OR a.observed_at>NEW.observed_at)) THEN
  RAISE EXCEPTION 'out-of-order assessment' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER assessment_case_lock BEFORE INSERT ON compliance.assessment FOR EACH ROW EXECUTE FUNCTION compliance.lock_assessment_case();
CREATE FUNCTION compliance.record_synthetic(p_case text,p_checks jsonb,p_asset text,p_units text,p_observed timestamptz,p_expires timestamptz)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; verdict text; doc jsonb; aid bigint; current_time_ timestamptz:=clock_timestamp();
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 SELECT s.tenant_id INTO t FROM compliance.source_principal s JOIN identity.organization o ON o.tenant_id=s.tenant_id
 WHERE s.login_name=session_user AND s.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'source denied' USING ERRCODE='42501'; END IF;
 IF p_case IS NULL OR p_case !~ '^[A-Za-z0-9_-]{1,128}$' OR p_checks IS NULL OR jsonb_typeof(p_checks)<>'object'
 OR p_units IS NULL OR p_units !~ '^[1-9][0-9]{0,19}$' OR p_observed IS NULL OR p_expires IS NULL
 OR p_observed>current_time_ OR p_expires<=p_observed OR p_expires>p_observed+interval '24 hours'
 THEN RAISE EXCEPTION 'invalid source observation' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM jsonb_object_keys(p_checks))<>4 OR NOT (p_checks ?& ARRAY['organization','beneficiaries','sanctions','source_of_funds'])
 OR EXISTS(SELECT 1 FROM jsonb_each(p_checks) e WHERE jsonb_typeof(e.value)<>'string' OR e.value#>>'{}' NOT IN ('CLEAR','ADVERSE','UNKNOWN'))
 THEN RAISE EXCEPTION 'invalid screening fields' USING ERRCODE='22023'; END IF;
 IF p_units::numeric>18446744073709551615 THEN RAISE EXCEPTION 'amount out of range' USING ERRCODE='22023'; END IF;
 verdict:=CASE WHEN EXISTS(SELECT 1 FROM jsonb_each_text(p_checks) e WHERE e.value='ADVERSE') THEN 'ADVERSE'
 WHEN p_expires<=current_time_ OR EXISTS(SELECT 1 FROM jsonb_each_text(p_checks) e WHERE e.value='UNKNOWN') THEN 'UNKNOWN' ELSE 'CLEAR' END;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||p_case,0));
 doc:=jsonb_build_object('schema','DDA_SYNTHETIC_SCREENING_V1','tenant',t,'case',p_case,'checks',p_checks,'asset',p_asset,'limit_units',p_units,
 'observed_epoch',extract(epoch FROM p_observed),'expires_epoch',extract(epoch FROM p_expires));
 INSERT INTO compliance.assessment(tenant_id,case_ref,verdict,evidence_sha256,source,asset,limit_units,observed_at,expires_at)
 VALUES(t,p_case,verdict,encode(sha256(convert_to(doc::text,'UTF8')),'hex'),'SYNTHETIC_V1',p_asset,p_units::numeric,p_observed,p_expires)
 RETURNING assessment_id INTO aid;
 INSERT INTO compliance.source_evidence(tenant_id,assessment_id,document) VALUES(t,aid,doc);
 RETURN aid;
END $$;
ALTER FUNCTION compliance.record_synthetic(text,jsonb,text,text,timestamptz,timestamptz) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION compliance.record_synthetic(text,jsonb,text,text,timestamptz,timestamptz),compliance.lock_assessment_case() FROM PUBLIC;
GRANT USAGE ON SCHEMA compliance TO dda_compliance_source;
GRANT EXECUTE ON FUNCTION compliance.record_synthetic(text,jsonb,text,text,timestamptz,timestamptz) TO dda_compliance_source;
CREATE SCHEMA orders;
REVOKE ALL ON SCHEMA orders FROM PUBLIC;
-- Only synthetic trusted fixtures create quotes in this slice; no customer acceptance or settlement.
CREATE TABLE orders.lab_quote (
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 quote_id text NOT NULL CHECK(quote_id ~ '^[A-Za-z0-9_-]{1,128}$'),
 case_ref text NOT NULL CHECK(case_ref ~ '^[A-Za-z0-9_-]{1,128}$'),
 principal_asset text NOT NULL CHECK(principal_asset IN ('USD','COP','USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON')),
 principal_units numeric NOT NULL CHECK(principal_units>0 AND principal_units<=18446744073709551615 AND principal_units=trunc(principal_units)),
 expires_at timestamptz NOT NULL,
 PRIMARY KEY(tenant_id,quote_id)
);
CREATE TABLE orders.lab_intent (
 intent_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 tenant_id text NOT NULL,
 quote_id text NOT NULL,
 assessment_id bigint NOT NULL,
 idempotency_key text NOT NULL CHECK(idempotency_key ~ '^[A-Za-z0-9_-]{1,128}$'),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(tenant_id,idempotency_key),UNIQUE(tenant_id,quote_id),
 FOREIGN KEY(tenant_id,quote_id) REFERENCES orders.lab_quote(tenant_id,quote_id),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id)
);
CREATE TRIGGER lab_quote_immutable BEFORE UPDATE OR DELETE ON orders.lab_quote FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER lab_intent_immutable BEFORE UPDATE OR DELETE ON orders.lab_intent FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT USAGE ON SCHEMA orders TO dda_executor;
GRANT SELECT ON orders.lab_quote,orders.lab_intent TO dda_executor;
GRANT INSERT ON orders.lab_intent TO dda_executor;
GRANT USAGE ON SEQUENCE orders.lab_intent_intent_id_seq TO dda_executor;
CREATE FUNCTION orders.admit_lab_intent(p_session uuid,p_quote text,p_key text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; q orders.lab_quote%ROWTYPE; a compliance.assessment%ROWTYPE; existing orders.lab_intent%ROWTYPE; result bigint;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 t:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
 IF p_key IS NULL OR p_key !~ '^[A-Za-z0-9_-]{1,128}$' THEN RAISE EXCEPTION 'invalid key' USING ERRCODE='22023'; END IF;
 SELECT * INTO q FROM orders.lab_quote x WHERE x.tenant_id=t AND x.quote_id=p_quote;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown quote' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||q.case_ref,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('lab-intent:'||t||chr(31)||p_key,0));
 SELECT * INTO existing FROM orders.lab_intent x WHERE x.tenant_id=t AND x.idempotency_key=p_key;
 IF FOUND THEN
  IF existing.quote_id<>p_quote THEN RAISE EXCEPTION 'conflicting replay' USING ERRCODE='23505'; END IF;
  RETURN existing.intent_id;
 END IF;
 SELECT * INTO a FROM compliance.assessment x WHERE x.tenant_id=t AND x.case_ref=q.case_ref ORDER BY x.assessment_id DESC LIMIT 1;
 IF NOT FOUND OR q.expires_at<=clock_timestamp() OR a.verdict<>'CLEAR' OR a.observed_at>clock_timestamp() OR a.expires_at<=clock_timestamp()
 OR a.asset<>q.principal_asset OR a.limit_units<q.principal_units
 OR NOT EXISTS(SELECT 1 FROM compliance.review r WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE')
 OR NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'laboratory admission denied' USING ERRCODE='42501'; END IF;
 INSERT INTO orders.lab_intent(tenant_id,quote_id,assessment_id,idempotency_key) VALUES(t,p_quote,a.assessment_id,p_key) RETURNING intent_id INTO result;
 RETURN result;
END $$;
ALTER FUNCTION orders.admit_lab_intent(uuid,text,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION orders.admit_lab_intent(uuid,text,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA orders TO dda_finance_runtime;
GRANT EXECUTE ON FUNCTION orders.admit_lab_intent(uuid,text,text) TO dda_finance_runtime;
COMMIT;
