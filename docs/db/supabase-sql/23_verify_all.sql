-- =============================================================================
-- 23_verify_all.sql — Read-only post-migration verification suite (Migrations 18-22)
-- Run in authorized Supabase SQL Editor AFTER running 18, 19, 20, 21, 22.
-- Does NOT mutate financial rows or drop schema objects.
-- Resolves DEF-01: distinguishes intentional RLS-protected read-only SELECT on
-- chit_draw_links and the intentional anon read projection chit_public_draw_view
-- from unauthorized direct table/RPC exposure.
-- =============================================================================

BEGIN READ ONLY;

-- 1. Verify RLS is enabled on new tables added in migrations 19, 21, 22
SELECT c.relname AS table_name,
       c.relrowsecurity AS rls_enabled
  FROM pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public'
   AND c.relname IN ('bulk_operation_batches', 'chit_draw_links', 'notification_campaigns')
 ORDER BY c.relname;
-- Expect all 3 rows with rls_enabled = true.

-- 2. Inspect RLS policies protecting new tables
SELECT tablename, policyname, cmd, roles
  FROM pg_policies
 WHERE schemaname = 'public'
   AND tablename IN ('bulk_operation_batches', 'chit_draw_links', 'notification_campaigns')
 ORDER BY tablename, policyname;
-- Expect chit_draw_links -> staff_read_chit_draw_links (SELECT, authenticated, has_permission('chit','view')).

-- 3. Verify UNEXPECTED table grants on new protected tables = 0 rows.
-- Intentional sole exception: authenticated SELECT on chit_draw_links (guarded by staff RLS).
SELECT table_name, grantee, privilege_type
  FROM information_schema.role_table_grants
 WHERE table_schema = 'public'
   AND table_name IN ('bulk_operation_batches', 'chit_draw_links', 'notification_campaigns')
   AND grantee IN ('anon', 'PUBLIC', 'authenticated')
   AND NOT (
     table_name = 'chit_draw_links'
     AND grantee = 'authenticated'
     AND privilege_type = 'SELECT'
   );
-- Expect 0 rows: zero anon/PUBLIC grants and zero INSERT/UPDATE/DELETE grants.

-- 4. Verify SECURITY DEFINER functions from 18-22 privileges.
-- Intentional anon exception: ONLY chit_public_draw_view(text) (narrow token-gated projection).
SELECT p.proname,
       pg_get_function_identity_arguments(p.oid) AS args,
       p.prosecdef AS is_security_definer,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec,
       CASE
         WHEN p.proname IN ('zytuna_guard_new_chit_commission', 'chit_spin_internal')
           THEN (NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'))
         WHEN p.proname = 'chit_public_draw_view'
           THEN (has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE'))
         ELSE (NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE'))
       END AS privilege_check_passed
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN (
     'zytuna_guard_new_chit_commission',
     'zytuna_create_finance_category',
     'zytuna_bulk_deactivate_finance_categories',
     'zytuna_update_finance_category',
     'zytuna_set_finance_category_active',
     'zytuna_bulk_finance_categories',
     'finance_categories_list',
     'transaction_detail',
     'cancel_pending_transaction',
     'bulk_transaction_action',
     'role_template_upsert',
     'role_template_clone',
     'role_template_set_archived',
     'role_template_bulk_archive',
     'member_create',
     'member_archive',
     'member_restore',
     'member_hard_delete_unused',
     'bulk_members_preflight',
     'bulk_members_execute',
     'bulk_admins_preflight',
     'bulk_admins_execute',
     'chit_create_group',
     'chit_schedule_cycles',
     'chit_edit_group',
     'chit_activate_group',
     'chit_remove_member',
     'chit_archive_group',
     'chit_eligible_members',
     'chit_spin_internal',
     'chit_run_spin',
     'chit_redraw',
     'chit_select_receiver_manual',
     'chit_confirm_draw',
     'chit_settle_cycle',
     'chit_group_detail',
     'chit_create_draw_link',
     'chit_revoke_draw_link',
     'chit_public_draw_view',
     'chit_bulk_enroll_members',
     'chit_bulk_group_action',
     'emergency_create_draft',
     'emergency_update_draft',
     'emergency_cancel_request',
     'bulk_emergency_action',
     'zf_cancel_contribution',
     'bulk_zythuna_action',
     'expense_create_draft',
     'expense_update_draft',
     'expense_cancel',
     'bulk_expense_action',
     'bulk_wallet_freeze',
     'bulk_approval_reject',
     'notification_campaign_list',
     'notification_campaign_upsert',
     'notification_campaign_dispatch',
     'notification_campaign_action',
     'saved_view_list',
     'saved_view_upsert',
     'saved_view_delete',
     'settings_reset_defaults',
     'approve_money_event',
     'audit_completed_missing_final_legs'
   )
 ORDER BY p.proname;
-- Expect privilege_check_passed = true for EVERY returned function row.

-- 5. Verify hard-fail privilege assertion (raises exception if ANY function fails privilege_check_passed)
DO $$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(p.proname, ', ')
    INTO v_bad
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public'
     AND p.proname IN (
       'zytuna_guard_new_chit_commission','zytuna_create_finance_category',
       'zytuna_bulk_deactivate_finance_categories','zytuna_update_finance_category',
       'zytuna_set_finance_category_active','zytuna_bulk_finance_categories',
       'finance_categories_list','transaction_detail','cancel_pending_transaction',
       'bulk_transaction_action','role_template_upsert','role_template_clone',
       'role_template_set_archived','role_template_bulk_archive','member_create',
       'member_archive','member_restore','member_hard_delete_unused',
       'bulk_members_preflight','bulk_members_execute','bulk_admins_preflight',
       'bulk_admins_execute','chit_create_group','chit_schedule_cycles','chit_edit_group',
       'chit_activate_group','chit_remove_member','chit_archive_group','chit_eligible_members',
       'chit_spin_internal','chit_run_spin','chit_redraw','chit_select_receiver_manual',
       'chit_confirm_draw','chit_settle_cycle','chit_group_detail','chit_create_draw_link',
       'chit_revoke_draw_link','chit_public_draw_view','chit_bulk_enroll_members',
       'chit_bulk_group_action','emergency_create_draft','emergency_update_draft',
       'emergency_cancel_request','bulk_emergency_action','zf_cancel_contribution',
       'bulk_zythuna_action','expense_create_draft','expense_update_draft','expense_cancel',
       'bulk_expense_action','bulk_wallet_freeze','bulk_approval_reject',
       'notification_campaign_list','notification_campaign_upsert',
       'notification_campaign_dispatch','notification_campaign_action','saved_view_list',
       'saved_view_upsert','saved_view_delete','settings_reset_defaults',
       'approve_money_event','audit_completed_missing_final_legs'
     )
     AND NOT (
       CASE
         WHEN p.proname IN ('zytuna_guard_new_chit_commission', 'chit_spin_internal')
           THEN (NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'))
         WHEN p.proname = 'chit_public_draw_view'
           THEN (has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE'))
         ELSE (NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE'))
       END
     );
  IF v_bad IS NOT NULL THEN
    RAISE EXCEPTION 'DEF-01 Privilege assertion failed for: %', v_bad;
  END IF;
END $$;

-- 6. Verify DEF-10 fix is installed in public.approve_money_event(uuid, text)
DO $$
DECLARE v_def text;
BEGIN
  v_def := pg_get_functiondef('public.approve_money_event(uuid, text)'::regprocedure);
  IF v_def ILIKE '%not like%intake%' THEN
    RAISE EXCEPTION 'DEF-10 check failed: outdated NOT LIKE intake clause still present in approve_money_event';
  END IF;
  IF v_def NOT ILIKE '%memo = ''final''%' THEN
    RAISE EXCEPTION 'DEF-10 check failed: expected exact memo = ''final'' check missing in approve_money_event';
  END IF;
END $$;

-- 7. Verify new-chit commission trigger exists & hybrid mode constraint is installed
SELECT tgname, tgenabled
  FROM pg_trigger
 WHERE tgrelid = 'public.chit_groups'::regclass
   AND tgname = 'zytuna_guard_new_chit_commission';

SELECT conname, pg_get_constraintdef(oid) AS def
  FROM pg_constraint
 WHERE conrelid = 'public.chit_groups'::regclass
   AND contype = 'c';

-- 7. Ledger integrity baseline check (must return 0 unbalanced transactions)
SELECT count(*) AS unbalanced_transactions
  FROM (
    SELECT transaction_id
      FROM public.ledger_entries
     GROUP BY transaction_id
    HAVING sum(debit_paise) <> sum(credit_paise)
  ) t;

-- 8. Check settings baseline including enable_bulk_financial_approve safety switch
SELECT key, value, category
  FROM public.platform_settings
 ORDER BY category, key;

COMMIT;
