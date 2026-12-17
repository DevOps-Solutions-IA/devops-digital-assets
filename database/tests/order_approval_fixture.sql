\set ON_ERROR_STOP on
CREATE ROLE lab_quote_source LOGIN IN ROLE dda_quote_source;
CREATE ROLE lab_client_op LOGIN IN ROLE dda_client_operator;
CREATE ROLE lab_client_approver LOGIN IN ROLE dda_client_approver;
CREATE ROLE lab_client_other LOGIN IN ROLE dda_client_approver;
INSERT INTO orders.quote_source VALUES ('lab_quote_source','a',true);
INSERT INTO identity.membership VALUES ('a','op','CLIENT_OPERATOR',true),('a','ap','CLIENT_APPROVER',true),('b','other','CLIENT_APPROVER',true);
INSERT INTO identity.db_principal VALUES ('lab_client_op','a','op'),('lab_client_approver','a','ap'),('lab_client_other','b','other');
INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at) VALUES
 ('00000000-0000-0000-0000-000000000011','a','op',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds'),
 ('00000000-0000-0000-0000-000000000012','a','ap',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds'),
 ('00000000-0000-0000-0000-000000000013','b','other',now()-interval '1 minute',now()+interval '1 hour',now()-interval '30 seconds'),
 ('00000000-0000-0000-0000-000000000014','a','ap',now()-interval '1 minute',now()+interval '1 hour',null);
SET SESSION AUTHORIZATION lab_source_a;
SELECT compliance.record_synthetic('order-case','{"organization":"CLEAR","beneficiaries":"CLEAR","sanctions":"CLEAR","source_of_funds":"CLEAR"}','USD','100000000',clock_timestamp()-interval '1 minute',clock_timestamp()+interval '1 hour') AS aid \gset
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION lab_review_a;
SELECT compliance.review_assessment('00000000-0000-0000-0000-000000000008',:aid,'APPROVE');
RESET SESSION AUTHORIZATION;
