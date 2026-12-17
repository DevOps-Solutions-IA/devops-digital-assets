\set ON_ERROR_STOP on
DO $$ BEGIN
 IF (SELECT count(*) FROM orders.approved_order)<>1 OR (SELECT count(*) FROM orders.order_outbox)<>1 THEN RAISE EXCEPTION 'unexpected order/outbox count'; END IF;
 IF NOT EXISTS(SELECT 1 FROM orders.approved_order o JOIN orders.order_outbox e USING(tenant_id,order_id) JOIN orders.quote_terms q USING(tenant_id,quote_id)
 WHERE o.state='AWAITING_WALLET_AND_FUNDING' AND q.fee_units=2100000 AND q.total_units=102100000 AND q.delivery_units=1000000000000 AND q.wallet_ref='lab-wallet' AND e.event_type='order.client_approved.v1') THEN RAISE EXCEPTION 'incorrect persisted values'; END IF;
 BEGIN UPDATE orders.quote_terms SET fee_units=0; RAISE EXCEPTION 'mutable quote'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
 BEGIN DELETE FROM orders.order_outbox; RAISE EXCEPTION 'mutable outbox'; EXCEPTION WHEN object_not_in_prerequisite_state THEN NULL; END;
END $$;
SELECT 'PASS: one order/outbox, exact amounts, immutable data, not executable';
