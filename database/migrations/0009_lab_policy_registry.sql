BEGIN;
CREATE SCHEMA financial_policy;
REVOKE ALL ON SCHEMA financial_policy FROM PUBLIC;
CREATE TABLE financial_policy.tax_scenario (
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 version integer NOT NULL CHECK(version>0),
 effective_from bigint NOT NULL CHECK(effective_from>=0),
 effective_until bigint NOT NULL CHECK(effective_until>effective_from),
 vat_bps integer NOT NULL CHECK(vat_bps BETWEEN 0 AND 10000),
 local_bps integer NOT NULL CHECK(local_bps BETWEEN 0 AND 10000),
 debit_bps integer NOT NULL CHECK(debit_bps BETWEEN 0 AND 10000),
 income_bps integer NOT NULL CHECK(income_bps BETWEEN 0 AND 10000),
 scenario_kind text NOT NULL DEFAULT 'LAB_ONLY' CHECK(scenario_kind='LAB_ONLY'),
 PRIMARY KEY(tenant_id,version)
);
CREATE TABLE financial_policy.model_snapshot (
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 version integer NOT NULL CHECK(version>0),
 document jsonb NOT NULL CHECK(jsonb_typeof(document)='object'),
 digest text NOT NULL CHECK(digest ~ '^[0-9a-f]{64}$'),
 PRIMARY KEY(tenant_id,version)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON financial_policy.tax_scenario FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON financial_policy.model_snapshot FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT USAGE ON SCHEMA financial_policy TO dda_executor,dda_finance_runtime,dda_audit_runtime;
GRANT SELECT,INSERT ON ALL TABLES IN SCHEMA financial_policy TO dda_executor;
CREATE FUNCTION financial_policy.add_tax(p_session uuid,p_version integer,p_from bigint,p_until bigint,p_vat integer,p_local integer,p_debit integer,p_income integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); old financial_policy.tax_scenario%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('tax-policy:'||t,0));
 SELECT * INTO old FROM financial_policy.tax_scenario WHERE tenant_id=t AND version=p_version;
 IF FOUND THEN
 IF (old.effective_from,old.effective_until,old.vat_bps,old.local_bps,old.debit_bps,old.income_bps) IS DISTINCT FROM (p_from,p_until,p_vat,p_local,p_debit,p_income) THEN RAISE EXCEPTION 'version conflict' USING ERRCODE='23505'; END IF;
 RETURN false; END IF;
 IF EXISTS(SELECT 1 FROM financial_policy.tax_scenario q WHERE q.tenant_id=t AND p_from<q.effective_until AND q.effective_from<p_until) THEN RAISE EXCEPTION 'overlapping policy' USING ERRCODE='23514'; END IF;
 INSERT INTO financial_policy.tax_scenario(tenant_id,version,effective_from,effective_until,vat_bps,local_bps,debit_bps,income_bps) VALUES(t,p_version,p_from,p_until,p_vat,p_local,p_debit,p_income);
 RETURN true;
END $$;
ALTER FUNCTION financial_policy.add_tax(uuid,integer,bigint,bigint,integer,integer,integer,integer) OWNER TO dda_executor;
CREATE FUNCTION financial_policy.tax_at(p_session uuid,p_epoch bigint) RETURNS TABLE(version integer,effective_from bigint,effective_until bigint,vat_bps integer,local_bps integer,debit_bps integer,income_bps integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
BEGIN RETURN QUERY SELECT q.version,q.effective_from,q.effective_until,q.vat_bps,q.local_bps,q.debit_bps,q.income_bps FROM financial_policy.tax_scenario q WHERE q.tenant_id=t AND q.effective_from<=p_epoch AND p_epoch<q.effective_until; END $$;
ALTER FUNCTION financial_policy.tax_at(uuid,bigint) OWNER TO dda_executor;
CREATE FUNCTION financial_policy.save_model(p_session uuid,p_version integer,p_document jsonb) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); n integer; prior jsonb;
BEGIN
 IF p_document IS NULL OR p_document->>'schema' IS DISTINCT FROM 'DDA_SYNTHETIC_MODEL_V1' OR p_document->>'version' IS DISTINCT FROM p_version::text OR octet_length(p_document::text)>2000000 THEN RAISE EXCEPTION 'invalid model snapshot' USING ERRCODE='22023'; END IF;
 INSERT INTO financial_policy.model_snapshot VALUES(t,p_version,p_document,encode(sha256(convert_to(p_document::text,'UTF8')),'hex')) ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n=1 THEN RETURN true; END IF;
 SELECT document INTO prior FROM financial_policy.model_snapshot WHERE tenant_id=t AND version=p_version;
 IF prior IS DISTINCT FROM p_document THEN RAISE EXCEPTION 'model version conflict' USING ERRCODE='23505'; END IF;
 RETURN false;
END $$;
ALTER FUNCTION financial_policy.save_model(uuid,integer,jsonb) OWNER TO dda_executor;
CREATE FUNCTION financial_policy.load_model(p_session uuid,p_version integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true); result jsonb;
BEGIN
 SELECT document INTO result FROM financial_policy.model_snapshot WHERE tenant_id=t AND version=p_version AND digest=encode(sha256(convert_to(document::text,'UTF8')),'hex');
 RETURN result;
END $$;
ALTER FUNCTION financial_policy.load_model(uuid,integer) OWNER TO dda_executor;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA financial_policy FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA financial_policy FROM PUBLIC;
GRANT EXECUTE ON FUNCTION financial_policy.add_tax(uuid,integer,bigint,bigint,integer,integer,integer,integer),financial_policy.tax_at(uuid,bigint),financial_policy.save_model(uuid,integer,jsonb),financial_policy.load_model(uuid,integer) TO dda_finance_runtime;
COMMIT;
