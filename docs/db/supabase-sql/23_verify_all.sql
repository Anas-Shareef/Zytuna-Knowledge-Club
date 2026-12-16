-- =============================================================================
-- 23_verify_all.sql — Read-only post-migration verification suite (Migrations 18-22)
-- Run in authorized Supabase SQL Editor AFTER running 18, 19, 20, 21, 22.
-- Does NOT mutate financial rows or drop schema objects.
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

-- 2. Verify zero direct table grants to anon or public on protected new tables
SELECT table_name, grantee, privilege_type
  FROM information_schema.role_table_grants
 WHERE table_schema = 'public'
   AND table_name IN ('bulk_operation_batches', 'chit_draw_links', 'notification_campaigns')
   AND grantee IN ('anon', 'PUBLIC', 'authenticated');
-- Expect 0 rows (all writes go through SECURITY DEFINER RPCs).

-- 3. Verify SECURITY DEFINER functions from 18-22 revoke PUBLIC/anon execute
SELECT p.proname,
       pg_get_function_identity_arguments(p.oid) AS args,
       p.prosecdef AS is_security_definer,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_exec,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth_exec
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
     'chit_edit_group',
     'chit_activate_group',
     'chit_remove_member',
     'chit_archive_group',
     'chit_eligible_members',
     'chit_run_spin',
     'chit_redraw',
     'chit_select_receiver_manual',
     'chit_confirm_draw',
     'chit_settle_cycle',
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
     'settings_reset_defaults'
   )
 ORDER BY p.proname;
-- Expect anon_exec = false for EVERY function, and auth_exec = true EXCEPT trigger helpers.

-- 4. Verify new-chit commission trigger exists & hybrid mode is allowed
SELECT tgname, tgenabled
  FROM pg_trigger
 WHERE tgrelid = 'public.chit_groups'::regclass
   AND tgname = 'zytuna_guard_new_chit_commission';

SELECT conname, pg_get_constraintdef(oid) AS def
  FROM pg_constraint
 WHERE conrelid = 'public.chit_groups'::regclass
   AND contype = 'c';

-- 5. Ledger integrity baseline check (must return 0 unbalanced transactions)
SELECT count(*) AS unbalanced_transactions
  FROM (
    SELECT transaction_id
      FROM public.ledger_entries
     GROUP BY transaction_id
    HAVING sum(debit_paise) <> sum(credit_paise)
  ) t;

-- 6. Check settings baseline including bulk_financial_approve safety switch
SELECT key, value, category
  FROM public.platform_settings
 ORDER BY category, key;

COMMIT;
