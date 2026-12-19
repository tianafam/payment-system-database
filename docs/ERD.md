# Entity Relationship Diagram (ERD)

**Payment System Database | PostgreSQL 16 | Portfolio demo**

This ERD documents a **fictional, AUD-only payment workflow**. Amounts are stored as integer AUD cents (`amount_minor`), not floating-point values. It highlights the main fields and enforced foreign-key relationships; for the complete table definitions and constraints, see `sql/01_schema.sql`.

```mermaid
erDiagram
    CUSTOMERS ||--o{ ORDERS : places
    ORDERS ||--o{ PAYMENTS : requests
    PAYMENT_PROVIDERS ||--o{ PAYMENTS : processes
    PAYMENTS ||--o{ PAYMENT_ATTEMPTS : records
    PAYMENTS ||--o{ REFUNDS : may_have
    PAYMENT_PROVIDERS ||--o{ PAYMENT_WEBHOOK_EVENTS : sends
    PAYMENT_PROVIDERS ||--o{ PROVIDER_PAYMENT_REPORTS : reports
    ACCOUNTS ||--|| ACCOUNT_BALANCES : cached_balance
    LEDGER_TRANSACTIONS ||--|{ LEDGER_ENTRIES : includes
    ACCOUNTS ||--o{ LEDGER_ENTRIES : posts_to

    CUSTOMERS {
        bigint customer_id PK
        text full_name
        text email UK
    }
    ORDERS {
        bigint order_id PK
        text order_number UK
        bigint customer_id FK
        bigint amount_minor
        char currency
        text status
    }
    PAYMENT_PROVIDERS {
        text provider_code PK
        text provider_name
    }
    PAYMENTS {
        bigint payment_id PK
        bigint order_id FK
        text provider_code FK
        bigint amount_minor
        char currency
        text idempotency_key
        text provider_payment_id
        text status
    }
    PAYMENT_ATTEMPTS {
        bigint attempt_id PK
        bigint payment_id FK
        int attempt_number
        text provider_reference
        text status
        text failure_code
    }
    REFUNDS {
        bigint refund_id PK
        bigint payment_id FK
        bigint amount_minor
        char currency
        text idempotency_key
        text status
    }
    ACCOUNTS {
        bigint account_id PK
        text account_code UK
        char currency
    }
    ACCOUNT_BALANCES {
        bigint account_id PK, FK
        bigint balance_minor
    }
    LEDGER_TRANSACTIONS {
        bigint ledger_transaction_id PK
        text reference_type
        bigint reference_id
        char currency
        text status
    }
    LEDGER_ENTRIES {
        bigint entry_id PK
        bigint ledger_transaction_id FK
        bigint account_id FK
        char currency
        bigint amount_minor
    }
    PAYMENT_WEBHOOK_EVENTS {
        bigint webhook_id PK
        text provider_code FK
        text provider_event_id
        text event_type
    }
    PROVIDER_PAYMENT_REPORTS {
        bigint report_id PK
        text provider_code FK
        text provider_payment_id
        bigint amount_minor
        text reported_status
    }
```

## How to read the ERD

- **The left-hand group** models customers, orders, payments, payment attempts, refunds, providers, webhook events, and provider reports.
- **The right-hand group** models accounting accounts, balance snapshots, financial journals, and ledger entries.
- The two groups are shown separately **on purpose**. `ledger_transactions(reference_type, reference_id)` uses a **polymorphic reference** to either `payments` or `refunds`; it is **not** a conventional foreign key. Drawing a normal FK line from `ledger_transactions` to both tables would inaccurately describe the implemented schema. The provided posting function validates the referenced successful event.
- `PK` = primary key; `FK` = foreign key; `UK` = unique key. **Only representative columns are shown**, so use `sql/01_schema.sql` as the source of truth for every column and constraint.

## Core business rules and implementation limits

1. **One full successful payment per order.** An order can have multiple payment requests or retries, but a partial unique index and row locking in the provided functions prevent two payments from being marked successful for the same order in this database.
2. **Idempotency is scoped.** The database enforces uniqueness for `(order_id, idempotency_key)` on payments and `(payment_id, idempotency_key)` on refunds. Idempotency within this database does not guarantee an external provider will never charge twice.
3. **Partial refunds are supported.** Successful refunds and pending refund reservations are considered when calculating remaining refundable value.
4. **Ledger entries are signed and balanced.** Posted journals require at least two entries and must sum to zero. Balance snapshots are updated when ledger entries are posted, so they can be audited against the journal.
5. **The provider integration is simulated.** Webhook events and provider reports are fictional. A production system would also need provider-side idempotency, signed-webhook verification, replay handling, secure access controls, reconciliation, and operational recovery.
6. **The accounting accounts are illustrative.** `EXTERNAL_CLEARING` and `MERCHANT_FUNDS` are demo bookkeeping accounts, not real user balances or bank accounts.

## Viewing the diagram

- **On GitHub:** Upload this entire `ERD.md` file. GitHub renders the fenced `mermaid` section as a diagram and shows the title and notes as readable documentation.
- **In Mermaid Live Editor:** Copy **only the code starting at `erDiagram` and ending with the final `}`**, without the opening/closing triple backticks or the surrounding Markdown headings and notes.
- **For portfolio exports:** Use *Fit to screen* or export as **SVG** to avoid cutting off the top of large tables.
