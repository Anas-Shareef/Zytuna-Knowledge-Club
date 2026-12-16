# Zytuna Knowledge Club — PRD 3 Delivery, Compatibility & Reconciliation Report

**Branch:** `feat/prd3-member-based-chit` (branched from `feat/super-admin-finance-chit-v2`)  
**Schema Target Version:** `3.0.0`

## 1. Source Audit & Defects Resolved in Codebase

1. **Inflow Chart Flat Zero Line on Single Month (`₹500` Card + Flat `₹0` Line)**
   - **Root Cause Found:** In [src/components/charts/index.tsx](file:///d:/zytuna%20web/src/components/charts/index.tsx), `AreaTrendChart` evaluated `points.length >= 2 ? points : [{ label: "Start", primary: 0, secondary: 0 }, { label: "Current", primary: 0, secondary: 0 }]`. Whenever `series_inflow_outflow('chit', 'month')` returned a single monthly bucket (1 point = ₹500), `InflowChart` computed `headlineValue = "₹500"` from `points`, while `AreaTrendChart` discarded the point and plotted a flat zero line.
   - **Fix Applied:** `AreaTrendChart` now prepends `{ label: "Prior", primary: 0, secondary: 0 }` and keeps `points[0]` when `points.length === 1`. Additionally, the Chit page now uses `ChitInflowOutflowSection` powered by `chit_flow_summary` (`Opening + External Inflow + Wallet Transfers - Outflow + Signed Reversals = Closing Balance`) with scheme/date/bucket filters and data table.

2. **Invalid Payment Method `'bank_transfer'` in Chit Collections & Payouts**
   - **Root Cause Found:** [src/components/chit-spin-panel.tsx](file:///d:/zytuna%20web/src/components/chit-spin-panel.tsx) sent `'bank_transfer'` to `chit_record_installment` and `chit_settle_cycle`, whereas `public.payment_methods` seeds `'upi'`, `'bank'`, `'cash'`, `'wallet'`, `'cheque'`.
   - **Fix Applied:** Updated Collections ([RecordChitPaymentPanel](file:///d:/zytuna%20web/src/components/chit-payment-panel.tsx)) and Payouts to pass `'bank'`.

3. **DEF-10 Approval Ledger Posting & Reversal Installment Balance**
   - **Fix Consolidated:** [01_PRD3_DATABASE_UPGRADE.sql](file:///d:/zytuna%20web/docs/db/supabase-sql/01_PRD3_DATABASE_UPGRADE.sql) consolidates the exact `memo = 'final'` check in `approve_money_event`, adds `chit_group_id` and `chit_cycle_id` attribution on `transaction_meta`, supports partial and wallet-transferred chit installments (`CHIT_INSTALLMENT_WALLET`), and updates `reverse_transaction` so voiding a chit installment payment propagates `chit_group_id`/`chit_cycle_id` to the reversal entry and restores `chit_installments.paid_paise` and `status`.

## 2. Consolidated Database Deliverables (`docs/db/supabase-sql/`)

| Deliverable | Execution Context | Status |
| :--- | :--- | :--- |
| [`00_COMPLETE_SCHEMA.sql`](file:///d:/zytuna%20web/docs/db/supabase-sql/00_COMPLETE_SCHEMA.sql) | **Fresh database installations ONLY** (fails loudly if `public.members` exists) | Authored (`PASS`); live fresh-DB run `BLOCKED` (no local/remote Postgres access) |
| [`01_PRD3_DATABASE_UPGRADE.sql`](file:///d:/zytuna%20web/docs/db/supabase-sql/01_PRD3_DATABASE_UPGRADE.sql) | **Single transactional (`BEGIN ... COMMIT`) idempotent upgrade** for existing Supabase DB (`3.0.0`) | Authored (`PASS`); live Supabase SQL Editor run `BLOCKED` |
| [`02_DATABASE_VERIFICATION.sql`](file:///d:/zytuna%20web/docs/db/supabase-sql/02_DATABASE_VERIFICATION.sql) | **Read-only (`BEGIN READ ONLY; ... COMMIT;`)** post-upgrade verification | Authored (`PASS`); live execution `BLOCKED` |
| [`staging/03_PRD3_STAGING_INTEGRATION_TESTS.sql`](file:///d:/zytuna%20web/docs/db/supabase-sql/staging/03_PRD3_STAGING_INTEGRATION_TESTS.sql) | **Staging-only rollback tests (`BEGIN; ... ROLLBACK;`)** for Acceptance Tests 1–10 | Authored (`PASS`); live execution `BLOCKED` |

## 3. Compatibility & Financial Reconciliation Summary

- **Legacy Group Preservation:** `Zytuna Monthly Chit (Dev)` (3 slots / 6 cycles) and any existing historical `commission_bp` rows remain intact (`zytuna_guard_new_chit_commission` applies strictly to new `INSERT`s and enforces parity on 0%-commission equal-cycle schemes).
- **Group-Scoped Pot Isolation:** `chit_settle_cycle` verifies BOTH `FUND-CHIT` global pool balance AND `group_verified_collected - group_disbursed >= payout_paise` before creating any payout transaction.
- **Non-Destructive Membership Backfill:** Existing wallet accounts map to `wallet = approved`; active legacy chit group enrollments map to `chit = requested` pending owner confirmation without silently enrolling non-participating students or mutating active scheme rosters.
- **Unattributed Legacy Ledger Entries:** `chit_flow_summary` backfills `transaction_meta.chit_group_id` via `linked_id` (`chit_installment` / `chit_cycle`) during `01_PRD3_DATABASE_UPGRADE.sql` and flags any remaining unattributed `FUND-CHIT` balance in `unattributed_legacy_paise` instead of fabricating scheme numbers.

## 4. Exact Environment Blockers (Not Bypassed)

1. **Live Supabase / PostgreSQL Execution (`BLOCKED`):** Workspace has no `.env` / staging `VITE_SUPABASE_URL` / `VITE_SUPABASE_ANON_KEY`, no database URL, and no `psql` / `supabase` / `docker` binary installed locally. Owner/operator must run `00_read_only_preflight.sql`, `01_PRD3_DATABASE_UPGRADE.sql`, and `02_DATABASE_VERIFICATION.sql` on staging Supabase first.
2. **Vercel Project Mismatch (`BLOCKED`):** `.vercel/project.json` in this workspace links to `luca-glow-s-projects/zytuna-finance` (`prj_aN8qkQiiH1el35wmwXqofV5PHs4l`, zero env vars configured) rather than the production target `https://zytuna-knowledge-club-7fbx.vercel.app` (`https://vercel.com/zytuna-knowledge-club/~/deployments`). No deployment was pushed to the wrong Vercel project.
3. **Authenticated Browser E2E Screenshots (`BLOCKED`):** Cannot run authenticated end-to-end tests against a live Supabase backend from this environment without staging credentials and target preview deployment.
