BEGIN;
-- Row-level SHARE locks serialize session insertion with revocation triggers.
-- Only the existing NOLOGIN definer receives the minimum column UPDATE privilege.
GRANT UPDATE(active) ON identity.oidc_binding,identity.membership,identity.organization TO dda_executor;
CREATE OR REPLACE FUNCTION identity.consume_login(p_state text,p_nonce text,p_issuer text,p_external_subject text,p_iat bigint,p_exp bigint,p_mfa_time bigint)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE a identity.login_attempt%ROWTYPE; b identity.oidc_binding%ROWTYPE; t timestamptz:=clock_timestamp(); v_epoch bigint; v_session uuid; v_auth timestamptz; v_issue timestamptz;
BEGIN
 IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'read committed required' USING ERRCODE='25000'; END IF;
 v_epoch:=floor(extract(epoch FROM t))::bigint;
 IF p_state IS NULL OR p_nonce IS NULL OR p_state !~ '^[A-Za-z0-9_-]{43}$' OR p_nonce !~ '^[A-Za-z0-9_-]{43}$'
 OR p_iat IS NULL OR p_exp IS NULL OR p_iat>v_epoch OR p_iat<v_epoch-900 OR p_exp<=v_epoch OR p_exp>p_iat+900
 THEN RAISE EXCEPTION 'invalid identity context' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM identity.login_attempt WHERE state_hash=sha256(convert_to(p_state,'UTF8')) FOR UPDATE;
 t:=clock_timestamp();
 v_epoch:=floor(extract(epoch FROM t))::bigint;
 IF NOT FOUND OR p_exp<=v_epoch OR p_iat<v_epoch-900 OR a.consumed_at IS NOT NULL OR a.expires_at<=t OR a.issuer IS DISTINCT FROM p_issuer
 OR a.nonce_hash IS DISTINCT FROM sha256(convert_to(p_nonce,'UTF8'))
 OR p_iat<floor(extract(epoch FROM a.created_at))::bigint-5
 THEN RAISE EXCEPTION 'invalid or consumed login' USING ERRCODE='42501'; END IF;
 SELECT x.* INTO b FROM identity.oidc_binding x JOIN identity.membership m ON m.tenant_id=x.tenant_id AND m.subject=x.subject
 JOIN identity.organization o ON o.tenant_id=x.tenant_id
 WHERE x.issuer=p_issuer AND x.external_subject=p_external_subject AND x.tenant_id=a.tenant_id AND x.active AND m.active AND o.active FOR SHARE OF x,m,o;
 IF NOT FOUND THEN RAISE EXCEPTION 'unbound identity' USING ERRCODE='42501'; END IF;
 t:=clock_timestamp(); v_epoch:=floor(extract(epoch FROM t))::bigint;
 IF p_exp<=v_epoch OR p_iat<v_epoch-900 OR a.expires_at<=t
 THEN RAISE EXCEPTION 'expired identity context' USING ERRCODE='42501'; END IF;
 v_issue:=to_timestamp(p_iat);
 IF b.allow_mfa AND p_mfa_time IS NOT NULL AND p_mfa_time<=p_iat AND p_mfa_time>v_epoch-900 THEN
  v_auth:=to_timestamp(p_mfa_time); v_issue:=v_auth;
 END IF;
 v_session:=gen_random_uuid();
 INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at)
 VALUES(v_session,b.tenant_id,b.subject,v_issue,to_timestamp(p_exp),v_auth);
 t:=clock_timestamp(); v_epoch:=floor(extract(epoch FROM t))::bigint;
 IF p_exp<=v_epoch OR p_iat<v_epoch-900 OR a.expires_at<=t
 THEN RAISE EXCEPTION 'expired identity context' USING ERRCODE='42501'; END IF;
 UPDATE identity.login_attempt SET consumed_at=t WHERE state_hash=a.state_hash;
 RETURN v_session;
END $$;
COMMIT;
