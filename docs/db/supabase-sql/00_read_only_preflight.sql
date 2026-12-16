-- Run in authorized Supabase SQL Editor. Read-only; metadata and aggregate counts only.
BEGIN READ ONLY;
SELECT table_name, column_name, data_type, column_default
FROM information_schema.columns WHERE table_schema='public'
AND table_name IN ('members','profiles','transaction_categories','category_routing','transaction_meta','chit_groups','chit_cycles','chit_draws','admin_role_templates','permission_catalog')
ORDER BY table_name,ordinal_position;
SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS args, p.prosecdef AS security_definer,
  has_function_privilege('anon',p.oid,'EXECUTE') AS anon_execute,
  has_function_privilege('authenticated',p.oid,'EXECUTE') AS authenticated_execute
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public'
AND (p.proname LIKE 'chit_%' OR p.proname LIKE 'admin_%' OR p.proname IN ('assert_super_admin','assert_permission','record_money_event','reverse_transaction','write_audit','reconcile_ledger')) ORDER BY p.proname,args;
SELECT c.relname, c.relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relkind='r' ORDER BY c.relname;
SELECT conrelid::regclass AS relation,conname,pg_get_constraintdef(oid) AS definition FROM pg_constraint
WHERE conrelid IN (to_regclass('public.chit_groups'),to_regclass('public.chit_cycles'),to_regclass('public.chit_draws'),to_regclass('public.transaction_categories'),to_regclass('public.profiles')) ORDER BY relation,conname;
-- Requires base tables installed; if absent, stop and inspect installation guide.
SELECT status,commission_bp,count(*) AS groups FROM public.chit_groups GROUP BY status,commission_bp ORDER BY status,commission_bp;
SELECT count(*) AS groups_with_cycle_slot_mismatch FROM public.chit_groups WHERE total_cycles<>member_slots;
SELECT count(*) AS unbalanced_transactions FROM (SELECT transaction_id FROM public.ledger_entries GROUP BY transaction_id HAVING sum(debit_paise)<>sum(credit_paise)) s;
COMMIT;
