SET search_path TO payment_demo, public;

-- Q1. Which orders are paid vs still awaiting payment?
SELECT status, COUNT(*) AS order_count,
       SUM(amount_minor) / 100.0 AS total_order_value_aud
FROM orders GROUP BY status ORDER BY status;

-- Q2. How reliable are payment attempts by provider?
SELECT p.provider_code,
       COUNT(*) AS total_attempts,
       COUNT(*) FILTER (WHERE a.status = 'succeeded') AS successful_attempts,
       ROUND(100.0 * COUNT(*) FILTER (WHERE a.status = 'succeeded')
             / NULLIF(COUNT(*),0), 1) AS attempt_success_rate_pct
FROM payment_attempts a JOIN payments p ON p.payment_id = a.payment_id
GROUP BY p.provider_code ORDER BY p.provider_code;

-- Q3. What refund exposure remains for each successful payment?
SELECT order_number, paid_minor / 100.0 AS paid_aud,
       refunded_minor / 100.0 AS refunded_aud,
       pending_refunds_minor / 100.0 AS pending_refunds_aud,
       available_for_refund_minor / 100.0 AS available_aud
FROM v_refund_exposure ORDER BY order_number;

-- Q4. Which provider records need investigation?
SELECT * FROM v_payment_reconciliation
ORDER BY reconciliation_status, provider_code, provider_payment_id;

-- Q5. Is the ledger balanced for EVERY transaction?
SELECT lt.ledger_transaction_id, lt.reference_type, lt.reference_id,
       COUNT(le.entry_id) AS entry_count, SUM(le.amount_minor) AS net_minor
FROM ledger_transactions lt
LEFT JOIN ledger_entries le ON le.ledger_transaction_id = lt.ledger_transaction_id
GROUP BY lt.ledger_transaction_id
ORDER BY lt.ledger_transaction_id;

-- Q6. Does cached account balance match the full signed ledger?
SELECT * FROM v_balance_audit ORDER BY account_code;

-- Q7. Are provider webhook retries being deduplicated?
SELECT provider_code, provider_event_id, COUNT(*) AS stored_event_count
FROM payment_webhook_events GROUP BY provider_code, provider_event_id;

-- Q8. Which orders required more than one payment attempt?
SELECT o.order_number, p.provider_code, COUNT(a.attempt_id) AS attempts,
       STRING_AGG(a.status, ' -> ' ORDER BY a.attempt_number) AS attempt_outcomes
FROM payments p JOIN orders o ON o.order_id = p.order_id
JOIN payment_attempts a ON a.payment_id = p.payment_id
GROUP BY o.order_number, p.provider_code
HAVING COUNT(a.attempt_id) > 1;
