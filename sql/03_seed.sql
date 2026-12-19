SET search_path TO payment_demo, public;

-- All names, order numbers, provider references, and amounts are fictional.
INSERT INTO customers(full_name,email) VALUES
('Alex Chen','alex@example.test'),
('Samira Patel','samira@example.test'),
('Jordan Lee','jordan@example.test'),
('Morgan Nguyen','morgan@example.test');

INSERT INTO payment_providers(provider_code,provider_name) VALUES
('MOCK_GATEWAY_A','Fictional gateway A'),
('MOCK_GATEWAY_B','Fictional gateway B');

INSERT INTO accounts(account_code,currency) VALUES
('EXTERNAL_CLEARING','AUD'),
('MERCHANT_FUNDS','AUD');

INSERT INTO orders(order_number, customer_id, amount_minor, currency)
SELECT x.order_number, c.customer_id, x.amount_minor, 'AUD'
FROM (VALUES
 ('ORD-1001','alex@example.test',12500::BIGINT),
 ('ORD-1002','samira@example.test',7500::BIGINT),
 ('ORD-1003','jordan@example.test',20000::BIGINT),
 ('ORD-1004','morgan@example.test',4999::BIGINT),
 ('ORD-1005','alex@example.test',8000::BIGINT),
 ('ORD-1006','samira@example.test',3000::BIGINT),
 ('ORD-1007','jordan@example.test',11000::BIGINT)
) AS x(order_number,email,amount_minor)
JOIN customers c ON c.email = x.email;

DO $$
DECLARE v_order BIGINT; v_payment BIGINT; v_refund BIGINT;
BEGIN
  -- 1001: one attempt, success. Duplicate client request returns same payment.
  SELECT order_id INTO v_order FROM orders WHERE order_number = 'ORD-1001';
  v_payment := begin_payment(v_order,'MOCK_GATEWAY_A','checkout-1001');
  PERFORM begin_payment(v_order,'MOCK_GATEWAY_A','checkout-1001');
  PERFORM record_payment_attempt(v_payment,'A-1001-success',TRUE);
  PERFORM record_payment_attempt(v_payment,'A-1001-success',TRUE);

  -- 1002: provider declines once, a subsequent attempt succeeds.
  SELECT order_id INTO v_order FROM orders WHERE order_number = 'ORD-1002';
  v_payment := begin_payment(v_order,'MOCK_GATEWAY_A','checkout-1002');
  PERFORM record_payment_attempt(v_payment,'A-1002-declined',FALSE,'DECLINED');
  PERFORM record_payment_attempt(v_payment,'A-1002-success',TRUE);

  -- 1003: pending order, not yet charged.
  SELECT order_id INTO v_order FROM orders WHERE order_number = 'ORD-1003';
  v_payment := begin_payment(v_order,'MOCK_GATEWAY_B','checkout-1003');

  -- 1004: partial refund, leaving some amount paid.
  SELECT order_id INTO v_order FROM orders WHERE order_number = 'ORD-1004';
  v_payment := begin_payment(v_order,'MOCK_GATEWAY_B','checkout-1004');
  PERFORM record_payment_attempt(v_payment,'B-1004-success',TRUE);
  v_refund := request_refund(v_payment,'refund-1004-partial',1000);
  PERFORM settle_refund(v_refund,'B-1004-refund');

  -- 1005: refund request fails; another request can then succeed.
  SELECT order_id INTO v_order FROM orders WHERE order_number = 'ORD-1005';
  v_payment := begin_payment(v_order,'MOCK_GATEWAY_A','checkout-1005');
  PERFORM record_payment_attempt(v_payment,'A-1005-success',TRUE);
  v_refund := request_refund(v_payment,'refund-1005-failed',1500);
  PERFORM fail_refund(v_refund);
  v_refund := request_refund(v_payment,'refund-1005-success',1500);
  PERFORM settle_refund(v_refund,'A-1005-refund');

  -- 1006: internal payment success; imported provider report will disagree on amount.
  SELECT order_id INTO v_order FROM orders WHERE order_number = 'ORD-1006';
  v_payment := begin_payment(v_order,'MOCK_GATEWAY_B','checkout-1006');
  PERFORM record_payment_attempt(v_payment,'B-1006-success',TRUE);

  -- 1007: no payment yet; can be used for training exercises.
END;
$$;

-- Example event with duplicate delivery (two calls, one stored row).
SELECT receive_provider_event('MOCK_GATEWAY_A','event-1001','payment.succeeded',
   '{"payment_ref":"A-1001-success"}'::jsonb);
SELECT receive_provider_event('MOCK_GATEWAY_A','event-1001','payment.succeeded',
   '{"payment_ref":"A-1001-success"}'::jsonb);

-- Synthetic provider export: matched, mismatched, missing, and provider-only records.
INSERT INTO provider_payment_reports(provider_code,provider_payment_id,amount_minor,currency,reported_status) VALUES
('MOCK_GATEWAY_A','A-1001-success',12500,'AUD','succeeded'),
('MOCK_GATEWAY_A','A-1002-success',7500,'AUD','succeeded'),
('MOCK_GATEWAY_B','B-1004-success',4999,'AUD','succeeded'),
('MOCK_GATEWAY_B','B-1006-success',3500,'AUD','succeeded'), -- deliberately differs from 3000
('MOCK_GATEWAY_B','B-9999-external-only',2400,'AUD','succeeded');
-- A-1005-success is deliberately absent from the provider report.
