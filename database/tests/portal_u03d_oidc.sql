\set ON_ERROR_STOP on
-- Distinct OIDC approver for tenant a; default synthetic-subject remains the operator.
INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa)
 VALUES ('http://127.0.0.1:55486','synthetic-approver','a','ap',true);
