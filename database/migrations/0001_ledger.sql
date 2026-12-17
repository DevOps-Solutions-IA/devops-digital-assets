BEGIN;
CREATE SCHEMA ledger;
REVOKE ALL ON SCHEMA ledger FROM PUBLIC;
CREATE TABLE ledger.account (
 tenant_id text NOT NULL CHECK (length(btrim(tenant_id)) BETWEEN 1 AND 128),
 account_id text NOT NULL CHECK (length(btrim(account_id)) BETWEEN 1 AND 128),
 asset text NOT NULL CHECK(asset IN ('USD','COP','USDC_ETHEREUM','USDT_ETHEREUM','USDT_TRON')),
 classification text NOT NULL CHECK(classification IN ('CLIENT_EXTERNAL_OBSERVATION','CLIENT_CLEARING','FEE_RECEIVABLE','FEE_REVENUE','OWN_CASH','OWN_EXPENSE','OWN_PAYABLE')),
 PRIMARY KEY(tenant_id,account_id,asset)
);
CREATE TABLE ledger.journal (
 journal_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 tenant_id text NOT NULL CHECK(length(btrim(tenant_id)) BETWEEN 1 AND 128),
 idempotency_key text NOT NULL CHECK(length(btrim(idempotency_key)) BETWEEN 1 AND 128),
 payload jsonb NOT NULL,
 reverses_id bigint,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(tenant_id,idempotency_key), UNIQUE(tenant_id,journal_id), UNIQUE(tenant_id,reverses_id),
 FOREIGN KEY(tenant_id,reverses_id) REFERENCES ledger.journal(tenant_id,journal_id)
);
CREATE TABLE ledger.posting (
 tenant_id text NOT NULL, journal_id bigint NOT NULL, line_no integer NOT NULL CHECK(line_no>0),
 account_id text NOT NULL, asset text NOT NULL,
 side text NOT NULL CHECK(side IN ('D','C')),
 units numeric NOT NULL CHECK(units>0 AND units<=18446744073709551615 AND units=trunc(units)),
 PRIMARY KEY(tenant_id,journal_id,line_no),
 FOREIGN KEY(tenant_id,journal_id) REFERENCES ledger.journal(tenant_id,journal_id),
 FOREIGN KEY(tenant_id,account_id,asset) REFERENCES ledger.account(tenant_id,account_id,asset)
);
CREATE TABLE ledger.outbox (
 event_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 tenant_id text NOT NULL,journal_id bigint NOT NULL,
 event_type text NOT NULL CHECK(event_type='journal.posted.v1'),
 schema_version integer NOT NULL CHECK(schema_version=1),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(tenant_id,journal_id),
 FOREIGN KEY(tenant_id,journal_id) REFERENCES ledger.journal(tenant_id,journal_id)
);
CREATE FUNCTION ledger.reject_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'immutable ledger' USING ERRCODE='55000'; END $$;
CREATE TRIGGER journal_immutable BEFORE UPDATE OR DELETE ON ledger.journal FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER posting_immutable BEFORE UPDATE OR DELETE ON ledger.posting FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
CREATE TRIGGER outbox_immutable BEFORE UPDATE OR DELETE ON ledger.outbox FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
-- Domain adapter is trusted internal only. No role or function granted to a client.
CREATE FUNCTION ledger.post(p_tenant text,p_key text,p_lines jsonb,p_reverse bigint DEFAULT NULL)
RETURNS bigint LANGUAGE plpgsql SET search_path=pg_catalog,ledger AS $$
DECLARE v_id bigint; v_existing jsonb; v_reverse bigint; v_line jsonb; v_units text; v_expected jsonb; v_original_reverse bigint;
BEGIN
 IF p_tenant IS NULL OR p_key IS NULL OR length(btrim(p_tenant)) NOT BETWEEN 1 AND 128 OR length(btrim(p_key)) NOT BETWEEN 1 AND 128 THEN RAISE EXCEPTION 'invalid scope' USING ERRCODE='22023'; END IF;
 IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'invalid lines' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_lines) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'invalid line count' USING ERRCODE='22023'; END IF;
 FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
  IF jsonb_typeof(v_line) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'invalid line' USING ERRCODE='22023'; END IF;
  IF (SELECT count(*) FROM jsonb_object_keys(v_line))<>4 OR NOT (v_line ?& ARRAY['account','asset','side','units']) OR EXISTS(SELECT 1 FROM jsonb_each(v_line) e WHERE jsonb_typeof(e.value)<>'string') THEN RAISE EXCEPTION 'invalid fields' USING ERRCODE='22023'; END IF;
  v_units:=v_line->>'units';
  IF v_units !~ '^[1-9][0-9]{0,19}$' OR v_units::numeric>18446744073709551615 OR v_line->>'side' NOT IN ('D','C') THEN RAISE EXCEPTION 'invalid line amount or side' USING ERRCODE='22023'; END IF;
 END LOOP;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_lines) a GROUP BY a->>'asset' HAVING sum(CASE WHEN a->>'side'='D' THEN (a->>'units')::numeric ELSE -(a->>'units')::numeric END)<>0) THEN RAISE EXCEPTION 'unbalanced journal' USING ERRCODE='23514'; END IF;
 -- Serializes posts only for this tenant + key, including concurrent replay.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant || chr(31) || p_key,0));
 SELECT journal_id,payload,reverses_id INTO v_id,v_existing,v_reverse FROM ledger.journal WHERE tenant_id=p_tenant AND idempotency_key=p_key;
 IF FOUND THEN
  IF v_existing IS DISTINCT FROM p_lines OR v_reverse IS DISTINCT FROM p_reverse THEN RAISE EXCEPTION 'idempotency conflict' USING ERRCODE='23505'; END IF;
  RETURN v_id;
 END IF;
 IF p_reverse IS NOT NULL THEN
  SELECT reverses_id INTO v_original_reverse FROM ledger.journal WHERE tenant_id=p_tenant AND journal_id=p_reverse;
  IF NOT FOUND OR v_original_reverse IS NOT NULL THEN RAISE EXCEPTION 'invalid original' USING ERRCODE='22023'; END IF;
  SELECT jsonb_agg(jsonb_build_object('account',account_id,'asset',asset,'side',CASE side WHEN 'D' THEN 'C' ELSE 'D' END,'units',units::text) ORDER BY line_no) INTO v_expected FROM ledger.posting WHERE tenant_id=p_tenant AND journal_id=p_reverse;
  IF v_expected IS DISTINCT FROM p_lines THEN RAISE EXCEPTION 'invalid compensation' USING ERRCODE='23514'; END IF;
 END IF;
 INSERT INTO ledger.journal(tenant_id,idempotency_key,payload,reverses_id) VALUES(p_tenant,p_key,p_lines,p_reverse) RETURNING journal_id INTO v_id;
 INSERT INTO ledger.posting(tenant_id,journal_id,line_no,account_id,asset,side,units)
 SELECT p_tenant,v_id,ord::int,value->>'account',value->>'asset',value->>'side',(value->>'units')::numeric FROM jsonb_array_elements(p_lines) WITH ORDINALITY AS x(value,ord);
 INSERT INTO ledger.outbox(tenant_id,journal_id,event_type,schema_version) VALUES(p_tenant,v_id,'journal.posted.v1',1);
 RETURN v_id;
END $$;
REVOKE ALL ON ALL TABLES IN SCHEMA ledger FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ledger FROM PUBLIC;
COMMIT;
