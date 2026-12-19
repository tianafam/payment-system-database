-- Payment System Database | PostgreSQL 16+ | DEMO ONLY
-- This script is destructive to the payment_demo schema. Use a dedicated local DB.
DROP SCHEMA IF EXISTS payment_demo CASCADE;
CREATE SCHEMA payment_demo;
SET search_path TO payment_demo, public;

CREATE TABLE customers (
  customer_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  full_name TEXT NOT NULL,
  email TEXT NOT NULL UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE orders (
  order_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  order_number TEXT NOT NULL UNIQUE,
  customer_id BIGINT NOT NULL REFERENCES customers(customer_id),
  amount_minor BIGINT NOT NULL CHECK (amount_minor > 0),
  currency CHAR(3) NOT NULL DEFAULT 'AUD' CHECK (currency = 'AUD'),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'paid', 'cancelled')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  paid_at TIMESTAMPTZ
);

CREATE TABLE payment_providers (
  provider_code TEXT PRIMARY KEY,
  provider_name TEXT NOT NULL
);

CREATE TABLE payments (
  payment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  order_id BIGINT NOT NULL REFERENCES orders(order_id),
  provider_code TEXT NOT NULL REFERENCES payment_providers(provider_code),
  amount_minor BIGINT NOT NULL CHECK (amount_minor > 0),
  currency CHAR(3) NOT NULL CHECK (currency = 'AUD'),
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'processing', 'succeeded', 'failed', 'cancelled')),
  idempotency_key TEXT NOT NULL CHECK (LENGTH(idempotency_key) BETWEEN 4 AND 255),
  provider_payment_id TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (order_id, idempotency_key),
  UNIQUE (provider_code, provider_payment_id)
);
-- Demo business rule: one full successful payment per order (no split payments).
CREATE UNIQUE INDEX uq_one_succeeded_payment_per_order
  ON payments(order_id) WHERE status = 'succeeded';

CREATE TABLE payment_attempts (
  attempt_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  payment_id BIGINT NOT NULL REFERENCES payments(payment_id),
  attempt_number INTEGER NOT NULL CHECK (attempt_number > 0),
  provider_reference TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('succeeded', 'failed')),
  failure_code TEXT,
  attempted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (payment_id, attempt_number),
  UNIQUE (payment_id, provider_reference),
  CHECK ((status = 'failed') = (failure_code IS NOT NULL))
);

CREATE TABLE refunds (
  refund_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  payment_id BIGINT NOT NULL REFERENCES payments(payment_id),
  amount_minor BIGINT NOT NULL CHECK (amount_minor > 0),
  currency CHAR(3) NOT NULL CHECK (currency = 'AUD'),
  idempotency_key TEXT NOT NULL CHECK (LENGTH(idempotency_key) BETWEEN 4 AND 255),
  provider_refund_id TEXT,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'succeeded', 'failed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at TIMESTAMPTZ,
  UNIQUE (payment_id, idempotency_key),
  UNIQUE (payment_id, provider_refund_id)
);

CREATE TABLE accounts (
  account_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  account_code TEXT NOT NULL UNIQUE,
  currency CHAR(3) NOT NULL DEFAULT 'AUD' CHECK (currency = 'AUD'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (account_id, currency)
);

CREATE TABLE account_balances (
  account_id BIGINT PRIMARY KEY REFERENCES accounts(account_id),
  balance_minor BIGINT NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE ledger_transactions (
  ledger_transaction_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  reference_type TEXT NOT NULL CHECK (reference_type IN ('payment', 'refund')),
  reference_id BIGINT NOT NULL,
  currency CHAR(3) NOT NULL CHECK (currency = 'AUD'),
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted')),
  posted_at TIMESTAMPTZ,
  UNIQUE (reference_type, reference_id),
  UNIQUE (ledger_transaction_id, currency)
);

CREATE TABLE ledger_entries (
  entry_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ledger_transaction_id BIGINT NOT NULL,
  account_id BIGINT NOT NULL,
  currency CHAR(3) NOT NULL CHECK (currency = 'AUD'),
  amount_minor BIGINT NOT NULL CHECK (amount_minor <> 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  FOREIGN KEY (ledger_transaction_id, currency)
    REFERENCES ledger_transactions(ledger_transaction_id, currency),
  FOREIGN KEY (account_id, currency)
    REFERENCES accounts(account_id, currency)
);
CREATE INDEX idx_ledger_entries_account ON ledger_entries(account_id);
CREATE INDEX idx_ledger_entries_transaction ON ledger_entries(ledger_transaction_id);

-- Incoming provider events are stored for audit; they do not automatically move money.
CREATE TABLE payment_webhook_events (
  webhook_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  provider_code TEXT NOT NULL REFERENCES payment_providers(provider_code),
  provider_event_id TEXT NOT NULL,
  event_type TEXT NOT NULL,
  event_body JSONB NOT NULL DEFAULT '{}'::JSONB,
  received_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (provider_code, provider_event_id)
);

-- Fictional external-provider import used only for illustrating reconciliation.
CREATE TABLE provider_payment_reports (
  report_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  provider_code TEXT NOT NULL REFERENCES payment_providers(provider_code),
  provider_payment_id TEXT NOT NULL,
  amount_minor BIGINT NOT NULL CHECK (amount_minor > 0),
  currency CHAR(3) NOT NULL CHECK (currency = 'AUD'),
  reported_status TEXT NOT NULL CHECK (reported_status IN ('succeeded', 'failed')),
  imported_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (provider_code, provider_payment_id)
);

CREATE INDEX idx_payments_order_status ON payments(order_id, status);
CREATE INDEX idx_refunds_payment_status ON refunds(payment_id, status);
CREATE INDEX idx_orders_created_at ON orders(created_at);

COMMENT ON SCHEMA payment_demo IS 'Portfolio-only simulated payment database. No real payments or personal data.';
COMMENT ON TABLE account_balances IS 'Signed demo book balances; not real bank balances or customer funds.';
