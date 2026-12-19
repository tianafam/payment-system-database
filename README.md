# Payment System Database | SQL & Financial Data Integrity

**PostgreSQL 16 · SQL · Database Design · Transaction Integrity · Financial Reconciliation**

**Portfolio case study:** How can a database prevent duplicate logical payments, retain retry and refund history, and identify inconsistencies between internal records and a payment provider?

> **Demo project — no real payments.** This is a self-directed educational implementation using fictional AUD transactions and simulated providers. It does not connect to a bank or process real money and is not production-ready payment infrastructure.

## Explore the project — no installation needed

You can review this project entirely on GitHub. **You do not need Docker, PostgreSQL, or any programming software to view the documentation and results.**

| Start here | What you will see |
|---|---|
| **[Entity Relationship Diagram (ERD)](docs/ERD.md)** | Interactive Mermaid diagram of all 12 tables, relationships, and design assumptions |
| **[Business Requirements](docs/PROJECT_BRIEF.md)** | Business problem, scope, requirements and acceptance criteria |
| **[Data Dictionary](docs/DATA_DICTIONARY.md)** | Database entities, fields and definitions |
| **[SQL Analytics](sql/04_analytics.sql)** | Queries for payments, retries, refunds, reconciliation and ledger checks |
| **[Database Tests](tests/05_smoke_tests.sql)** | Integrity tests for duplicate prevention, refunds, ledger and reconciliation |

The main findings from the local run are summarised below. **Technical setup is optional and appears near the end of this README.**

## At a glance: observed SQL results

These results come from **fictional seed data** executed on **19 December 2026** using PostgreSQL 16 on Windows. They are not real financial performance metrics.

| Analysis | Result | Business interpretation |
|---|---|---|
| **Payment attempt success** | **5 of 6 attempts succeeded (83.33%)** | Attempt success is different from order conversion. |
| **Payment retry** | **ORD-1002:** failed first, succeeded on attempt 2 | Keeping attempt history reveals friction hidden by a final `succeeded` status. |
| **Provider reconciliation** | **3 matched / 3 exceptions** | Three cases need review rather than automatic adjustment. |
| **Amount mismatch** | Internal **A$30** vs provider **A$35** | Flags an **A$5 difference**; the correct source is not yet established. |
| **Missing provider report** | Internal **A$80** payment with no matched provider report | Missing data is not the same as zero or confirmed loss. |
| **Provider-only record** | Provider **A$24** transaction with no internal match | Flags a transaction for investigation. |
| **Partial refunds** | **A$25 refunded** across **2** of 5 paid orders | Refunds must be tracked separately to avoid over-refunding. |
| **Ledger balance audit** | **0 discrepancies** across 2 demo accounts | Cached balances agree with ledger-derived balances in the seed data. |

**Validation status:** The provided SQL smoke tests returned `PASS` locally for demo counts, balanced journals, snapshot consistency, duplicate protection, refund caps, journal immutability and reconciliation scenarios. The Docker container reported **healthy**. These tests do not establish safety under real-world concurrency or actual payment-provider integration.

## Business problem

A simple system with only `orders` and `payments` cannot explain whether a failed transaction was retried, whether a refund has already been processed, or why an external provider's report disagrees with internal records. A useful payment database must make those events traceable and protect financial invariants even when requests are repeated.

This project demonstrates a **relational database design** that separates business orders from payment requests, attempts, refunds, accounting entries and provider reports. SQL queries convert that history into actionable exception monitoring and operational insights.

## Database design

**[Open the complete 12-table ERD](docs/ERD.md)** — GitHub renders its Mermaid diagram directly. The diagram also explains why the ledger's polymorphic reference is **not** drawn as a conventional foreign key.

A simplified overview of the workflow:

```mermaid
flowchart LR
    C[Customers] --> O[Orders]
    O --> P[Payments]
    P --> A[Payment Attempts]
    P --> R[Refunds]
    P -. simulated posting .-> L[Ledger Transactions]
    L --> E[Ledger Entries]
    PR[Provider Reports] -. reconcile .-> P
```

*The dotted arrows show conceptual business flows, not enforced SQL foreign keys.*

### Reliability controls implemented

| Control | SQL / database implementation | Why it matters |
|---|---|---|
| Scoped payment idempotency | `UNIQUE(order_id, idempotency_key)` and `begin_payment()` | Repeated logical requests do not create duplicate payment rows. |
| Attempt audit trail | `payment_attempts` and `record_payment_attempt()` | Preserves attempt sequence, outcome and failure reason. |
| One full successful payment per order | Partial unique index and row locks | Restricts double-success within the provided simulated database workflow. |
| Partial refund capacity | `refunds` and `request_refund()` | Accounts for successful and pending refunds. |
| Balanced financial journal | `ledger_transactions`, `ledger_entries`, constraint triggers | Requires posted journals to balance within the AUD-only model. |
| Cached balance audit | `account_balances` and `v_balance_audit` | Checks snapshots against ledger history. |
| Provider reconciliation | `provider_payment_reports` and `v_payment_reconciliation` | Finds missing, extra and mismatched records. |
| Duplicate event tracking | `payment_webhook_events` | Records repeated fictional provider event deliveries safely. |

**Scope assumptions:** AUD-only, integer cents (`amount_minor`), one full successful payment per order, multiple attempts, partial refunds, and simplified bookkeeping accounts. There are no real customer funds or external provider integrations.

## Example SQL analysis

The project includes **eight analytical SQL queries** in **[sql/04_analytics.sql](sql/04_analytics.sql)**. Two examples:

**Find reconciliation exceptions**

```sql
SET search_path TO payment_demo, public;

SELECT provider_code,
       provider_payment_id,
       reconciliation_status,
       internal_amount_minor / 100.0 AS internal_aud,
       reported_amount_minor / 100.0 AS provider_aud
FROM v_payment_reconciliation
WHERE reconciliation_status <> 'MATCHED'
ORDER BY reconciliation_status;
```

**Check ledger versus cached balance**

```sql
SELECT account_code,
       currency,
       snapshot_minor / 100.0 AS snapshot_aud,
       ledger_minor / 100.0 AS ledger_aud,
       difference_minor / 100.0 AS difference_aud
FROM v_balance_audit
ORDER BY account_code;
```

## Project structure

```text
payment-system-database-sql/
├── README.md                   # Portfolio overview and results
├── compose.yaml                # Optional local PostgreSQL container
├── sql/
│   ├── 01_schema.sql           # 12 tables, keys, constraints and indexes
│   ├── 02_functions.sql        # Functions, triggers and analytical views
│   ├── 03_seed.sql             # Fictional transactions and scenarios
│   └── 04_analytics.sql        # Business-oriented SQL analysis
├── tests/
│   └── 05_smoke_tests.sql      # Data integrity checks
├── scripts/
│   ├── setup.ps1               # Optional Windows setup
│   └── setup.sh                # Optional macOS/Linux setup
└── docs/
    ├── ERD.md
    ├── PROJECT_BRIEF.md
    ├── DATA_DICTIONARY.md
    ├── START_HERE_VI.md
    └── CV_BULLETS.md
```

## Technical reproduction (optional)

**This section is for technical reviewers only.** Recruiters can evaluate the design and results above without running anything.

<details>
<summary><strong>Show local setup instructions (Docker + PostgreSQL 16)</strong></summary>

### Windows

1. Install and start [Docker Desktop](https://www.docker.com/products/docker-desktop/).
2. Download or clone this repository and open PowerShell in the root folder (where `compose.yaml` is located).
3. Run:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\setup.ps1
```

This creates a local PostgreSQL 16 container, runs schema/functions, loads fictional data, performs analytics and executes smoke tests. The demo PostgreSQL server binds only to `127.0.0.1:5435`.

**Warning:** `sql/01_schema.sql` drops and recreates the `payment_demo` schema. Run this **only with the local demo database**, never a real database containing important data.

### macOS / Linux

```bash
bash scripts/setup.sh
```

### Connect using a SQL client

- Host: `localhost`
- Port: `5435`
- Database: `payment_demo`
- User: `demo`
- Password: `demo_only_local_password` (**local demo credential only**)

### Manual script order

Run `sql/01_schema.sql`, `sql/02_functions.sql`, `sql/03_seed.sql`, `sql/04_analytics.sql`, then `tests/05_smoke_tests.sql` in that order against the correctly configured demo database.

</details>

## Documentation

- [Full ERD and design notes](docs/ERD.md)
- [Business requirements and acceptance criteria](docs/PROJECT_BRIEF.md)
- [Data dictionary](docs/DATA_DICTIONARY.md)
- [Vietnamese setup walkthrough](docs/START_HERE_VI.md)
- [Suggested CV bullet points](docs/CV_BULLETS.md)

## Limitations and inspiration

This is an educational database demo, **not an operational payments product**. The external payment providers and webhook events are simulated. Real deployments require provider-side idempotency, signed webhook verification, replay controls, restricted privileges, chargeback handling, operational recovery, security testing and proper concurrency testing. Database transactions alone cannot undo a payment performed externally.

The project is a self-directed implementation informed by a Vietnamese learning article supplied by the project author on payment database design, idempotency, attempts, refunds, ledger recording, balance snapshots and reconciliation. The repository contains a fictional PostgreSQL schema, logic, sample scenarios and test queries implementing those ideas.
