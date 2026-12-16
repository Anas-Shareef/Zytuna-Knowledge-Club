-- =============================================================================
-- 26_reconcile_missing_final_postings_report.sql — Read-Only Diagnostic Report
-- Run in authorized Supabase SQL Editor to inspect:
--   1. Current fund & custody balances (check negative FUND-CHIT cause).
--   2. Summary by category of completed transactions missing final postings.
--   3. Full per-transaction list for individual owner review prior to backfill.
--   4. Unbalanced transaction verification (must return 0).
-- =============================================================================

BEGIN READ ONLY;

-- 1. Current account & fund balances (in paise and INR)
SELECT a.code,
       a.name,
       a.normal_balance,
       public.account_balance(a.id) AS balance_paise,
       round(public.account_balance(a.id) / 100.0, 2) AS balance_inr
  FROM public.accounts a
 WHERE a.owner_member_id IS NULL
 ORDER BY a.code;

-- 2. Summary of completed transactions missing `memo = 'final'` (DEF-10 footprint)
SELECT tc.code AS category_code,
       tm.module,
       cr.intake_debit_kind,
       cr.intake_credit_kind,
       cr.final_debit_kind,
       cr.final_credit_kind,
       count(*) AS affected_tx_count,
       sum(tm.amount_paise) AS missing_final_paise,
       round(sum(tm.amount_paise) / 100.0, 2) AS missing_final_inr
  FROM public.transaction_meta tm
  JOIN public.transaction_categories tc ON tc.id = tm.category_id
  JOIN public.category_routing cr ON cr.category_id = tc.id
 WHERE tm.status = 'completed'
   AND tc.code NOT IN ('ADJUSTMENT', 'REVERSAL')
   AND cr.final_debit_kind IS NOT NULL
   AND cr.final_credit_kind IS NOT NULL
   AND NOT EXISTS (
     SELECT 1 FROM public.ledger_entries le
      WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final'
   )
   AND NOT EXISTS (
     SELECT 1 FROM public.transaction_meta rm
      WHERE rm.linked_type = 'def10_remediation'
        AND rm.linked_id = tm.transaction_id
        AND rm.status = 'completed'
   )
 GROUP BY tc.code, tm.module, cr.intake_debit_kind, cr.intake_credit_kind, cr.final_debit_kind, cr.final_credit_kind
 ORDER BY affected_tx_count DESC, tc.code;

-- 3. Individual completed transactions missing final postings (validate each before backfill)
SELECT tm.transaction_id,
       lt.reference,
       tc.code AS category_code,
       tm.module,
       tm.member_id,
       m.full_name AS member_name,
       tm.amount_paise,
       tm.method,
       tm.external_ref,
       tm.linked_type,
       tm.linked_id,
       tm.decided_at,
       tm.created_at,
       (SELECT count(*) FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'intake') AS intake_legs,
       (SELECT count(*) FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final') AS final_legs
  FROM public.transaction_meta tm
  JOIN public.ledger_transactions lt ON lt.id = tm.transaction_id
  JOIN public.transaction_categories tc ON tc.id = tm.category_id
  JOIN public.category_routing cr ON cr.category_id = tc.id
  LEFT JOIN public.members m ON m.id = tm.member_id
 WHERE tm.status = 'completed'
   AND tc.code NOT IN ('ADJUSTMENT', 'REVERSAL')
   AND cr.final_debit_kind IS NOT NULL
   AND cr.final_credit_kind IS NOT NULL
   AND NOT EXISTS (
     SELECT 1 FROM public.ledger_entries le
      WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final'
   )
   AND NOT EXISTS (
     SELECT 1 FROM public.transaction_meta rm
      WHERE rm.linked_type = 'def10_remediation'
        AND rm.linked_id = tm.transaction_id
        AND rm.status = 'completed'
   )
 ORDER BY tm.created_at;

-- 4. Summary of total member pending vs available wallet balances
SELECT a.wallet_bucket,
       count(*) AS account_count,
       coalesce(sum(public.account_balance(a.id)), 0) AS total_paise
  FROM public.accounts a
 WHERE a.owner_member_id IS NOT NULL
 GROUP BY a.wallet_bucket
 ORDER BY a.wallet_bucket;

-- 5. Double-entry integrity check (must be 0)
SELECT count(*) AS unbalanced_transactions
  FROM (
    SELECT transaction_id
      FROM public.ledger_entries
     GROUP BY transaction_id
    HAVING sum(debit_paise) <> sum(credit_paise)
  ) s;

COMMIT;
