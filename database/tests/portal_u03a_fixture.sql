\set ON_ERROR_STOP on
-- Synthetic approved-order snapshots for read projection only, not a lifecycle acceptance test.
CREATE ROLE lab_web_runtime LOGIN IN ROLE dda_web_runtime;
INSERT INTO identity.organization VALUES ('c',true),('d',true);
INSERT INTO identity.membership VALUES
 ('a','portal-view','CLIENT_VIEWER',true),('b','portal-op','CLIENT_OPERATOR',true),
 ('c','portal-ap','CLIENT_APPROVER',true),('c','portal-op','CLIENT_OPERATOR',true),
 ('d','portal-view','CLIENT_VIEWER',true);
INSERT INTO identity.auth_session(session_id,tenant_id,subject,issued_at,expires_at,mfa_verified_at) VALUES
 ('00000000-0000-0000-0000-000000000101','a','portal-view',now()-interval '1 minute',now()+interval '1 hour',null),
 ('00000000-0000-0000-0000-000000000102','d','portal-view',now()-interval '1 minute',now()+interval '1 hour',null),
 ('00000000-0000-0000-0000-000000000103','a','ap',now()-interval '30 minutes',now()+interval '1 hour',now()-interval '20 minutes'),
 ('00000000-0000-0000-0000-000000000104','a','op',now()-interval '1 minute',now()+interval '1 hour',null),
 ('00000000-0000-0000-0000-000000000105','a','op',now()-interval '1 minute',now()+interval '1 hour',null);
INSERT INTO identity.oidc_binding(issuer,external_subject,tenant_id,subject,allow_mfa) VALUES
 ('http://127.0.0.1:55486','synthetic-subject','b','fb',true),
 ('http://127.0.0.1:55486','synthetic-subject','c','portal-ap',true),
 ('http://127.0.0.1:55486','synthetic-subject','d','portal-view',true);
INSERT INTO compliance.assessment(tenant_id,case_ref,verdict,evidence_sha256,source,asset,limit_units,observed_at,expires_at)
 VALUES ('c','portal-case','CLEAR',repeat('d',64),'SYNTHETIC_V1','USD',9999999999999999999,now()-interval '1 minute',now()+interval '1 hour');
INSERT INTO orders.lab_quote(tenant_id,quote_id,case_ref,principal_asset,principal_units,expires_at) VALUES
 ('a','portal-a-1','order-case','USD',10000,now()+interval '5 minutes'),
 ('a','portal-a-2','order-case','USD',20000,now()+interval '5 minutes'),
 ('b','portal-b-1','case-clear','USD',30000,now()+interval '5 minutes'),
 ('c','portal-c-0a','portal-case','USD',10000,now()+interval '5 minutes'),
 ('c','portal-c-0b','portal-case','USD',20000,now()+interval '5 minutes'),
 ('c','portal-c-0c','portal-case','USD',30000,now()+interval '5 minutes'),
 ('c','portal-c-0d','portal-case','USD',40000,now()+interval '5 minutes'),
 ('c','portal-c-0e','portal-case','USD',50000,now()+interval '5 minutes'),
 ('c','portal-c-1','portal-case','USD',900719925474099300,now()+interval '5 minutes');
INSERT INTO orders.quote_terms(tenant_id,quote_id,wallet_ref,delivery_asset,delivery_units,fee_units,total_units,bps,policy_version,terms_hash)
 SELECT tenant_id,quote_id,'synthetic-wallet','USDT_TRON',CASE WHEN quote_id='portal-c-1' THEN 1234567890123456789 ELSE principal_units*100 END,0,principal_units,0,1,encode(sha256(convert_to(quote_id,'UTF8')),'hex')
 FROM orders.lab_quote WHERE quote_id LIKE 'portal-%';
INSERT INTO orders.client_acceptance(tenant_id,quote_id,terms_hash,initiator)
 SELECT tenant_id,quote_id,terms_hash,CASE WHEN tenant_id='a' THEN 'op' ELSE 'portal-op' END
 FROM orders.quote_terms WHERE quote_id LIKE 'portal-%';
-- The original active-review trigger remains enabled; provision synthetic reviewers explicitly.
INSERT INTO identity.membership VALUES ('b','portal-review','COMPLIANCE_REVIEWER',true),('c','portal-review','COMPLIANCE_REVIEWER',true);
INSERT INTO compliance.review(tenant_id,assessment_id,reviewer,decision)
 SELECT tenant_id,assessment_id,'portal-review','APPROVE'
 FROM compliance.assessment WHERE (tenant_id='b' AND case_ref='case-clear') OR (tenant_id='c' AND case_ref='portal-case');
-- Fixture-only approvals, not a compliance certification.
INSERT INTO orders.approved_order(tenant_id,quote_id,assessment_id,approver,idempotency_key,state)
 SELECT q.tenant_id,q.quote_id,(SELECT max(a.assessment_id) FROM compliance.assessment a WHERE a.tenant_id=q.tenant_id AND a.case_ref=q.case_ref),
 CASE q.tenant_id WHEN 'a' THEN 'ap' WHEN 'b' THEN 'other' ELSE 'portal-ap' END,q.quote_id,'AWAITING_WALLET_AND_FUNDING'
 FROM orders.lab_quote q WHERE q.quote_id LIKE 'portal-%' ORDER BY q.quote_id;
INSERT INTO orders.order_outbox(tenant_id,order_id,event_type) SELECT tenant_id,order_id,'order.client_approved.v1' FROM orders.approved_order WHERE quote_id LIKE 'portal-%';
INSERT INTO settlement.exception_event(tenant_id,order_id,kind) SELECT tenant_id,order_id,'PROVIDER_REORG' FROM orders.approved_order WHERE quote_id='portal-a-2';
SET SESSION AUTHORIZATION lab_oidc_broker;
SELECT identity.bind_web_session(repeat('a',43),'00000000-0000-0000-0000-000000000012');
SELECT identity.bind_web_session(repeat('b',43),'00000000-0000-0000-0000-000000000013');
SELECT identity.bind_web_session(repeat('o',43),'00000000-0000-0000-0000-000000000011');
SELECT identity.bind_web_session(repeat('v',43),'00000000-0000-0000-0000-000000000101');
SELECT identity.bind_web_session(repeat('e',43),'00000000-0000-0000-0000-000000000102');
SELECT identity.bind_web_session(repeat('n',43),'00000000-0000-0000-0000-000000000014');
SELECT identity.bind_web_session(repeat('s',43),'00000000-0000-0000-0000-000000000103');
SELECT identity.bind_web_session(repeat('f',43),'00000000-0000-0000-0000-000000000001');
SELECT identity.bind_web_session(repeat('r',43),'00000000-0000-0000-0000-000000000104');
SELECT identity.bind_web_session(repeat('x',43),'00000000-0000-0000-0000-000000000105');
RESET SESSION AUTHORIZATION;
UPDATE identity.auth_session SET revoked_at=clock_timestamp() WHERE session_id='00000000-0000-0000-0000-000000000104';
UPDATE identity.auth_session SET issued_at=clock_timestamp()-interval '3 minutes',expires_at=clock_timestamp()-interval '1 minute' WHERE session_id='00000000-0000-0000-0000-000000000105';
