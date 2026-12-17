\set ON_ERROR_STOP on
INSERT INTO ledger.account VALUES ('a','fee_receivable','USD','FEE_RECEIVABLE'),('a','fee_revenue','USD','FEE_REVENUE'),('b','fee_receivable','USD','FEE_RECEIVABLE'),('b','fee_revenue','USD','FEE_REVENUE'),('a','client_external','USDT_TRON','CLIENT_EXTERNAL_OBSERVATION'),('a','client_clearing','USDT_TRON','CLIENT_CLEARING');
DO $$
DECLARE lines jsonb:='[{"account":"fee_receivable","asset":"USD","side":"D","units":"1600000"},{"account":"fee_revenue","asset":"USD","side":"C","units":"1600000"}]'; reversal jsonb; j bigint; k bigint;
BEGIN
 j:=ledger.post('a','first',lines);
 IF ledger.post('a','first',lines)<>j THEN RAISE EXCEPTION 'replay failure'; END IF;
 IF (SELECT count(*) FROM ledger.outbox WHERE tenant_id='a')<>1 THEN RAISE EXCEPTION 'outbox replay'; END IF;
 k:=ledger.post('b','first',lines);
 IF j=k THEN RAISE EXCEPTION 'scope collision'; END IF;
 BEGIN PERFORM ledger.post('a','first',jsonb_set(lines,'{0,units}','"1"')); RAISE EXCEPTION 'accepted imbalance'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM ledger.post('a','first',jsonb_set(jsonb_set(lines,'{0,units}','"1"'),'{1,units}','"1"')); RAISE EXCEPTION 'accepted conflicting replay'; EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN PERFORM ledger.post('a','missing',jsonb_set(lines,'{1,account}','"absent"')); RAISE EXCEPTION 'accepted missing account'; EXCEPTION WHEN foreign_key_violation THEN NULL; END;
 IF EXISTS(SELECT 1 FROM ledger.journal WHERE idempotency_key='missing') THEN RAISE EXCEPTION 'non-atomic journal'; END IF;
 BEGIN UPDATE ledger.posting SET units=1 WHERE journal_id=j; RAISE EXCEPTION 'accepted mutation'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN DELETE FROM ledger.journal WHERE journal_id=j; RAISE EXCEPTION 'accepted delete'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 reversal:=jsonb_set(jsonb_set(lines,'{0,side}','"C"'),'{1,side}','"D"');
 BEGIN PERFORM ledger.post('b','bad-reversal',reversal,j); RAISE EXCEPTION 'accepted cross-tenant reversal'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM ledger.post('a','bad-reversal',lines,j); RAISE EXCEPTION 'accepted invalid reversal'; EXCEPTION WHEN check_violation THEN NULL; END;
 PERFORM ledger.post('a','reverse',reversal,j);
 BEGIN PERFORM ledger.post('a','reverse-twice',reversal,j); RAISE EXCEPTION 'accepted duplicate reversal'; EXCEPTION WHEN unique_violation THEN NULL; END;
 IF EXISTS(SELECT 1 FROM ledger.posting GROUP BY tenant_id,journal_id,asset HAVING sum(CASE WHEN side='D' THEN units ELSE -units END)<>0) THEN RAISE EXCEPTION 'ledger imbalance'; END IF;
 IF (SELECT count(*) FROM ledger.journal)<>3 OR (SELECT count(*) FROM ledger.outbox)<>3 THEN RAISE EXCEPTION 'count mismatch'; END IF;
 RAISE NOTICE 'PASS: replay, tenant scope, balance, atomic rollback, immutability, compensations, outbox';
END $$;
CREATE ROLE dda_lab_untrusted NOLOGIN;
SET ROLE dda_lab_untrusted;
DO $$ BEGIN
 BEGIN PERFORM ledger.post('a','forged','[]'); RAISE EXCEPTION 'untrusted execution allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SELECT 'PASS: untrusted role cannot post';
