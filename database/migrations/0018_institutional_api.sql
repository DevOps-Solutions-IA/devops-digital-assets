BEGIN;
CREATE SCHEMA institutional;
REVOKE ALL ON SCHEMA institutional FROM PUBLIC;
CREATE ROLE dda_api_resolver NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE institutional.quota (
 tenant_id text NOT NULL, subject text NOT NULL, minute_epoch bigint NOT NULL, used integer NOT NULL CHECK(used BETWEEN 1 AND 30),
 PRIMARY KEY(tenant_id,subject), FOREIGN KEY(tenant_id,subject) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TABLE institutional.quote_request (
 tenant_id text NOT NULL, subject text NOT NULL, idem text NOT NULL CHECK(idem ~ '^[A-Za-z0-9_-]{1,128}$'),
 request jsonb NOT NULL, quote_id text NOT NULL,
 PRIMARY KEY(tenant_id,subject,idem),
 FOREIGN KEY(tenant_id,subject) REFERENCES identity.membership(tenant_id,subject),
 FOREIGN KEY(tenant_id,quote_id) REFERENCES orders.lab_quote(tenant_id,quote_id)
);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON institutional.quote_request FOR EACH ROW EXECUTE FUNCTION ledger.reject_mutation();
GRANT USAGE ON SCHEMA institutional TO dda_executor,dda_api_resolver,dda_quote_source,dda_client_operator,dda_client_approver;
GRANT SELECT,INSERT,UPDATE ON institutional.quota TO dda_executor;
GRANT SELECT,INSERT ON institutional.quote_request TO dda_executor;
GRANT UPDATE(active) ON orders.quote_source TO dda_executor;
-- Internal identity context, not callable by application roles.
CREATE FUNCTION institutional.context(s uuid, required text DEFAULT NULL, mfa boolean DEFAULT false)
RETURNS TABLE(tenant text,subject text,login text,role text) LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 RETURN QUERY SELECT m.tenant_id,m.subject,d.login_name::text,m.role FROM identity.auth_session a
 JOIN identity.membership m USING(tenant_id,subject) JOIN identity.organization o USING(tenant_id)
 JOIN identity.db_principal d USING(tenant_id,subject)
 WHERE a.session_id=s AND a.revoked_at IS NULL AND a.issued_at<=clock_timestamp() AND a.expires_at>clock_timestamp()
 AND m.active AND o.active AND (required IS NULL OR m.role=required)
 AND (NOT mfa OR (a.mfa_verified_at IS NOT NULL AND a.mfa_verified_at<=clock_timestamp() AND a.mfa_verified_at>clock_timestamp()-interval '15 minutes'));
END $$;
ALTER FUNCTION institutional.context(uuid,text,boolean) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.context(uuid,text,boolean) FROM PUBLIC;
CREATE FUNCTION institutional.authorize(s uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c record; now_min bigint; n integer; src text;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'isolation' USING ERRCODE='25000'; END IF;
 SELECT * INTO c FROM institutional.context(s);
 IF NOT FOUND THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE='28000'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('api-quota:'||c.tenant||chr(31)||c.subject,0));
 SELECT * INTO c FROM institutional.context(s);
 IF NOT FOUND THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE='28000'; END IF;
 now_min:=floor(extract(epoch FROM clock_timestamp())/60)::bigint;
 INSERT INTO institutional.quota VALUES(c.tenant,c.subject,now_min,1)
 ON CONFLICT(tenant_id,subject) DO UPDATE SET minute_epoch=EXCLUDED.minute_epoch,
 used=CASE WHEN institutional.quota.minute_epoch=EXCLUDED.minute_epoch THEN institutional.quota.used+1 ELSE 1 END
 WHERE institutional.quota.minute_epoch<>EXCLUDED.minute_epoch OR institutional.quota.used<30
 RETURNING used INTO n;
 IF NOT FOUND THEN RAISE EXCEPTION 'quota' USING ERRCODE='P4290'; END IF;
 SELECT login_name::text INTO src FROM orders.quote_source WHERE tenant_id=c.tenant AND active ORDER BY login_name LIMIT 1;
 RETURN jsonb_build_object('login',c.login,'role',c.role,'source',src,'tenant',c.tenant);
END $$;
ALTER FUNCTION institutional.authorize(uuid) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.authorize(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION institutional.authorize(uuid) TO dda_api_resolver;

CREATE FUNCTION institutional.quote_projection(t text,qid text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('quote_id',q.quote_id,'principal',jsonb_build_object('asset',q.principal_asset,'minor_units',q.principal_units::text),
 'delivery',jsonb_build_object('asset',v.delivery_asset,'minor_units',v.delivery_units::text),
 'fee',jsonb_build_object('asset',q.principal_asset,'minor_units',v.fee_units::text),
 'total',jsonb_build_object('asset',q.principal_asset,'minor_units',v.total_units::text),
 'terms_hash',v.terms_hash,'expires_at',floor(extract(epoch FROM q.expires_at))::bigint,'wallet_ref',v.wallet_ref,'fee_bps',v.bps)
 FROM orders.lab_quote q JOIN orders.quote_terms v USING(tenant_id,quote_id) WHERE q.tenant_id=t AND q.quote_id=qid
$$;
ALTER FUNCTION institutional.quote_projection(text,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.quote_projection(text,text) FROM PUBLIC;
CREATE FUNCTION institutional.read_quote(s uuid,qid text, r text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text; out jsonb;
BEGIN
 IF r NOT IN ('CLIENT_OPERATOR','CLIENT_APPROVER') THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 t:=identity.authorized_scope(s,r,false);
 out:=institutional.quote_projection(t,qid);
 IF out IS NULL THEN RAISE EXCEPTION 'quote denied' USING ERRCODE='42501'; END IF;
 RETURN out;
END $$;
ALTER FUNCTION institutional.read_quote(uuid,text,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.read_quote(uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION institutional.read_quote(uuid,text,text) TO dda_client_operator,dda_client_approver;

-- Historical idempotent replay does not depend on newer model availability.
CREATE FUNCTION institutional.replay_quote(s uuid,idem_key text,case_id text,wallet_id text,principal_asset text,principal text,target_asset text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c record; old institutional.quote_request%ROWTYPE; req jsonb;
BEGIN
 SELECT * INTO c FROM institutional.context(s,'CLIENT_OPERATOR',true);
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM orders.quote_source x WHERE x.login_name=session_user AND x.tenant_id=c.tenant AND x.active) THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 req:=jsonb_build_object('case',case_id,'wallet',wallet_id,'asset',principal_asset,'units',principal,'target',target_asset);
 SELECT * INTO old FROM institutional.quote_request x WHERE x.tenant_id=c.tenant AND x.subject=c.subject AND x.idem=idem_key;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF old.request<>req THEN RAISE EXCEPTION 'idempotency conflict' USING ERRCODE='23505'; END IF;
 RETURN institutional.quote_projection(c.tenant,old.quote_id);
END $$;
ALTER FUNCTION institutional.replay_quote(uuid,text,text,text,text,text,text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.replay_quote(uuid,text,text,text,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION institutional.replay_quote(uuid,text,text,text,text,text,text) TO dda_quote_source;
-- Only the admitted tenant quote source can load the latest immutable model snapshot.
CREATE FUNCTION institutional.quote_model(s uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c record; doc jsonb;
BEGIN
 SELECT * INTO c FROM institutional.context(s,'CLIENT_OPERATOR',true);
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM orders.quote_source x WHERE x.login_name=session_user AND x.tenant_id=c.tenant AND x.active)
 THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 SELECT CASE WHEN m.digest=encode(sha256(convert_to(m.document::text,'UTF8')),'hex') THEN m.document ELSE NULL END INTO doc FROM financial_policy.model_snapshot m WHERE m.tenant_id=c.tenant ORDER BY m.version DESC LIMIT 1;
 IF doc IS NULL THEN RAISE EXCEPTION 'model unavailable' USING ERRCODE='23514'; END IF;
 RETURN doc;
END $$;
ALTER FUNCTION institutional.quote_model(uuid) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.quote_model(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION institutional.quote_model(uuid) TO dda_quote_source;
CREATE FUNCTION institutional.issue_quote(s uuid,idem_key text,case_id text,wallet_id text,principal_asset text,principal text,target_asset text,delivery text,fee text,total text,bps integer,policy bigint,expiry bigint,evidence jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE c record; t text; qid text; req jsonb; old institutional.quote_request%ROWTYPE; a compliance.assessment%ROWTYPE;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' OR idem_key IS NULL OR idem_key !~ '^[A-Za-z0-9_-]{1,128}$' OR case_id IS NULL OR case_id !~ '^[A-Za-z0-9_-]{1,128}$' OR wallet_id IS NULL OR wallet_id !~ '^[A-Za-z0-9_-]{1,128}$'
 OR principal IS NULL OR principal !~ '^[1-9][0-9]{0,19}$' THEN RAISE EXCEPTION 'invalid request' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM institutional.context(s,'CLIENT_OPERATOR',true);
 IF NOT FOUND THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 t:=c.tenant;
 PERFORM pg_advisory_xact_lock(hashtextextended('api-quote:'||t||chr(31)||c.subject||chr(31)||idem_key,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('compliance:'||t||chr(31)||case_id,0));
 PERFORM pg_advisory_xact_lock(hashtextextended('wallet:'||t||chr(31)||wallet_id,0));
 -- Revalidate source and identity after all explicit waits; lock identity rows to serialize revocation.
 PERFORM 1 FROM orders.quote_source x JOIN identity.organization o USING(tenant_id) WHERE x.login_name=session_user AND x.tenant_id=t AND x.active AND o.active FOR SHARE OF x,o;
 IF NOT FOUND THEN RAISE EXCEPTION 'source denied' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM identity.auth_session z JOIN identity.membership m USING(tenant_id,subject) WHERE z.session_id=s AND m.tenant_id=t AND m.subject=c.subject FOR SHARE OF z,m;
 SELECT * INTO c FROM institutional.context(s,'CLIENT_OPERATOR',true);
 IF NOT FOUND OR c.tenant<>t THEN RAISE EXCEPTION 'scope denied' USING ERRCODE='42501'; END IF;
 req:=jsonb_build_object('case',case_id,'wallet',wallet_id,'asset',principal_asset,'units',principal,'target',target_asset);
 SELECT * INTO old FROM institutional.quote_request x WHERE x.tenant_id=t AND x.subject=c.subject AND x.idem=idem_key;
 IF FOUND THEN
  IF old.request<>req THEN RAISE EXCEPTION 'idempotency conflict' USING ERRCODE='23505'; END IF;
  RETURN institutional.quote_projection(t,old.quote_id);
 END IF;
 IF NOT EXISTS(SELECT 1 FROM settlement.wallet w WHERE w.tenant_id=t AND w.wallet_ref=wallet_id AND w.asset=target_asset AND NOT EXISTS(SELECT 1 FROM settlement.wallet_revocation r WHERE r.tenant_id=t AND r.wallet_ref=w.wallet_ref))
 THEN RAISE EXCEPTION 'wallet unavailable' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM compliance.assessment x WHERE x.tenant_id=t AND x.case_ref=case_id ORDER BY x.assessment_id DESC LIMIT 1;
 IF NOT FOUND OR a.verdict<>'CLEAR' OR a.expires_at<=clock_timestamp() OR a.observed_at>clock_timestamp() OR a.asset<>principal_asset OR a.limit_units<principal::numeric
 OR NOT EXISTS(SELECT 1 FROM compliance.review r JOIN identity.membership m ON m.tenant_id=r.tenant_id AND m.subject=r.reviewer WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE' AND m.active AND m.role='COMPLIANCE_REVIEWER')
 OR NOT EXISTS(SELECT 1 FROM compliance.source_evidence e WHERE e.tenant_id=t AND e.assessment_id=a.assessment_id AND encode(sha256(convert_to(e.document::text,'UTF8')),'hex')=a.evidence_sha256)
 THEN RAISE EXCEPTION 'policy denied' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM compliance.review r JOIN identity.membership m ON m.tenant_id=r.tenant_id AND m.subject=r.reviewer
 WHERE r.tenant_id=t AND r.assessment_id=a.assessment_id AND r.decision='APPROVE' AND m.active AND m.role='COMPLIANCE_REVIEWER' FOR SHARE OF m;
 IF NOT FOUND OR a.expires_at<=clock_timestamp() OR NOT EXISTS(SELECT 1 FROM institutional.context(s,'CLIENT_OPERATOR',true)) THEN RAISE EXCEPTION 'policy denied after wait' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM financial_policy.model_snapshot m WHERE m.tenant_id=t AND m.version::text=evidence->>'curve_version' AND m.digest=encode(sha256(convert_to(m.document::text,'UTF8')),'hex'))
 THEN RAISE EXCEPTION 'model provenance denied' USING ERRCODE='23514'; END IF;
 qid:=gen_random_uuid()::text;
 PERFORM orders.publish_audited_quote(qid,case_id,wallet_id,principal_asset,principal,target_asset,delivery,fee,total,bps,policy,expiry,evidence);
 INSERT INTO institutional.quote_request VALUES(t,c.subject,idem_key,req,qid);
 IF a.expires_at<=clock_timestamp() OR expiry<=floor(extract(epoch FROM clock_timestamp()))::bigint OR NOT EXISTS(SELECT 1 FROM institutional.context(s,'CLIENT_OPERATOR',true))
 THEN RAISE EXCEPTION 'expired during publication' USING ERRCODE='42501'; END IF;
 RETURN institutional.quote_projection(t,qid);
END $$;
ALTER FUNCTION institutional.issue_quote(uuid,text,text,text,text,text,text,text,text,text,integer,bigint,bigint,jsonb) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.issue_quote(uuid,text,text,text,text,text,text,text,text,text,integer,bigint,bigint,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION institutional.issue_quote(uuid,text,text,text,text,text,text,text,text,text,integer,bigint,bigint,jsonb) TO dda_quote_source;

-- Durable locally replayable signed event feed, not a claim of external delivery.
CREATE FUNCTION institutional.order_events(s uuid,after_id bigint,page_limit integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t text:=identity.authorized_scope(s,'CLIENT_APPROVER',true); out jsonb;
BEGIN
 IF after_id<0 OR page_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'invalid cursor' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('event_id',e.event_id::text,'order_id',e.order_id::text,'type',e.event_type,'schema_version',1,'occurred_at',floor(extract(epoch FROM e.created_at))::bigint) ORDER BY e.event_id),'[]'::jsonb)
 INTO out FROM (SELECT * FROM orders.order_outbox WHERE tenant_id=t AND event_id>after_id ORDER BY event_id LIMIT page_limit) e;
 RETURN out;
END $$;
ALTER FUNCTION institutional.order_events(uuid,bigint,integer) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION institutional.order_events(uuid,bigint,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION institutional.order_events(uuid,bigint,integer) TO dda_client_approver;
COMMIT;
