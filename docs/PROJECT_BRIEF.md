# Business Analysis Project Brief

## Problem statement

When an API client retries after a timeout, or when a provider reports an inconsistent transaction, naive database structures may double-count payments, over-refund customers or create mismatched balances.

## Stakeholder roles

| Stakeholder | Goal | Important data |
|---|---|---|
| Customer support agent | Trace payment attempts and refund status | orders, payments, payment_attempts, refunds |
| Finance / reconciliation analyst | Find provider vs internal discrepancies | provider_payment_reports, v_payment_reconciliation |
| Backend engineer | Keep operations idempotent and auditable | keys, constraints, transaction functions |
| Risk / operations analyst | Quantify failure rates and unmatched payments | sql/04_analytics.sql |

## Functional requirements & acceptance criteria

| ID | Requirement | Acceptance criterion | Where implemented |
|---|---|---|---|
| R1 | Prevent duplicate logical payment requests | Reuse `(order_id, idempotency_key)`; matching request returns existing ID, changed provider is rejected | `begin_payment` |
| R2 | Retain each provider attempt | Failed then successful attempts can be inspected in order | `payment_attempts`, seed ORD-1002 |
| R3 | Avoid two successful payments for one order | Unique partial index plus order row lock | `uq_one_succeeded_payment_per_order`, `record_payment_attempt` |
| R4 | Support partial refunds without exceeding paid amount | Active refund requests plus new amount never exceed payment | `request_refund` |
| R5 | Don't equate requested refund with processed refund | Refund is recorded in ledger only upon simulated confirmation | `settle_refund` |
| R6 | Preserve auditable money movement | Equal-and-opposite entries, immutable after posting | `ledger_entries`, deferrable trigger |
| R7 | Keep balance snapshots consistent | Entries atomically update cached balances; reconciliation query shows zero difference | `trg_apply_ledger_entry`, `v_balance_audit` |
| R8 | Identify external discrepancies | Flag amounts, missing reports and provider-only rows | `v_payment_reconciliation` |
| R9 | Deduplicate repeated webhook IDs | Only one event row exists; mismatched payload for same ID is rejected | `receive_provider_event` |

## Simulated user journeys

1. **First-time success:** Customer places order, system begins payment, provider confirms success, order becomes paid, a two-entry ledger journal is posted.
2. **Retry after rejection:** An attempt fails. The same logical payment records a second attempt, which succeeds. Support can see both outcomes.
3. **Partial refund:** Finance requests a refund, which initially reserves money; after simulated provider confirmation, refund status and ledger are updated atomically.
4. **Refund fails:** Reservation is released; a new refund may be requested.
5. **Reconciliation exception:** A fictional provider file reports a different amount or a record missing internally; analyst filters exception rows.

## Non-functional goals

- **Correctness:** amounts in integer minor units, enforced uniqueness, foreign keys, row locks, DB transactions.
- **Auditability:** immutable ledger entries and separate attempt/refund history.
- **Observability:** SQL views for operational reporting and exception triage.
- **Privacy:** synthetic-only data, no payment credentials or card numbers.
- **Reproducibility:** single-machine Docker Compose, deterministic scenario types, SQL smoke tests.

## Explicit exclusions

Not a real payment processor; no bank, card network or provider API calls; no customer authentication, authorization boundary, PCI implementation, provider webhook signature verification, FX conversion, split tenders, settlement accounting, chargebacks, distributed transactions or formal concurrency stress-testing. Those are necessary work for a production system.

## Portfolio interpretation

This is a self-directed database design and SQL case study inspired by a learning article, **not** a production payment platform or a claim to have handled real customer money.
