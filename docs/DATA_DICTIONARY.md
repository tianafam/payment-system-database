# Data Dictionary (selected columns)

All amounts are in **integer Australian cents**, not floating point. Dates use timezone-aware `TIMESTAMPTZ`.

| Table | Purpose | Key columns |
|---|---|---|
| `customers` | Fictional customer reference | `customer_id` PK, `email` unique |
| `orders` | Business purchase requests | `order_id` PK, `customer_id` FK, `amount_minor`, `status` |
| `payment_providers` | Mock gateway lookup | `provider_code` PK |
| `payments` | Logical payment requests per order | `payment_id` PK, `order_id` FK, `idempotency_key`, `status` |
| `payment_attempts` | Each attempt and its outcome | `attempt_id` PK, `payment_id` FK, `attempt_number`, `failure_code` |
| `refunds` | Independent refund requests and outcomes | `refund_id` PK, `payment_id` FK, `amount_minor`, `status` |
| `accounts` | Illustrative account registry | `account_id` PK, `account_code` unique |
| `account_balances` | Cached signed balance | `account_id` PK/FK, `balance_minor` |
| `ledger_transactions` | A posted money movement | `ledger_transaction_id` PK, `reference_type`, `reference_id` |
| `ledger_entries` | Equal/opposite signed journal lines | `entry_id` PK, `ledger_transaction_id` FK, `account_id` FK, `amount_minor` |
| `payment_webhook_events` | Deduplicated fictional provider event log | `webhook_id` PK, provider + event ID unique |
| `provider_payment_reports` | Mock provider-side transaction export | `report_id` PK, provider + external payment reference unique |

**Important invariants**: one successful payment per order; `(order_id, idempotency_key)` unique; attempts keyed by `(payment_id, provider_reference)`; active refunds cannot exceed paid amount through provided function; each posted ledger transaction must balance; ledger entries can't be updated/deleted; balance snapshots are refreshed automatically on entry insert.

**Enforcement caveat:** function-based checks can be bypassed by privileged users inserting/updating tables directly. A real system also needs least-privilege roles and external payment provider controls.
