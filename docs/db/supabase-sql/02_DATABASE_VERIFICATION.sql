-- =============================================================================
-- 02_DATABASE_VERIFICATION.sql
-- Zytuna Knowledge Club — PRD 3 Consolidated Read-Only Verification Script
--
-- SAFETY: Executes inside BEGIN READ ONLY ... COMMIT. Makes zero modifications.
-- Run after 01_PRD3_DATABASE_UPGRADE.sql (or on a fresh 00_COMPLETE_SCHEMA.sql DB)
-- in Supabase SQL Editor or psql to verify schema, RPCs, grants, RLS, and
-- financial/domain integrity.
-- =============================================================================

BEGIN READ ONLY;

-- 1. Installed schema version & platform setting
SELECT '1_schema_version' AS check_group,
       sv.version,
       sv.applied_at,
       ps.value AS platform_setting_version,
       CASE WHEN sv.version = '3.0.0' AND ps.value = '3.0.0' THEN 'PASS' ELSE 'FAIL' END AS status
  FROM public.schema_versions sv
  LEFT JOIN public.platform_settings ps ON ps.key = 'schema_version'
 WHERE sv.version = '3.0.0';

-- 2. Required PRD 3 tables & additive columns
SELECT '2_required_tables_columns' AS check_group,
       item_name,
       CASE WHEN is_present THEN 'PASS' ELSE 'FAIL' END AS status
  FROM (
    VALUES
      ('table:member_fund_memberships',         to_regclass('public.member_fund_memberships') IS NOT NULL),
      ('table:member_fund_membership_history',  to_regclass('public.member_fund_membership_history') IS NOT NULL),
      ('table:chit_draw_links',                 to_regclass('public.chit_draw_links') IS NOT NULL),
      ('table:bulk_operation_batches',          to_regclass('public.bulk_operation_batches') IS NOT NULL),
      ('table:schema_versions',                 to_regclass('public.schema_versions') IS NOT NULL),
      ('col:chit_installments.paid_paise',      EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='chit_installments' AND column_name='paid_paise')),
      ('col:transaction_meta.chit_group_id',    EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='transaction_meta' AND column_name='chit_group_id')),
      ('col:transaction_meta.chit_cycle_id',    EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='transaction_meta' AND column_name='chit_cycle_id')),
      ('col:chit_cycles.scheduled_draw_at',     EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='chit_cycles' AND column_name='scheduled_draw_at')),
      ('cat:CHIT_INSTALLMENT_WALLET',           EXISTS (SELECT 1 FROM public.transaction_categories WHERE code='CHIT_INSTALLMENT_WALLET' AND is_active))
  ) AS req(item_name, is_present);

-- 3. Required RPC functions & exact signatures + duplicate overload check
SELECT '3_rpc_overloads' AS check_group,
       p.proname,
       count(*) AS overload_count,
       string_agg(pg_get_function_identity_arguments(p.oid), ' | ') AS signatures,
       CASE WHEN count(*) = 1 THEN 'PASS' ELSE 'FAIL_DUPLICATE_OVERLOAD' END AS status
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN (
     'member_request_fund_participation', 'member_request_fund_exit',
     'member_set_fund_membership', 'bulk_fund_membership_preflight',
     'bulk_fund_membership_execute', 'member_list', 'member_detail_bundle',
     'record_money_event', 'approve_money_event', 'reverse_transaction',
     'chit_draft_roster_preview', 'chit_create_scheme_from_registry',
     'chit_sync_draft_roster', 'chit_activate_group',
     'chit_delete_group_preview', 'chit_delete_group', 'chit_bulk_delete_groups',
     'chit_record_installment', 'chit_eligible_members', 'chit_confirm_draw',
     'chit_settle_cycle', 'chit_public_draw_view', 'chit_group_detail',
     'kpi_chit', 'chit_flow_summary', 'chit_create_group', 'chit_schedule_cycles',
     'chit_run_spin', 'chit_redraw', 'chit_select_receiver_manual',
     'member_dashboard', 'member_my_chit', 'member_my_emergency', 'member_my_zythuna'
   )
 GROUP BY p.proname
 ORDER BY overload_count DESC, p.proname;

-- 4. DEF-10 check: approve_money_event must use exact memo = 'final' (never NOT LIKE '%intake%')
SELECT '4_def10_approve_money_event' AS check_group,
       pg_get_function_identity_arguments(p.oid) AS args,
       CASE
         WHEN (pg_get_functiondef(p.oid) ILIKE '%memo = ''final''%' OR pg_get_functiondef(p.oid) ILIKE '%memo=''final''%')
          AND pg_get_functiondef(p.oid) NOT ILIKE '%not like%intake%' THEN 'PASS'
         ELSE 'FAIL'
       END AS status
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public' AND p.proname = 'approve_money_event';

-- 5. RLS enabled check on all application tables
SELECT '5_rls_enabled' AS check_group,
       c.relname AS table_name,
       c.relrowsecurity AS rls_enabled,
       CASE WHEN c.relrowsecurity THEN 'PASS' ELSE 'FAIL' END AS status
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public'
   AND c.relkind = 'r'
 ORDER BY c.relrowsecurity ASC, c.relname;

-- 6. Anonymous grant audit: only chit_public_draw_view(text) + safe auth helpers if any, NEVER money/admin RPCs
SELECT '6_anon_execute_grants' AS check_group,
       p.proname,
       pg_get_function_identity_arguments(p.oid) AS args,
       CASE
         WHEN p.proname = 'chit_public_draw_view' THEN 'PASS_EXPECTED_PUBLIC_VIEWER'
         ELSE 'WARNING_REVIEW_ANON_GRANT'
       END AS status
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND has_function_privilege('anon', p.oid, 'EXECUTE')
 ORDER BY p.proname;

-- 7. Financial ledger reconciliation & missing final postings check
SELECT '7_ledger_balance' AS check_group,
       (SELECT count(*) FROM (SELECT transaction_id FROM public.ledger_entries GROUP BY transaction_id HAVING sum(debit_paise) <> sum(credit_paise)) u) AS unbalanced_txns,
       (SELECT coalesce(sum(debit_paise - credit_paise), 0) FROM public.ledger_entries) AS net_ledger_drift_paise,
       (SELECT count(*)
          FROM public.transaction_meta tm
          JOIN public.category_routing cr ON cr.category_id = tm.category_id
         WHERE tm.status = 'completed'
           AND cr.final_debit_kind IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final')
       ) AS missing_final_posting_count,
       CASE
         WHEN (SELECT count(*) FROM (SELECT transaction_id FROM public.ledger_entries GROUP BY transaction_id HAVING sum(debit_paise) <> sum(credit_paise)) u) = 0
          AND (SELECT coalesce(sum(debit_paise - credit_paise), 0) FROM public.ledger_entries) = 0
          AND (SELECT count(*)
                 FROM public.transaction_meta tm
                 JOIN public.category_routing cr ON cr.category_id = tm.category_id
                WHERE tm.status = 'completed'
                  AND cr.final_debit_kind IS NOT NULL
                  AND NOT EXISTS (SELECT 1 FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final')
              ) = 0
         THEN 'PASS' ELSE 'FAIL'
       END AS status;

-- 8. Fund participation registry summary
SELECT '8_fund_memberships_summary' AS check_group,
       fund_code,
       status,
       count(*) AS member_count
  FROM public.member_fund_memberships
 GROUP BY fund_code, status
 ORDER BY fund_code, status;

-- 9. Chit groups integrity: slots/cycles/commission/receiver uniqueness/orphans
SELECT '9_chit_groups_audit' AS check_group,
       g.id,
       g.name,
       g.status,
       g.member_slots,
       g.total_cycles,
       g.commission_bp,
       (SELECT count(*) FROM public.chit_members cm WHERE cm.group_id = g.id AND cm.status = 'active') AS active_roster_count,
       (SELECT count(*) FROM public.chit_cycles cc WHERE cc.group_id = g.id) AS cycle_row_count,
       (SELECT count(*) FROM (
          SELECT winner_member_id FROM public.chit_cycles cc
           WHERE cc.group_id = g.id AND cc.winner_member_id IS NOT NULL
           GROUP BY winner_member_id HAVING count(*) > 1
        ) dup) AS duplicate_winner_count,
       CASE WHEN g.commission_bp = 0 OR g.created_at < '2026-12-01'::timestamptz THEN 'PASS_OR_LEGACY' ELSE 'REVIEW_COMMISSION' END AS commission_check
  FROM public.chit_groups g
 ORDER BY g.created_at DESC;

-- 10. Orphaned records & chit fund pool reconciliation
SELECT '10_orphans_and_chit_pool' AS check_group,
       (SELECT count(*) FROM public.chit_installments ci WHERE NOT EXISTS (SELECT 1 FROM public.chit_members cm WHERE cm.group_id = ci.group_id AND cm.member_id = ci.member_id)) AS orphan_installments,
       (SELECT count(*) FROM public.chit_payouts cp WHERE cp.transaction_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.ledger_transactions lt WHERE lt.id = cp.transaction_id)) AS orphan_payouts,
       coalesce((SELECT public.account_balance(id) FROM public.accounts WHERE code = 'FUND-CHIT'), 0) AS fund_chit_balance_paise,
       coalesce((SELECT sum(le.credit_paise - le.debit_paise) FROM public.ledger_entries le LEFT JOIN public.transaction_meta tm ON tm.transaction_id = le.transaction_id WHERE le.account_id = (SELECT id FROM public.accounts WHERE code = 'FUND-CHIT') AND tm.chit_group_id IS NULL), 0) AS unattributed_legacy_paise;

COMMIT;
