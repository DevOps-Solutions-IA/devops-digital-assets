BEGIN;
CREATE OR REPLACE FUNCTION orders.publish_quote(p_quote text,p_case text,p_wallet text,p_principal_asset text,p_principal text,p_delivery_asset text,p_delivery text,p_fee text,p_total text,p_bps integer,p_policy bigint,p_exp bigint)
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
 IF total>18446744073709551615 OR p_delivery::numeric>18446744073709551615 OR f<>div(n*p_bps+5000,10000) OR total<>n+f THEN RAISE EXCEPTION 'invalid monetary terms' USING ERRCODE='23514'; END IF;
 h:=encode(sha256(convert_to(jsonb_build_object('schema','DDA_LAB_QUOTE_V1','tenant',t,'quote',p_quote,'case',p_case,'wallet',p_wallet,'principal_asset',p_principal_asset,'principal',p_principal,'delivery_asset',p_delivery_asset,'delivery',p_delivery,'fee',p_fee,'total',p_total,'bps',p_bps,'policy',p_policy,'expiry',p_exp)::text,'UTF8')),'hex');
 INSERT INTO orders.lab_quote VALUES(t,p_quote,p_case,p_principal_asset,n,to_timestamp(p_exp));
 INSERT INTO orders.quote_terms VALUES(t,p_quote,p_wallet,p_delivery_asset,p_delivery::numeric,f,total,p_bps,p_policy,h);
 RETURN h;
END $$;
-- Existing V1 evidence is retained; new publications require complete replay input.
CREATE OR REPLACE FUNCTION orders.publish_audited_quote(p_quote text,p_case text,p_wallet text,p_principal_asset text,p_principal text,p_delivery_asset text,p_delivery text,p_fee text,p_total text,p_bps integer,p_policy bigint,p_exp bigint,p_evidence jsonb)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; h text; cost numeric; margin numeric; probability integer;
BEGIN
 SELECT s.tenant_id INTO t FROM orders.quote_source s JOIN identity.organization o USING(tenant_id) WHERE s.login_name=session_user AND s.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'source denied' USING ERRCODE='42501'; END IF;
 IF p_evidence IS NULL OR jsonb_typeof(p_evidence)<>'object' OR octet_length(p_evidence::text)>250000
 OR p_evidence->>'schema' IS DISTINCT FROM 'DDA_LAB_ROUTE_EVIDENCE_V1'
 OR coalesce(p_evidence->>'provider','') NOT IN ('Hashflow','ZeroX','Cow','OneInch','Otc')
 OR coalesce(p_evidence->>'offer_id','') !~ '^[A-Za-z0-9_-]{1,128}$'
 OR coalesce(p_evidence->>'offer_sha256','') !~ '^[0-9a-f]{64}$'
 OR p_evidence->>'principal_asset' IS DISTINCT FROM p_principal_asset OR p_evidence->>'principal_units' IS DISTINCT FROM p_principal
 OR p_evidence->>'delivery_asset' IS DISTINCT FROM p_delivery_asset OR p_evidence->>'delivery_units' IS DISTINCT FROM p_delivery
 OR p_evidence->>'fee_units' IS DISTINCT FROM p_fee OR p_evidence->>'total_units' IS DISTINCT FROM p_total
 OR p_evidence->>'fee_bps' IS DISTINCT FROM p_bps::text OR p_evidence->>'policy_version' IS DISTINCT FROM p_policy::text
 OR p_evidence->>'expires_at' IS DISTINCT FROM p_exp::text
 OR coalesce(p_evidence->>'curve_version','') !~ '^[1-9][0-9]{0,9}$'
 OR coalesce(p_evidence->>'cost_units','') !~ '^(0|[1-9][0-9]{0,19})$'
 OR coalesce(p_evidence->>'margin_units','') !~ '^(0|[1-9][0-9]{0,19})$'
 OR coalesce(p_evidence->>'probability_bps','') !~ '^[1-9][0-9]{0,4}$'
 OR coalesce(p_evidence->>'expected_numerator','') !~ '^(0|[1-9][0-9]{0,24})$'
 THEN RAISE EXCEPTION 'route evidence mismatch' USING ERRCODE='23514'; END IF;
 IF jsonb_typeof(p_evidence->'replay') IS DISTINCT FROM 'object'
 OR jsonb_typeof(p_evidence->'replay'->'offers') IS DISTINCT FROM 'array'
 OR jsonb_typeof(p_evidence->'replay'->'authenticated') IS DISTINCT FROM 'array'
 OR jsonb_typeof(p_evidence->'replay'->'risk_eligible') IS DISTINCT FROM 'array'
 OR jsonb_typeof(p_evidence->'replay'->'points') IS DISTINCT FROM 'array'
 OR jsonb_typeof(p_evidence->'replay'->'risk') IS DISTINCT FROM 'object'
 OR jsonb_typeof(p_evidence->'replay'->'fee') IS DISTINCT FROM 'object'
 THEN RAISE EXCEPTION 'complete RFQ inputs required' USING ERRCODE='23514'; END IF;
 IF jsonb_array_length(p_evidence->'replay'->'offers') NOT BETWEEN 1 AND 100
 OR jsonb_array_length(p_evidence->'replay'->'authenticated')<>jsonb_array_length(p_evidence->'replay'->'offers')
 OR jsonb_array_length(p_evidence->'replay'->'risk_eligible')<>jsonb_array_length(p_evidence->'replay'->'offers')
 OR jsonb_array_length(p_evidence->'replay'->'points') NOT BETWEEN 1 AND 101
 OR p_evidence->'replay'->'principal'->>'asset' IS DISTINCT FROM p_principal_asset
 OR p_evidence->'replay'->'principal'->>'units' IS DISTINCT FROM p_principal
 OR p_evidence->'replay'->>'target' IS DISTINCT FROM p_delivery_asset
 OR p_evidence->'replay'->'fee'->>'version' IS DISTINCT FROM p_policy::text
 OR p_evidence->'replay'->>'curve_version' IS DISTINCT FROM p_evidence->>'curve_version'
 THEN RAISE EXCEPTION 'RFQ input mismatch' USING ERRCODE='23514'; END IF;
 cost:=(p_evidence->>'cost_units')::numeric; margin:=(p_evidence->>'margin_units')::numeric; probability:=(p_evidence->>'probability_bps')::integer;
 IF probability>10000 OR cost+margin<>p_fee::numeric OR (p_evidence->>'expected_numerator')::numeric<>margin*probability THEN RAISE EXCEPTION 'route calculation mismatch' USING ERRCODE='23514'; END IF;
 h:=orders.publish_quote(p_quote,p_case,p_wallet,p_principal_asset,p_principal,p_delivery_asset,p_delivery,p_fee,p_total,p_bps,p_policy,p_exp);
 INSERT INTO orders.route_evidence VALUES(t,p_quote,h,p_evidence,encode(sha256(convert_to(p_evidence::text,'UTF8')),'hex'));
 RETURN h;
END $$;

-- Registry is a durable versioned reference for the five admitted exact assets.
CREATE TABLE ledger.asset_definition(
 asset text PRIMARY KEY, symbol text NOT NULL, network text NOT NULL,
 scale smallint NOT NULL CHECK(scale BETWEEN 0 AND 18), registry_version integer NOT NULL CHECK(registry_version=1),
 UNIQUE(symbol,network)
);
INSERT INTO ledger.asset_definition VALUES
 ('USD','USD','FIAT',2,1),('COP','COP','FIAT',2,1),
 ('USDC_ETHEREUM','USDC','ETHEREUM',6,1),('USDT_ETHEREUM','USDT','ETHEREUM',6,1),('USDT_TRON','USDT','TRON',6,1);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON ledger.asset_definition FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
ALTER TABLE ledger.account ADD FOREIGN KEY(asset) REFERENCES ledger.asset_definition(asset);
ALTER TABLE orders.lab_quote ADD FOREIGN KEY(principal_asset) REFERENCES ledger.asset_definition(asset);
ALTER TABLE orders.quote_terms ADD FOREIGN KEY(delivery_asset) REFERENCES ledger.asset_definition(asset);
ALTER TABLE settlement.wallet ADD FOREIGN KEY(asset) REFERENCES ledger.asset_definition(asset);
ALTER TABLE settlement.bank_event ADD FOREIGN KEY(asset) REFERENCES ledger.asset_definition(asset);
ALTER TABLE settlement.provider_event ADD FOREIGN KEY(asset) REFERENCES ledger.asset_definition(asset);
REVOKE ALL ON ledger.asset_definition FROM PUBLIC;

-- Revocation is monotonic: reactivation or privilege changes never resurrect an earlier session.
GRANT UPDATE(revoked_at) ON identity.auth_session TO dda_executor;
CREATE FUNCTION identity.revoke_changed_membership() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF OLD.active IS DISTINCT FROM NEW.active OR OLD.role IS DISTINCT FROM NEW.role THEN
  UPDATE identity.auth_session SET revoked_at=greatest(clock_timestamp(),issued_at) WHERE tenant_id=OLD.tenant_id AND subject=OLD.subject AND revoked_at IS NULL;
 END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION identity.revoke_changed_membership() OWNER TO dda_executor;
CREATE TRIGGER revoke_changed_membership AFTER UPDATE OF active,role ON identity.membership FOR EACH ROW EXECUTE FUNCTION identity.revoke_changed_membership();
CREATE FUNCTION identity.revoke_changed_organization() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF OLD.active IS DISTINCT FROM NEW.active THEN
  UPDATE identity.auth_session SET revoked_at=greatest(clock_timestamp(),issued_at) WHERE tenant_id=OLD.tenant_id AND revoked_at IS NULL;
 END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION identity.revoke_changed_organization() OWNER TO dda_executor;
CREATE TRIGGER revoke_changed_organization AFTER UPDATE OF active ON identity.organization FOR EACH ROW EXECUTE FUNCTION identity.revoke_changed_organization();
CREATE FUNCTION identity.revoke_changed_binding() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  UPDATE identity.auth_session SET revoked_at=greatest(clock_timestamp(),issued_at) WHERE tenant_id=OLD.tenant_id AND subject=OLD.subject AND revoked_at IS NULL;
  RETURN OLD;
 END IF;
 IF OLD IS DISTINCT FROM NEW THEN
  UPDATE identity.auth_session SET revoked_at=greatest(clock_timestamp(),issued_at) WHERE tenant_id=OLD.tenant_id AND subject=OLD.subject AND revoked_at IS NULL;
 END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION identity.revoke_changed_binding() OWNER TO dda_executor;
CREATE TRIGGER revoke_changed_binding AFTER UPDATE OR DELETE ON identity.oidc_binding FOR EACH ROW EXECUTE FUNCTION identity.revoke_changed_binding();
REVOKE ALL ON FUNCTION identity.revoke_changed_membership(),identity.revoke_changed_organization(),identity.revoke_changed_binding() FROM PUBLIC;

-- No fabricated customer-principal or earned-fee postings through the generic finance endpoint.
-- Historical entries remain untouched; settlement domain functions retain their existing privilege.
CREATE OR REPLACE FUNCTION ledger.post_scoped(p_session uuid,p_key text,p_lines jsonb,p_reverse bigint DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(p_session,'FINANCE_OPERATOR',true);
BEGIN
 IF p_key LIKE 'lab-reconcile-%' OR p_key LIKE 'lab-compensate-%' OR
 (p_reverse IS NOT NULL AND (EXISTS(SELECT 1 FROM settlement.reconciliation r WHERE r.tenant_id=t AND r.journal_id=p_reverse)
 OR EXISTS(SELECT 1 FROM settlement.compensation c WHERE c.tenant_id=t AND c.journal_id=p_reverse)))
 THEN RAISE EXCEPTION 'settlement journal requires domain workflow' USING ERRCODE='42501'; END IF;
 IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'invalid lines' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_lines) l LEFT JOIN ledger.account a ON a.tenant_id=t AND a.account_id=l->>'account' AND a.asset=l->>'asset'
 WHERE a.classification IS NULL OR a.classification NOT IN ('OWN_CASH','OWN_EXPENSE','OWN_PAYABLE'))
 THEN RAISE EXCEPTION 'protected financial classification' USING ERRCODE='42501'; END IF;
 RETURN ledger.post(t,p_key,p_lines,p_reverse);
END $$;
CREATE FUNCTION compliance.require_active_review() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM compliance.review r JOIN identity.membership m
 ON m.tenant_id=r.tenant_id AND m.subject=r.reviewer
 WHERE r.tenant_id=NEW.tenant_id AND r.assessment_id=NEW.assessment_id
 AND r.decision='APPROVE' AND m.active AND m.role='COMPLIANCE_REVIEWER')
 THEN RAISE EXCEPTION 'inactive review' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $$;
ALTER FUNCTION compliance.require_active_review() OWNER TO dda_executor;
REVOKE ALL ON FUNCTION compliance.require_active_review() FROM PUBLIC;
CREATE TRIGGER active_review BEFORE INSERT ON orders.approved_order FOR EACH ROW EXECUTE FUNCTION compliance.require_active_review();
CREATE TRIGGER active_review BEFORE INSERT ON settlement.attempt FOR EACH ROW EXECUTE FUNCTION compliance.require_active_review();

-- Exact integer half-up. Never divide with an intermediate rounded decimal.
CREATE FUNCTION financial_policy.lab_fee(n numeric,b integer) RETURNS numeric LANGUAGE sql IMMUTABLE STRICT
 SET search_path=pg_catalog AS $$ SELECT div(n*b+5000,10000) $$;
CREATE TABLE financial_policy.lab_document(
 tenant_id text NOT NULL, order_id bigint NOT NULL, kind text NOT NULL CHECK(kind IN ('INVOICE_LAB','CREDIT_LAB')),
 journal_id bigint NOT NULL, version integer NOT NULL, body jsonb NOT NULL,
 digest text NOT NULL CHECK(digest ~ '^[0-9a-f]{64}$'),
 PRIMARY KEY(tenant_id,order_id,kind), UNIQUE(tenant_id,journal_id),
 FOREIGN KEY(tenant_id,order_id) REFERENCES settlement.reconciliation(tenant_id,order_id),
 FOREIGN KEY(tenant_id,journal_id) REFERENCES ledger.journal(tenant_id,journal_id),
 FOREIGN KEY(tenant_id,version) REFERENCES financial_policy.tax_scenario(tenant_id,version)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON financial_policy.lab_document FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT SELECT,INSERT ON financial_policy.lab_document TO dda_executor;
GRANT EXECUTE ON FUNCTION financial_policy.lab_fee(numeric,integer) TO dda_executor;
CREATE FUNCTION financial_policy.issue_lab() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=NEW.tenant_id; oid bigint:=NEW.order_id; doc jsonb; v integer; k text;
 p financial_policy.tax_scenario%ROWTYPE; x record; base numeric; local_tax numeric; debit numeric; income numeric;
BEGIN
 IF TG_TABLE_NAME='reconciliation' THEN
  SELECT * INTO STRICT p FROM financial_policy.tax_scenario
   WHERE tenant_id=t AND int8range(effective_from,effective_until,'[)') @> floor(extract(epoch FROM NEW.created_at))::bigint;
  SELECT q.principal_asset AS asset,q.principal_units AS principal,a.fee_units AS fee,a.terms_hash,
   (e.document->>'cost_units')::numeric AS cost,e.digest AS route_digest INTO STRICT x
   FROM orders.approved_order o JOIN orders.lab_quote q USING(tenant_id,quote_id)
   JOIN orders.quote_terms a USING(tenant_id,quote_id) JOIN orders.route_evidence e USING(tenant_id,quote_id,terms_hash)
   WHERE o.tenant_id=t AND o.order_id=oid AND e.digest=encode(sha256(convert_to(e.document::text,'UTF8')),'hex');
  v:=p.version; k:='INVOICE_LAB';
  local_tax:=financial_policy.lab_fee(x.fee,p.local_bps);
  debit:=financial_policy.lab_fee(x.cost,p.debit_bps);
  base:=x.fee-x.cost-local_tax-debit;
  income:=financial_policy.lab_fee(greatest(base,0),p.income_bps);
  doc:=jsonb_build_object('schema','DDA_FISCAL_LAB_V1','kind',k,'order',oid::text,'journal',NEW.journal_id::text,
   'terms',x.terms_hash,'route',x.route_digest,'version',v,'asset',x.asset,'external_principal',x.principal::text,
   'own_fee',x.fee::text,'estimated_own_cost',x.cost::text,'iva',financial_policy.lab_fee(x.fee,p.vat_bps)::text,
   'ica',local_tax::text,'gmf',debit::text,'income_tax',income::text,'net',(base-income)::text,
   'rounding','HALF_UP_V1','legal_invoice',false);
 ELSE
  k:='CREDIT_LAB';
  SELECT d.version,d.body||jsonb_build_object('kind',k,'journal',NEW.journal_id::text,'reverses_digest',d.digest)
  INTO v,doc FROM financial_policy.lab_document d WHERE d.tenant_id=t AND d.order_id=oid AND d.kind='INVOICE_LAB';
  -- Historical journals without an issued invoice remain compensable.
  IF NOT FOUND THEN RETURN NEW; END IF;
 END IF;
 INSERT INTO financial_policy.lab_document VALUES(t,oid,k,NEW.journal_id,v,doc,encode(sha256(convert_to(doc::text,'UTF8')),'hex'));
 RETURN NEW;
END $$;
ALTER FUNCTION financial_policy.issue_lab() OWNER TO dda_executor;
CREATE TRIGGER invoice AFTER INSERT ON settlement.reconciliation FOR EACH ROW EXECUTE FUNCTION financial_policy.issue_lab();
CREATE TRIGGER credit AFTER INSERT ON settlement.compensation FOR EACH ROW EXECUTE FUNCTION financial_policy.issue_lab();
REVOKE ALL ON FUNCTION financial_policy.issue_lab(),financial_policy.lab_fee(numeric,integer) FROM PUBLIC;
CREATE FUNCTION financial_policy.audit_documents(s uuid,oid bigint) RETURNS SETOF jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'PLATFORM_AUDITOR',true);
BEGIN
 RETURN QUERY SELECT d.body FROM financial_policy.lab_document d WHERE d.tenant_id=t AND d.order_id=oid
 AND d.digest=encode(sha256(convert_to(d.body::text,'UTF8')),'hex') ORDER BY d.journal_id;
END $$;
ALTER FUNCTION financial_policy.audit_documents(uuid,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION financial_policy.audit_documents(uuid,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION financial_policy.audit_documents(uuid,bigint) TO dda_audit_runtime;
COMMIT;
