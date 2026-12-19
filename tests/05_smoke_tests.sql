-- These tests assert seed data and important invariants; transaction is rolled back.
-- Run after schema, functions, and seed. Exits non-zero on failed assertion.
\set ON_ERROR_STOP on
BEGIN;
SET search_path TO payment_demo, public;
DO $$
DECLARE
  v_payment_id BIGINT;
  v_order_id BIGINT;
  v_refund_id BIGINT;
  v_attempt_id BIGINT;
  v_expected_failure BOOLEAN;
  v_counts BIGINT;
BEGIN
  SELECT COUNT(*) INTO v_counts FROM orders;
  IF v_counts <> 7 THEN RAISE EXCEPTION 'Expected 7 orders; got %',v_counts; END IF;
  SELECT COUNT(*) INTO v_counts FROM payments WHERE status = 'succeeded';
  IF v_counts <> 5 THEN RAISE EXCEPTION 'Expected 5 successful payments'; END IF;
  SELECT COUNT(*) INTO v_counts FROM ledger_transactions;
  IF v_counts <> 7 THEN RAISE EXCEPTION 'Expected 7 ledger transactions'; END IF;
  IF EXISTS (SELECT 1 FROM v_balance_audit WHERE difference_minor <> 0) THEN
    RAISE EXCEPTION 'Balance snapshot does not match ledger';
  END IF;
  IF EXISTS (
    SELECT 1 FROM ledger_entries GROUP BY ledger_transaction_id
    HAVING SUM(amount_minor) <> 0 OR COUNT(*) < 2
  ) THEN RAISE EXCEPTION 'Found unbalanced ledger'; END IF;
  SELECT COUNT(*) INTO v_counts FROM payment_webhook_events;
  IF v_counts <> 1 THEN RAISE EXCEPTION 'Webhook event was not deduplicated'; END IF;
  SELECT COUNT(*) INTO v_counts FROM v_payment_reconciliation WHERE reconciliation_status <> 'MATCHED';
  IF v_counts <> 3 THEN RAISE EXCEPTION 'Expected three reconciliation exceptions'; END IF;

  SELECT o.order_id,p.payment_id INTO v_order_id,v_payment_id
  FROM orders o JOIN payments p ON p.order_id=o.order_id
  WHERE o.order_number = 'ORD-1001';
  IF begin_payment(v_order_id, 'MOCK_GATEWAY_A','checkout-1001') <> v_payment_id THEN
    RAISE EXCEPTION 'Idempotent payment returned different payment ID';
  END IF;
  SELECT attempt_id INTO v_attempt_id FROM payment_attempts WHERE payment_id=v_payment_id;
  IF record_payment_attempt(v_payment_id,'A-1001-success',TRUE) <> v_attempt_id THEN
    RAISE EXCEPTION 'Duplicate attempt was not deduplicated';
  END IF;

  v_expected_failure := FALSE;
  BEGIN
    PERFORM begin_payment(v_order_id,'MOCK_GATEWAY_A','checkout-1001-new');
  EXCEPTION WHEN raise_exception THEN v_expected_failure := TRUE;
  END;
  IF NOT v_expected_failure THEN RAISE EXCEPTION 'Accepted second payment for a paid order'; END IF;

  v_expected_failure := FALSE;
  BEGIN
    PERFORM begin_payment(v_order_id,'MOCK_GATEWAY_B','checkout-1001');
  EXCEPTION WHEN raise_exception THEN v_expected_failure := TRUE;
  END;
  IF NOT v_expected_failure THEN RAISE EXCEPTION 'Accepted idempotency key with changed provider'; END IF;

  v_expected_failure := FALSE;
  BEGIN
    PERFORM request_refund(v_payment_id,'refund-over-limit',999999);
  EXCEPTION WHEN raise_exception THEN v_expected_failure := TRUE;
  END;
  IF NOT v_expected_failure THEN RAISE EXCEPTION 'Accepted excessive refund'; END IF;

  SELECT r.refund_id INTO v_refund_id
  FROM refunds r JOIN payments p ON p.payment_id=r.payment_id
  JOIN orders o ON o.order_id=p.order_id
  WHERE o.order_number='ORD-1004' AND r.idempotency_key='refund-1004-partial';
  SELECT payment_id INTO v_payment_id FROM refunds WHERE refund_id=v_refund_id;
  IF request_refund(v_payment_id,'refund-1004-partial',1000) <> v_refund_id THEN
    RAISE EXCEPTION 'Idempotent refund returned different refund ID';
  END IF;
  v_expected_failure := FALSE;
  BEGIN
    PERFORM request_refund(v_payment_id,'refund-1004-partial',1100);
  EXCEPTION WHEN raise_exception THEN v_expected_failure := TRUE;
  END;
  IF NOT v_expected_failure THEN RAISE EXCEPTION 'Accepted refund key with changed amount'; END IF;

  v_expected_failure := FALSE;
  BEGIN
    UPDATE ledger_entries SET amount_minor=amount_minor+1 WHERE entry_id=(SELECT MIN(entry_id) FROM ledger_entries);
  EXCEPTION WHEN raise_exception THEN v_expected_failure := TRUE;
  END;
  IF NOT v_expected_failure THEN RAISE EXCEPTION 'Allowed mutation of posted ledger'; END IF;

  v_expected_failure := FALSE;
  BEGIN
    PERFORM receive_provider_event('MOCK_GATEWAY_A','event-1001','payment.failed','{}'::jsonb);
  EXCEPTION WHEN raise_exception THEN v_expected_failure := TRUE;
  END;
  IF NOT v_expected_failure THEN RAISE EXCEPTION 'Accepted reused webhook ID with different contents'; END IF;

  RAISE NOTICE 'PASS: demo counts, balanced ledger, snapshot audit, duplicate protection, refund cap, immutable journal and reconciliation.';
END;
$$;
ROLLBACK;
