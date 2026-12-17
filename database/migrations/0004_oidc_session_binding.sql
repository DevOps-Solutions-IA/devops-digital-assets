BEGIN;
CREATE ROLE dda_identity_broker NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE identity.oidc_binding (
 issuer text NOT NULL CHECK(length(issuer) BETWEEN 1 AND 512),
 external_subject text NOT NULL CHECK(length(external_subject) BETWEEN 1 AND 128),
 tenant_id text NOT NULL,
 subject text NOT NULL,
 allow_mfa boolean NOT NULL DEFAULT false,
 active boolean NOT NULL DEFAULT true,
 PRIMARY KEY(issuer,external_subject,tenant_id),
 FOREIGN KEY(tenant_id,subject) REFERENCES identity.membership(tenant_id,subject)
);
CREATE TABLE identity.login_attempt (
 state_hash bytea PRIMARY KEY CHECK(octet_length(state_hash)=32),
 nonce_hash bytea NOT NULL UNIQUE CHECK(octet_length(nonce_hash)=32),
 tenant_id text NOT NULL REFERENCES identity.organization(tenant_id),
 issuer text NOT NULL CHECK(length(issuer) BETWEEN 1 AND 512),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL,
 consumed_at timestamptz,
 CHECK(expires_at>created_at AND expires_at<=created_at+interval '5 minutes')
);
GRANT SELECT ON identity.oidc_binding,identity.login_attempt TO dda_executor;
GRANT INSERT,UPDATE ON identity.login_attempt TO dda_executor;
GRANT INSERT ON identity.auth_session TO dda_executor;
CREATE FUNCTION identity.begin_login(p_state text,p_nonce text,p_tenant text,p_issuer text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE t timestamptz:=clock_timestamp();
BEGIN
 IF p_state IS NULL OR p_nonce IS NULL OR p_state !~ '^[A-Za-z0-9_-]{43}$' OR p_nonce !~ '^[A-Za-z0-9_-]{43}$'
 OR NOT EXISTS(SELECT 1 FROM identity.organization WHERE tenant_id=p_tenant AND active)
 OR NOT EXISTS(SELECT 1 FROM identity.oidc_binding WHERE tenant_id=p_tenant AND issuer=p_issuer AND active)
 THEN RAISE EXCEPTION 'invalid login attempt' USING ERRCODE='42501'; END IF;
 INSERT INTO identity.login_attempt(state_hash,nonce_hash,tenant_id,issuer,created_at,expires_at)
 VALUES(sha256(convert_to(p_state,'UTF8')),sha256(convert_to(p_nonce,'UTF8')),p_tenant,p_issuer,t,t+interval '5 minutes');
END $$;
ALTER FUNCTION identity.begin_login(text,text,text,text) OWNER TO dda_executor;
CREATE FUNCTION identity.consume_login(p_state text,p_nonce text,p_issuer text,p_external_subject text,p_iat bigint,p_exp bigint,p_mfa_time bigint)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a identity.login_attempt%ROWTYPE; b identity.oidc_binding%ROWTYPE; t timestamptz:=clock_timestamp(); v_epoch bigint; v_session uuid; v_auth timestamptz; v_issue timestamptz;
BEGIN
 v_epoch:=floor(extract(epoch FROM t))::bigint;
 IF p_state IS NULL OR p_nonce IS NULL OR p_state !~ '^[A-Za-z0-9_-]{43}$' OR p_nonce !~ '^[A-Za-z0-9_-]{43}$'
 OR p_iat IS NULL OR p_exp IS NULL OR p_iat>v_epoch OR p_iat<v_epoch-900 OR p_exp<=v_epoch OR p_exp>p_iat+900
 THEN RAISE EXCEPTION 'invalid identity context' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM identity.login_attempt WHERE state_hash=sha256(convert_to(p_state,'UTF8')) FOR UPDATE;
 IF NOT FOUND OR a.consumed_at IS NOT NULL OR a.expires_at<=t OR a.issuer IS DISTINCT FROM p_issuer
 OR a.nonce_hash IS DISTINCT FROM sha256(convert_to(p_nonce,'UTF8'))
 OR p_iat<floor(extract(epoch FROM a.created_at))::bigint-5
 THEN RAISE EXCEPTION 'invalid or consumed login' USING ERRCODE='42501'; END IF;
 SELECT x.* INTO b FROM identity.oidc_binding x JOIN identity.membership m ON m.tenant_id=x.tenant_id AND m.subject=x.subject
 JOIN identity.organization o ON o.tenant_id=x.tenant_id
 WHERE x.issuer=p_issuer AND x.external_subject=p_external_subject AND x.tenant_id=a.tenant_id AND x.active AND m.active AND o.active;
 IF NOT FOUND THEN RAISE EXCEPTION 'unbound identity' USING ERRCODE='42501'; END IF;
 v_issue:=to_timestamp(p_iat);
 IF b.allow_mfa AND p_mfa_time IS NOT NULL AND p_mfa_time<=p_iat AND p_mfa_time>v_epoch-900 THEN
  v_auth:=to_timestamp(p_mfa_time); v_issue:=v_auth;
 END IF;
 v_session:=gen_random_uuid();
 INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at)
 VALUES(v_session,b.tenant_id,b.subject,v_issue,to_timestamp(p_exp),v_auth);
 UPDATE identity.login_attempt SET consumed_at=t WHERE state_hash=a.state_hash;
 RETURN v_session;
END $$;
ALTER FUNCTION identity.consume_login(text,text,text,text,bigint,bigint,bigint) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION identity.begin_login(text,text,text,text),identity.consume_login(text,text,text,text,bigint,bigint,bigint) FROM PUBLIC;
REVOKE ALL ON identity.oidc_binding,identity.login_attempt FROM PUBLIC;
GRANT USAGE ON SCHEMA identity TO dda_identity_broker;
GRANT EXECUTE ON FUNCTION identity.begin_login(text,text,text,text),identity.consume_login(text,text,text,text,bigint,bigint,bigint) TO dda_identity_broker;
COMMIT;
