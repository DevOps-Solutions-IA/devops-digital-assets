BEGIN;
CREATE ROLE dda_web_runtime NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE TABLE identity.web_session (
 handle_hash bytea PRIMARY KEY CHECK(octet_length(handle_hash)=32),
 session_id uuid NOT NULL UNIQUE REFERENCES identity.auth_session(session_id),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
REVOKE ALL ON identity.web_session FROM PUBLIC;
GRANT SELECT,INSERT ON identity.web_session TO dda_executor;
CREATE FUNCTION identity.bind_web_session(p_handle text,p_session uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF p_handle IS NULL OR p_handle !~ '^[A-Za-z0-9_-]{43}$' OR NOT EXISTS(
 SELECT 1 FROM identity.auth_session s JOIN identity.membership m USING(tenant_id,subject)
 JOIN identity.organization o USING(tenant_id)
 WHERE s.session_id=p_session AND s.revoked_at IS NULL AND s.issued_at<=clock_timestamp() AND s.expires_at>clock_timestamp() AND m.active AND o.active)
 THEN RAISE EXCEPTION 'session denied' USING ERRCODE='42501'; END IF;
 INSERT INTO identity.web_session(handle_hash,session_id) VALUES(sha256(convert_to(p_handle,'UTF8')),p_session);
END $$;
ALTER FUNCTION identity.bind_web_session(text,uuid) OWNER TO dda_executor;
CREATE FUNCTION identity.web_context(p_handle text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('tenant',m.tenant_id,'role',m.role,
 'mfa',coalesce(s.mfa_verified_at<=clock_timestamp() AND s.mfa_verified_at>clock_timestamp()-interval '15 minutes',false),
 'expires_at',floor(extract(epoch FROM s.expires_at))::bigint,
 'client',m.role IN ('CLIENT_VIEWER','CLIENT_OPERATOR','CLIENT_APPROVER'),
 'admin',m.role IN ('COMPLIANCE_REVIEWER','FINANCE_OPERATOR','PLATFORM_AUDITOR') AND
 coalesce(s.mfa_verified_at<=clock_timestamp() AND s.mfa_verified_at>clock_timestamp()-interval '15 minutes',false))
 FROM identity.web_session w JOIN identity.auth_session s USING(session_id)
 JOIN identity.membership m USING(tenant_id,subject) JOIN identity.organization o USING(tenant_id)
 WHERE p_handle ~ '^[A-Za-z0-9_-]{43}$' AND w.handle_hash=sha256(convert_to(p_handle,'UTF8'))
 AND s.revoked_at IS NULL AND s.issued_at<=clock_timestamp() AND s.expires_at>clock_timestamp() AND m.active AND o.active
$$;
ALTER FUNCTION identity.web_context(text) OWNER TO dda_executor;
CREATE FUNCTION identity.web_logout(p_handle text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 UPDATE identity.auth_session s SET revoked_at=greatest(clock_timestamp(),s.issued_at)
 FROM identity.web_session w WHERE w.session_id=s.session_id AND s.revoked_at IS NULL
 AND p_handle ~ '^[A-Za-z0-9_-]{43}$' AND w.handle_hash=sha256(convert_to(p_handle,'UTF8'));
END $$;
ALTER FUNCTION identity.web_logout(text) OWNER TO dda_executor;
REVOKE ALL ON FUNCTION identity.bind_web_session(text,uuid),identity.web_context(text),identity.web_logout(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION identity.bind_web_session(text,uuid) TO dda_identity_broker;
GRANT USAGE ON SCHEMA identity TO dda_web_runtime;
GRANT EXECUTE ON FUNCTION identity.web_context(text),identity.web_logout(text) TO dda_web_runtime;
COMMIT;
