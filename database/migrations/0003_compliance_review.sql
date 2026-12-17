BEGIN;
CREATE SCHEMA compliance;
REVOKE ALL ON SCHEMA compliance FROM PUBLIC;
CREATE ROLE dda_compliance_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE compliance.assessment (
 assessment_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 case_ref text NOT NULL CHECK(length(btrim(case_ref)) BETWEEN 1 AND 128),
 verdict text NOT NULL CHECK(verdict IN ('CLEAR','ADVERSE','UNKNOWN')),
 evidence_sha256 text NOT NULL CHECK(evidence_sha256 ~ '^[0-9a-f]{64}$'),
 source text NOT NULL CHECK(source='SYNTHETIC_V1'),
 asset text NOT NULL CHECK(asset IN ('USD','COP','USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON')),
 limit_units numeric NOT NULL CHECK(limit_units>0 AND limit_units<=18446744073709551615 AND limit_units=trunc(limit_units)),
 observed_at timestamptz NOT NULL,
 expires_at timestamptz NOT NULL CHECK(expires_at>observed_at),
 UNIQUE(tenant_id,assessment_id)
);
CREATE INDEX assessment_case_latest ON compliance.assessment(tenant_id,case_ref,assessment_id DESC);
CREATE TABLE compliance.review (
 tenant_id text NOT NULL,
 assessment_id bigint NOT NULL,
 reviewer text NOT NULL,
 decision text NOT NULL CHECK(decision IN ('APPROVE','REJECT')),
 reviewed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(tenant_id,assessment_id),
 FOREIGN KEY(tenant_id,assessment_id) REFERENCES compliance.assessment(tenant_id,assessment_id),
 FOREIGN KEY(tenant_id,reviewer) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TRIGGER assessment_immutable BEFORE UPDATE OR DELETE ON compliance.assessment FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER review_immutable BEFORE UPDATE OR DELETE ON compliance.review FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT USAGE ON SCHEMA compliance TO dda_executor;
GRANT SELECT ON compliance.assessment,compliance.review TO dda_executor;
GRANT INSERT ON compliance.review TO dda_executor;
CREATE FUNCTION compliance.review_assessment(p_session uuid,p_assessment bigint,p_decision text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text; v_reviewer text; v_row compliance.assessment%ROWTYPE; v_existing text; v_prior_reviewer text;
BEGIN
 v_tenant:=identity.authorized_scope(p_session,'COMPLIANCE_REVIEWER',true);
 IF p_decision IS NULL OR p_decision NOT IN ('APPROVE','REJECT') THEN RAISE EXCEPTION 'invalid decision' USING ERRCODE='22023'; END IF;
 SELECT d.subject INTO v_reviewer FROM identity.db_principal d WHERE d.login_name=session_user AND d.tenant_id=v_tenant;
 SELECT a.* INTO v_row FROM compliance.assessment a WHERE a.tenant_id=v_tenant AND a.assessment_id=p_assessment;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown assessment' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('review:'||v_tenant||chr(31)||p_assessment::text,0));
 SELECT r.decision,r.reviewer INTO v_existing,v_prior_reviewer FROM compliance.review r WHERE r.tenant_id=v_tenant AND r.assessment_id=p_assessment;
 IF FOUND THEN
  IF v_existing<>p_decision OR v_prior_reviewer<>v_reviewer THEN RAISE EXCEPTION 'review conflict' USING ERRCODE='23505'; END IF;
  RETURN false;
 END IF;
 IF p_decision='APPROVE' AND (v_row.verdict<>'CLEAR' OR v_row.observed_at>clock_timestamp() OR v_row.expires_at<=clock_timestamp()
 OR EXISTS(SELECT 1 FROM compliance.assessment a WHERE a.tenant_id=v_tenant AND a.case_ref=v_row.case_ref AND a.assessment_id>p_assessment)) THEN
  RAISE EXCEPTION 'assessment not eligible' USING ERRCODE='23514';
 END IF;
 INSERT INTO compliance.review(tenant_id,assessment_id,reviewer,decision) VALUES(v_tenant,p_assessment,v_reviewer,p_decision);
 RETURN true;
END $$;
ALTER FUNCTION compliance.review_assessment(uuid,bigint,text) OWNER TO dda_executor;
CREATE FUNCTION compliance.eligible(p_session uuid,p_case text,p_asset text,p_units text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE v_tenant text; v_a compliance.assessment%ROWTYPE;
BEGIN
 v_tenant:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
 IF p_units IS NULL OR p_units !~ '^[1-9][0-9]{0,19}$' THEN RETURN false; END IF;
 IF p_units::numeric>18446744073709551615 THEN RETURN false; END IF;
 SELECT a.* INTO v_a FROM compliance.assessment a WHERE a.tenant_id=v_tenant AND a.case_ref=p_case ORDER BY a.assessment_id DESC LIMIT 1;
 IF NOT FOUND OR v_a.verdict<>'CLEAR' OR v_a.observed_at>clock_timestamp() OR v_a.expires_at<=clock_timestamp()
 OR v_a.asset IS DISTINCT FROM p_asset OR p_units::numeric>v_a.limit_units THEN RETURN false; END IF;
 RETURN EXISTS(SELECT 1 FROM compliance.review r WHERE r.tenant_id=v_tenant AND r.assessment_id=v_a.assessment_id AND r.decision='APPROVE');
END $$;
ALTER FUNCTION compliance.eligible(uuid,text,text,text) OWNER TO dda_executor;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA compliance FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA compliance FROM PUBLIC;
GRANT USAGE ON SCHEMA compliance TO dda_compliance_runtime,dda_finance_runtime;
GRANT EXECUTE ON FUNCTION compliance.review_assessment(uuid,bigint,text) TO dda_compliance_runtime;
GRANT EXECUTE ON FUNCTION compliance.eligible(uuid,text,text,text) TO dda_finance_runtime;
COMMIT;
