SET search_path TO payment_demo, public;

-- Add a zero-balance snapshot automatically when a new demo account is created.
CREATE OR REPLACE FUNCTION init_account_balance() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO account_balances(account_id) VALUES (NEW.account_id);
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_init_account_balance
AFTER INSERT ON accounts FOR EACH ROW EXECUTE FUNCTION init_account_balance();

-- Account snapshots change in the SAME DB transaction as entries.
CREATE OR REPLACE FUNCTION apply_ledger_entry_to_balance() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
  UPDATE account_balances
     SET balance_minor = balance_minor + NEW.amount_minor,
         updated_at = NOW()
   WHERE account_id = NEW.account_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Account balance missing for account %', NEW.account_id;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_apply_ledger_entry
AFTER INSERT ON ledger_entries
FOR EACH ROW EXECUTE FUNCTION apply_ledger_entry_to_balance();

-- Once posted, a journal cannot be changed or receive new entries.
-- A new draft can be posted only once, after its entries have been inserted.
CREATE OR REPLACE FUNCTION guard_ledger_transaction() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' OR OLD.status = 'posted' THEN
    RAISE EXCEPTION 'Posted ledger transaction is immutable';
  END IF;
  IF NEW.status <> 'posted'
     OR NEW.reference_type IS DISTINCT FROM OLD.reference_type
     OR NEW.reference_id IS DISTINCT FROM OLD.reference_id
     OR NEW.currency IS DISTINCT FROM OLD.currency THEN
    RAISE EXCEPTION 'Only draft-to-posted transition is allowed';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_guard_ledger_transaction
BEFORE UPDATE OR DELETE ON ledger_transactions
FOR EACH ROW EXECUTE FUNCTION guard_ledger_transaction();

CREATE OR REPLACE FUNCTION guard_ledger_entry() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE v_status TEXT;
BEGIN
  IF TG_OP <> 'INSERT' THEN
    RAISE EXCEPTION 'Posted ledger entry cannot be edited or deleted';
  END IF;
  SELECT status INTO v_status FROM ledger_transactions
   WHERE ledger_transaction_id = NEW.ledger_transaction_id FOR UPDATE;
  IF v_status <> 'draft' THEN
    RAISE EXCEPTION 'Cannot append entries to an already posted journal';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_guard_ledger_entry
BEFORE INSERT OR UPDATE OR DELETE ON ledger_entries
FOR EACH ROW EXECUTE FUNCTION guard_ledger_entry();

-- Deferred check: every committed journal has >=2 rows and nets to zero.
-- This validates ordinary writes, but does not replace least-privilege DB access.
CREATE OR REPLACE FUNCTION check_ledger_is_balanced() RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
  v_txn_id BIGINT;
  v_count BIGINT;
  v_total NUMERIC;
  v_status TEXT;
BEGIN
  v_txn_id := NEW.ledger_transaction_id;

  SELECT COUNT(*), COALESCE(SUM(amount_minor),0)
    INTO v_count, v_total
    FROM ledger_entries
   WHERE ledger_transaction_id = v_txn_id;

  SELECT status INTO v_status FROM ledger_transactions
   WHERE ledger_transaction_id = v_txn_id;
  IF v_status IS DISTINCT FROM 'posted' THEN
    RAISE EXCEPTION 'Ledger transaction % must be posted before commit', v_txn_id;
  END IF;
  IF v_count < 2 OR v_total <> 0 THEN
    RAISE EXCEPTION 'Unbalanced ledger transaction %: % entries, total %',
      v_txn_id, v_count, v_total;
  END IF;
  RETURN NEW;
END;
$$;
CREATE CONSTRAINT TRIGGER check_ledger_on_transaction
AFTER INSERT OR UPDATE ON ledger_transactions
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION check_ledger_is_balanced();
CREATE CONSTRAINT TRIGGER check_ledger_on_entry
AFTER INSERT ON ledger_entries
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION check_ledger_is_balanced();

-- Internal simulated accounting journal; no provider/bank integration.
CREATE OR REPLACE FUNCTION post_money_movement(
  p_reference_type TEXT, p_reference_id BIGINT, p_amount_minor BIGINT, p_currency CHAR(3)
) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE
  v_txn_id BIGINT;
  v_source BIGINT;
  v_merchant BIGINT;
  v_source_delta BIGINT;
BEGIN
  IF p_amount_minor <= 0 OR p_currency <> 'AUD' THEN
    RAISE EXCEPTION 'Invalid amount or currency';
  END IF;

  IF p_reference_type = 'payment' THEN
    PERFORM 1 FROM payments WHERE payment_id = p_reference_id
      AND status = 'succeeded' AND amount_minor = p_amount_minor AND currency = p_currency;
    IF NOT FOUND THEN RAISE EXCEPTION 'Payment is not a matching successful payment'; END IF;
    v_source_delta := -p_amount_minor;
  ELSIF p_reference_type = 'refund' THEN
    PERFORM 1 FROM refunds WHERE refund_id = p_reference_id
      AND status = 'succeeded' AND amount_minor = p_amount_minor AND currency = p_currency;
    IF NOT FOUND THEN RAISE EXCEPTION 'Refund is not a matching successful refund'; END IF;
    v_source_delta := p_amount_minor;
  ELSE
    RAISE EXCEPTION 'Unsupported ledger reference type';
  END IF;

  SELECT account_id INTO STRICT v_source FROM accounts WHERE account_code = 'EXTERNAL_CLEARING';
  SELECT account_id INTO STRICT v_merchant FROM accounts WHERE account_code = 'MERCHANT_FUNDS';

  INSERT INTO ledger_transactions(reference_type, reference_id, currency)
  VALUES (p_reference_type, p_reference_id, p_currency)
  RETURNING ledger_transaction_id INTO v_txn_id;

  -- Two signed entries, equal and opposite. Trigger maintains cached balances.
  INSERT INTO ledger_entries(ledger_transaction_id, account_id, currency, amount_minor)
  VALUES (v_txn_id, v_source, p_currency, v_source_delta),
         (v_txn_id, v_merchant, p_currency, -v_source_delta);
  UPDATE ledger_transactions SET status = 'posted', posted_at = NOW()
   WHERE ledger_transaction_id = v_txn_id;
  RETURN v_txn_id;
END;
$$;

-- Same order + idempotency key + provider => same payment_id, never a new charge.
CREATE OR REPLACE FUNCTION begin_payment(
  p_order_id BIGINT, p_provider_code TEXT, p_idempotency_key TEXT
) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE
  v_order orders%ROWTYPE;
  v_payment payments%ROWTYPE;
  v_id BIGINT;
BEGIN
  IF p_idempotency_key IS NULL OR LENGTH(p_idempotency_key) NOT BETWEEN 4 AND 255 THEN
    RAISE EXCEPTION 'Invalid idempotency key';
  END IF;
  SELECT * INTO v_order FROM orders WHERE order_id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order % not found', p_order_id; END IF;
  SELECT * INTO v_payment FROM payments
   WHERE order_id = p_order_id AND idempotency_key = p_idempotency_key;
  IF FOUND THEN
    IF v_payment.provider_code <> p_provider_code OR v_payment.amount_minor <> v_order.amount_minor
       OR v_payment.currency <> v_order.currency THEN
      RAISE EXCEPTION 'Idempotency key reused with a different request';
    END IF;
    RETURN v_payment.payment_id;
  END IF;
  IF v_order.status <> 'pending' THEN RAISE EXCEPTION 'Order is not pending'; END IF;
  INSERT INTO payments(order_id, provider_code, amount_minor, currency, idempotency_key)
  VALUES (p_order_id, p_provider_code, v_order.amount_minor, v_order.currency, p_idempotency_key)
  RETURNING payment_id INTO v_id;
  RETURN v_id;
END;
$$;

-- Record a simulated provider attempt. Locks the order first to avoid double success.
CREATE OR REPLACE FUNCTION record_payment_attempt(
  p_payment_id BIGINT, p_attempt_reference TEXT, p_success BOOLEAN,
  p_failure_code TEXT DEFAULT NULL
) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE
  v_order_id BIGINT;
  v_order orders%ROWTYPE;
  v_payment payments%ROWTYPE;
  v_existing payment_attempts%ROWTYPE;
  v_attempt_no INTEGER;
  v_attempt_id BIGINT;
  v_status TEXT;
BEGIN
  IF p_attempt_reference IS NULL OR LENGTH(TRIM(p_attempt_reference)) = 0 OR p_success IS NULL THEN
    RAISE EXCEPTION 'Attempt reference and outcome are required';
  END IF;
  IF (p_success AND p_failure_code IS NOT NULL) OR
     (NOT p_success AND p_failure_code IS NULL) THEN
    RAISE EXCEPTION 'Failure code required only for unsuccessful attempts';
  END IF;
  SELECT order_id INTO v_order_id FROM payments WHERE payment_id = p_payment_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment not found'; END IF;
  SELECT * INTO v_order FROM orders WHERE order_id = v_order_id FOR UPDATE;
  SELECT * INTO v_payment FROM payments WHERE payment_id = p_payment_id FOR UPDATE;

  SELECT * INTO v_existing FROM payment_attempts
   WHERE payment_id = p_payment_id AND provider_reference = p_attempt_reference;
  IF FOUND THEN
    IF (v_existing.status = 'succeeded') <> p_success OR
       v_existing.failure_code IS DISTINCT FROM p_failure_code THEN
      RAISE EXCEPTION 'Attempt reference reused with a different outcome';
    END IF;
    RETURN v_existing.attempt_id;
  END IF;

  IF v_payment.status IN ('succeeded','cancelled') OR v_order.status <> 'pending' THEN
    RAISE EXCEPTION 'Cannot create another attempt for a completed order/payment';
  END IF;
  SELECT COALESCE(MAX(attempt_number),0) + 1 INTO v_attempt_no
    FROM payment_attempts WHERE payment_id = p_payment_id;
  v_status := CASE WHEN p_success THEN 'succeeded' ELSE 'failed' END;
  INSERT INTO payment_attempts(payment_id, attempt_number, provider_reference, status, failure_code)
  VALUES (p_payment_id, v_attempt_no, p_attempt_reference, v_status, p_failure_code)
  RETURNING attempt_id INTO v_attempt_id;

  IF p_success THEN
    UPDATE payments SET status = 'succeeded', provider_payment_id = p_attempt_reference,
      updated_at = NOW() WHERE payment_id = p_payment_id;
    UPDATE orders SET status = 'paid', paid_at = NOW() WHERE order_id = v_order_id;
    PERFORM post_money_movement('payment', p_payment_id, v_payment.amount_minor, v_payment.currency);
  ELSE
    UPDATE payments SET status = 'processing', updated_at = NOW() WHERE payment_id = p_payment_id;
  END IF;
  RETURN v_attempt_id;
END;
$$;

-- Reserve refund capacity while requests are pending; row lock serializes requests.
CREATE OR REPLACE FUNCTION request_refund(
  p_payment_id BIGINT, p_idempotency_key TEXT, p_amount_minor BIGINT
) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE
  v_payment payments%ROWTYPE;
  v_existing refunds%ROWTYPE;
  v_reserved NUMERIC;
  v_refund_id BIGINT;
BEGIN
  IF p_amount_minor IS NULL OR p_amount_minor <= 0 THEN RAISE EXCEPTION 'Invalid refund amount'; END IF;
  IF p_idempotency_key IS NULL OR LENGTH(p_idempotency_key) NOT BETWEEN 4 AND 255 THEN
    RAISE EXCEPTION 'Invalid refund idempotency key';
  END IF;
  SELECT * INTO v_payment FROM payments WHERE payment_id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment not found'; END IF;
  SELECT * INTO v_existing FROM refunds
   WHERE payment_id = p_payment_id AND idempotency_key = p_idempotency_key;
  IF FOUND THEN
    IF v_existing.amount_minor <> p_amount_minor THEN
      RAISE EXCEPTION 'Refund idempotency key reused with another amount';
    END IF;
    RETURN v_existing.refund_id;
  END IF;
  IF v_payment.status <> 'succeeded' THEN RAISE EXCEPTION 'Only successful payments can be refunded'; END IF;
  SELECT COALESCE(SUM(amount_minor),0) INTO v_reserved FROM refunds
   WHERE payment_id = p_payment_id AND status IN ('pending','succeeded');
  IF v_reserved + p_amount_minor > v_payment.amount_minor THEN
    RAISE EXCEPTION 'Refund exceeds available paid amount';
  END IF;
  INSERT INTO refunds(payment_id, amount_minor, currency, idempotency_key)
  VALUES (p_payment_id, p_amount_minor, v_payment.currency, p_idempotency_key)
  RETURNING refund_id INTO v_refund_id;
  RETURN v_refund_id;
END;
$$;

-- Simulated provider confirmation: only now does money move in ledger.
CREATE OR REPLACE FUNCTION settle_refund(
  p_refund_id BIGINT, p_provider_refund_id TEXT
) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE
  v_payment_id BIGINT;
  v_refund refunds%ROWTYPE;
BEGIN
  IF p_provider_refund_id IS NULL OR LENGTH(TRIM(p_provider_refund_id)) = 0 THEN
    RAISE EXCEPTION 'Provider refund reference required';
  END IF;
  SELECT payment_id INTO v_payment_id FROM refunds WHERE refund_id = p_refund_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund not found'; END IF;
  PERFORM 1 FROM payments WHERE payment_id = v_payment_id FOR UPDATE;
  SELECT * INTO v_refund FROM refunds WHERE refund_id = p_refund_id FOR UPDATE;
  IF v_refund.status = 'succeeded' THEN
    IF v_refund.provider_refund_id IS DISTINCT FROM p_provider_refund_id THEN
      RAISE EXCEPTION 'Successful refund reference mismatch';
    END IF;
    RETURN p_refund_id;
  END IF;
  IF v_refund.status <> 'pending' THEN RAISE EXCEPTION 'Refund not pending'; END IF;
  UPDATE refunds SET status = 'succeeded', provider_refund_id = p_provider_refund_id,
    completed_at = NOW() WHERE refund_id = p_refund_id;
  PERFORM post_money_movement('refund', p_refund_id, v_refund.amount_minor, v_refund.currency);
  RETURN p_refund_id;
END;
$$;

CREATE OR REPLACE FUNCTION fail_refund(p_refund_id BIGINT) RETURNS BIGINT
LANGUAGE plpgsql AS $$
DECLARE
  v_payment_id BIGINT;
  v_refund refunds%ROWTYPE;
BEGIN
  SELECT payment_id INTO v_payment_id FROM refunds WHERE refund_id = p_refund_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Refund not found'; END IF;
  PERFORM 1 FROM payments WHERE payment_id = v_payment_id FOR UPDATE;
  SELECT * INTO v_refund FROM refunds WHERE refund_id = p_refund_id FOR UPDATE;
  IF v_refund.status <> 'pending' THEN RAISE EXCEPTION 'Refund not pending'; END IF;
  UPDATE refunds SET status = 'failed', completed_at = NOW() WHERE refund_id = p_refund_id;
  RETURN p_refund_id;
END;
$$;

-- Idempotent audit ingestion: duplicate provider event IDs are ignored.
CREATE OR REPLACE FUNCTION receive_provider_event(
  p_provider_code TEXT, p_event_id TEXT, p_event_type TEXT,
  p_body JSONB DEFAULT '{}'::JSONB
) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE v_id BIGINT; v_existing payment_webhook_events%ROWTYPE;
BEGIN
  INSERT INTO payment_webhook_events(provider_code, provider_event_id, event_type, event_body)
  VALUES (p_provider_code, p_event_id, p_event_type, p_body)
  ON CONFLICT (provider_code, provider_event_id) DO NOTHING
  RETURNING webhook_id INTO v_id;
  IF v_id IS NULL THEN
    SELECT * INTO v_existing FROM payment_webhook_events
    WHERE provider_code = p_provider_code AND provider_event_id = p_event_id;
    IF v_existing.event_type IS DISTINCT FROM p_event_type
       OR v_existing.event_body IS DISTINCT FROM p_body THEN
      RAISE EXCEPTION 'Provider event id reused with different payload';
    END IF;
    v_id := v_existing.webhook_id;
  END IF;
  RETURN v_id;
END;
$$;

-- Business-facing read models and data-quality/reconciliation checks.
CREATE OR REPLACE VIEW v_refund_exposure AS
SELECT p.payment_id, o.order_number, p.amount_minor AS paid_minor,
  COALESCE(SUM(r.amount_minor) FILTER (WHERE r.status = 'succeeded'),0)::BIGINT AS refunded_minor,
  COALESCE(SUM(r.amount_minor) FILTER (WHERE r.status = 'pending'),0)::BIGINT AS pending_refunds_minor,
  p.amount_minor - COALESCE(SUM(r.amount_minor) FILTER
    (WHERE r.status IN ('pending','succeeded')),0)::BIGINT AS available_for_refund_minor
FROM payments p JOIN orders o ON o.order_id = p.order_id
LEFT JOIN refunds r ON r.payment_id = p.payment_id
WHERE p.status = 'succeeded'
GROUP BY p.payment_id, o.order_number, p.amount_minor;

CREATE OR REPLACE VIEW v_balance_audit AS
SELECT a.account_code, a.currency,
  b.balance_minor AS snapshot_minor,
  COALESCE(SUM(le.amount_minor),0)::BIGINT AS ledger_minor,
  b.balance_minor - COALESCE(SUM(le.amount_minor),0)::BIGINT AS difference_minor
FROM accounts a JOIN account_balances b ON a.account_id = b.account_id
LEFT JOIN ledger_entries le ON le.account_id = a.account_id
GROUP BY a.account_id, a.account_code, a.currency, b.balance_minor;

CREATE OR REPLACE VIEW v_payment_reconciliation AS
SELECT COALESCE(p.provider_code,r.provider_code) AS provider_code,
       COALESCE(p.provider_payment_id,r.provider_payment_id) AS provider_payment_id,
       p.payment_id, p.amount_minor AS internal_amount_minor,
       r.amount_minor AS reported_amount_minor,
       CASE
         WHEN p.payment_id IS NULL THEN 'PROVIDER_ONLY'
         WHEN r.report_id IS NULL THEN 'MISSING_PROVIDER_REPORT'
         WHEN p.currency <> r.currency THEN 'CURRENCY_MISMATCH'
         WHEN p.amount_minor <> r.amount_minor THEN 'AMOUNT_MISMATCH'
         WHEN r.reported_status <> 'succeeded' THEN 'STATUS_MISMATCH'
         ELSE 'MATCHED'
       END AS reconciliation_status
FROM (SELECT * FROM payments WHERE status = 'succeeded') p
FULL OUTER JOIN provider_payment_reports r
  ON p.provider_code = r.provider_code
 AND p.provider_payment_id = r.provider_payment_id;
