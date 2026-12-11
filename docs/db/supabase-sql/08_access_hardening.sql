-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 8 OF 8
-- Run after 07_api_grants_rls.sql has succeeded. This block is idempotent.
--
-- Block 7 fixed the 403 by granting SELECT on every table and EXECUTE on every
-- function to every signed-in user. That is safe only while RLS is correct on
-- every table and every SECURITY DEFINER function checks permissions itself.
-- This block replaces both blanket grants with explicit allow-lists, makes
-- future objects default-deny, and adds the missing permission checks.
--
-- README rule: this must be the LAST block. Re-run it after re-running any
-- earlier block (block 4 redefines approval_queue/series_inflow_outflow, block
-- 2 recreates the wallet view).

-- =============================================================================
-- 1. DEFAULT DENY FOR FUTURE OBJECTS
--    A new table or function must be granted on purpose, not by accident.
-- =============================================================================
revoke create on schema public from authenticated, anon;
grant usage on schema public to authenticated;

alter default privileges in schema public revoke all on tables from authenticated;
alter default privileges in schema public revoke all on sequences from authenticated;
alter default privileges in schema public revoke execute on functions from public;
alter default privileges in schema public revoke execute on functions from anon;
alter default privileges in schema public revoke execute on functions from authenticated;

-- =============================================================================
-- 2. TABLE READ ALLOW-LIST
--    Reset every table privilege, then grant SELECT one table at a time.
--    RLS still decides which ROWS each user sees; this list decides which
--    tables the API exposes at all. Anything not listed here is unreachable
--    from the browser, even by a Super Admin.
--    Format: table -- who reads it (policy name)
-- =============================================================================
revoke all on all tables in schema public from authenticated;
revoke all on all tables in schema public from anon;

-- people
grant select on public.members              to authenticated;  -- staff + self (staff_read_members)
grant select on public.profiles             to authenticated;  -- self + staff (self_profile, staff_read)
grant select on public.role_permissions     to authenticated;  -- staff (ref_read)
-- money
grant select on public.accounts             to authenticated;  -- staff (staff_read)
grant select on public.ledger_transactions  to authenticated;  -- staff (staff_read, staff_read_transactions)
grant select on public.ledger_entries       to authenticated;  -- staff (staff_read, staff_read_ledger)
grant select on public.audit_logs           to authenticated;  -- super admin only (staff_read_audit, staff_read)
grant select on public.transaction_categories to authenticated; -- everyone (ref_read)
grant select on public.category_routing     to authenticated;  -- everyone (ref_read)
grant select on public.payment_methods      to authenticated;  -- everyone (ref_read)
grant select on public.transaction_meta     to authenticated;  -- staff + self (staff_read_meta, staff_read)
grant select on public.attachments          to authenticated;  -- staff (staff_read)
grant select on public.payment_requests     to authenticated;  -- staff + self (staff_read, self_payment_requests)
grant select on public.withdrawal_requests  to authenticated;  -- staff + self (staff_read, self_withdrawals)
grant select on public.approvals            to authenticated;  -- staff (staff_read)
grant select on public.approval_steps       to authenticated;  -- staff (staff_read)
-- platform
grant select on public.platform_settings    to authenticated;  -- everyone (ref_read)
grant select on public.saved_views          to authenticated;  -- own + shared (own_saved_views)
grant select on public.notifications        to authenticated;  -- own + staff (self_notifications)
grant select on public.import_jobs          to authenticated;  -- staff (staff_read)
grant select on public.reconciliation_runs  to authenticated;  -- staff (staff_read)
-- wallets
grant select on public.wallet_status        to authenticated;  -- staff + self (staff_read, self_wallet_status)
grant select on public.member_bank_accounts to authenticated;  -- staff + self (staff_read, self_wallet_rows)
grant select on public.wallet_adjustments   to authenticated;  -- staff + self (staff_read, self_wallet_adjustments)
-- chit
grant select on public.chit_groups          to authenticated;  -- staff + member of group (staff_read, member_read_chit_groups)
grant select on public.chit_members         to authenticated;  -- staff + self (staff_read, self_chit_rows)
grant select on public.chit_cycles          to authenticated;  -- staff + member of group (staff_read, member_read_chit_cycles)
grant select on public.chit_installments    to authenticated;  -- staff + self (staff_read, self_chit_installments)
grant select on public.chit_bids            to authenticated;  -- staff + member of group (staff_read, member_read_chit_bids)
grant select on public.chit_payouts         to authenticated;  -- staff + self (staff_read, self_chit_payouts)
grant select on public.chit_defaults        to authenticated;  -- staff + self (staff_read, self_chit_defaults)
-- emergency
grant select on public.emergency_reasons    to authenticated;  -- everyone (ref_read)
grant select on public.emergency_requests   to authenticated;  -- staff + self (staff_read, self_emergency_requests)
grant select on public.emergency_loans      to authenticated;  -- staff + self (staff_read, self_emergency_loans)
grant select on public.emergency_repayments to authenticated;  -- staff + self (staff_read, self_emergency_repayments)
-- zythuna fund
grant select on public.zf_contributions     to authenticated;  -- staff + self (staff_read, self_zf_contributions)
grant select on public.zf_income_expenses   to authenticated;  -- staff (staff_read)
grant select on public.zf_distributions     to authenticated;  -- staff (staff_read)
grant select on public.zf_distribution_lines to authenticated; -- staff (staff_read)
-- expenses
grant select on public.expense_categories   to authenticated;  -- everyone (ref_read)
grant select on public.expense_budgets      to authenticated;  -- staff (staff_read)
grant select on public.expenses             to authenticated;  -- staff + self (staff_read, self_expenses)

-- Derived wallet balances. security_invoker makes it obey the member/RLS rules
-- of members, accounts and ledger_entries instead of the view owner.
grant select on public.wallet_accounts      to authenticated;  -- staff + self (inherits table RLS)

-- =============================================================================
-- 3. THE ONLY CLIENT-WRITABLE ROWS
--    Money is written exclusively by SECURITY DEFINER functions. These three
--    tables are personal state that carries no financial value.
-- =============================================================================
grant insert, update, delete on public.saved_views   to authenticated;
grant update on public.notifications                 to authenticated;
grant insert on public.attachments                   to authenticated;

grant all on all tables in schema public    to service_role;
grant all on all sequences in schema public to service_role;

-- =============================================================================
-- 4. FUNCTION EXECUTE ALLOW-LIST
--    Every function starts closed, then the public RPC surface is granted.
--    Each granted function validates the caller (assert_permission,
--    require_role or a self-or-staff check) before returning data or money.
-- =============================================================================
revoke execute on all functions in schema public from public;
revoke execute on all functions in schema public from anon;
revoke execute on all functions in schema public from authenticated;

-- Session identity: needed by the UI and by RLS policies. Returns only facts
-- about the caller.
grant execute on function public.current_role_name()          to authenticated;
grant execute on function public.current_member_id()          to authenticated;
grant execute on function public.has_permission(text, text)   to authenticated;

-- Read-only reporting RPCs. All check permissions internally.
grant execute on function public.kpi_transactions(text)              to authenticated;
grant execute on function public.kpi_wallets()                       to authenticated;
grant execute on function public.kpi_approvals()                     to authenticated;
grant execute on function public.kpi_chit()                          to authenticated;
grant execute on function public.kpi_emergency()                     to authenticated;
grant execute on function public.kpi_zythuna(text)                   to authenticated;
grant execute on function public.kpi_expenses(text)                  to authenticated;
grant execute on function public.series_inflow_outflow(text, text)   to authenticated;
grant execute on function public.approval_queue(text, integer, integer) to authenticated;
grant execute on function public.wallet_statement(uuid, integer)     to authenticated;
grant execute on function public.check_emergency_eligibility(uuid, bigint) to authenticated;

-- Money pipeline
grant execute on function public.record_money_event(text, uuid, bigint, text, text, text, uuid, text, uuid, timestamptz) to authenticated;
grant execute on function public.approve_money_event(uuid, text)     to authenticated;
grant execute on function public.reject_money_event(uuid, text)      to authenticated;
grant execute on function public.void_transaction(uuid, text)        to authenticated;
grant execute on function public.reclassify_transaction(uuid, text, text) to authenticated;
grant execute on function public.adjust_wallet_balance(uuid, text, text, bigint, text, uuid) to authenticated;
grant execute on function public.bulk_transaction_action(uuid[], text, text) to authenticated;
grant execute on function public.reconcile_ledger()                  to authenticated;

-- Domain actions
grant execute on function public.chit_generate_cycle_dues(uuid, uuid)                        to authenticated;
grant execute on function public.chit_open_auction(uuid)                                     to authenticated;
grant execute on function public.chit_place_bid(uuid, uuid, bigint)                          to authenticated;
grant execute on function public.chit_declare_winner(uuid, uuid, bigint)                      to authenticated;
grant execute on function public.chit_record_installment(uuid, text, text, uuid)              to authenticated;
grant execute on function public.chit_settle_cycle(uuid, text)                                to authenticated;
grant execute on function public.zf_record_contribution(uuid, date, bigint, text, text, uuid)  to authenticated;
grant execute on function public.zf_preview_distribution(date, bigint)                        to authenticated;
grant execute on function public.zf_run_distribution(date, bigint, text)                      to authenticated;
grant execute on function public.emergency_submit(uuid, text, bigint, integer, text)          to authenticated;
grant execute on function public.emergency_decide(uuid, boolean, bigint, integer, integer, text) to authenticated;
grant execute on function public.emergency_disburse(uuid, text, text, uuid)                   to authenticated;
grant execute on function public.emergency_repay(uuid, bigint, text, text, uuid)              to authenticated;
grant execute on function public.expense_submit(uuid, uuid, bigint, text, date, text, boolean, text) to authenticated;
grant execute on function public.expense_decide(uuid, boolean, text)                          to authenticated;
grant execute on function public.expense_pay(uuid, text, text, uuid, boolean)                 to authenticated;
grant execute on function public.wallet_withdraw(uuid, bigint, text, text, uuid)              to authenticated;

-- Internal helpers stay closed to the browser on purpose:
--   account_balance, account_for_kind, assert_balanced, assert_account_kind,
--   allocate_equal, ensure_member_wallet, next_reference, period_range,
--   post_leg, post_routed_legs, required_approvals_for, setting,
--   wallet_account, write_audit, set_updated_at, deny_ledger_mutation
-- They are still callable from inside SECURITY DEFINER functions, which run as
-- the owner, so closing them costs no functionality and prevents a signed-in
-- user from posting raw ledger legs or reading another member's balance.
grant execute on all functions in schema public to service_role;

-- =============================================================================
-- 5. MISSING PERMISSION CHECKS
--    These four read RPCs were SECURITY DEFINER with no caller check, so any
--    signed-in user could read the approval queue, any member's statement,
--    another member's emergency eligibility, or aggregate money flow.
-- =============================================================================
create or replace function public.approval_queue(
  p_type text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns table (
  transaction_id uuid,
  reference text,
  type text,
  member_id uuid,
  member_name text,
  amount_paise bigint,
  method text,
  submitted_at timestamptz,
  age_hours numeric,
  required_approvals integer,
  approvals_received integer,
  has_proof boolean
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('approvals', 'view');

  return query
  select tm.transaction_id,
         lt.reference,
         c.name as type,
         tm.member_id,
         m.full_name as member_name,
         tm.amount_paise,
         tm.method,
         tm.created_at as submitted_at,
         round(extract(epoch from (now() - tm.created_at)) / 3600, 1) as age_hours,
         coalesce(a.required_approvals, 1) as required_approvals,
         coalesce((select count(*) from public.approval_steps s
                   where s.approval_id = a.id and s.decision = 'approved'), 0)::integer as approvals_received,
         exists (select 1 from public.attachments at
                 where at.entity_type = 'transaction' and at.entity_id = tm.transaction_id) as has_proof
  from public.transaction_meta tm
  join public.ledger_transactions lt on lt.id = tm.transaction_id
  join public.transaction_categories c on c.id = tm.category_id
  left join public.members m on m.id = tm.member_id
  left join public.approvals a on a.entity_type = 'transaction' and a.entity_id = tm.transaction_id
  where tm.status = 'pending'
    and (p_type is null or c.code = p_type)
  order by tm.created_at asc
  limit coalesce(p_limit, 50)
  offset coalesce(p_offset, 0);
end;
$$;

create or replace function public.series_inflow_outflow(
  p_module text default null,
  p_grain text default 'month'
)
returns table (bucket date, inflow_paise bigint, outflow_paise bigint)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  if public.current_role_name() not in ('super_admin', 'admin', 'reviewer') then
    raise exception 'Permission denied: money series is staff-only' using errcode = '42501';
  end if;
  if p_module is not null then
    perform public.assert_permission(p_module, 'view');
  end if;

  return query
  select date_trunc(case when p_grain = 'day' then 'day' else 'month' end, tm.created_at)::date as bucket,
         coalesce(sum(tm.amount_paise) filter (where tm.direction = 'in'), 0)::bigint as inflow_paise,
         coalesce(sum(tm.amount_paise) filter (where tm.direction = 'out'), 0)::bigint as outflow_paise
  from public.transaction_meta tm
  where tm.status = 'completed'
    and (p_module is null or tm.module = p_module)
  group by 1
  order by 1;
end;
$$;

create or replace function public.wallet_statement(
  p_member_id uuid,
  p_limit integer default 50
)
returns table (
  transaction_id uuid,
  reference text,
  occurred_at timestamptz,
  category text,
  status text,
  direction text,
  amount_paise bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  -- A member may read their own statement; staff need the wallets permission.
  if p_member_id is distinct from public.current_member_id() then
    perform public.assert_permission('wallets', 'view');
  end if;

  return query
  select tm.transaction_id, lt.reference, lt.occurred_at, c.name, tm.status,
         tm.direction, tm.amount_paise
  from public.transaction_meta tm
  join public.ledger_transactions lt on lt.id = tm.transaction_id
  join public.transaction_categories c on c.id = tm.category_id
  where tm.member_id = p_member_id
  order by lt.occurred_at desc
  limit coalesce(p_limit, 50);
end;
$$;

create or replace function public.check_emergency_eligibility(
  p_member_id uuid,
  p_amount_paise bigint
)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_months        integer;
  v_contributed   bigint;
  v_pool          bigint;
  v_max_multiplier numeric := coalesce(public.setting('emergency_max_multiplier_bp', '30000')::numeric / 10000, 3);
  v_min_months    integer  := coalesce(public.setting('emergency_min_months', '6')::integer, 6);
  v_floor_bp      numeric  := coalesce(public.setting('emergency_liquidity_floor_bp', '2000')::numeric / 10000, 0.2);
  v_reasons       text[] := '{}';
begin
  -- A member may check their own eligibility; staff need the emergency view.
  if p_member_id is distinct from public.current_member_id() then
    perform public.assert_permission('emergency', 'view');
  end if;

  select coalesce(extract(year from age(now(), m.joined_at)) * 12
                + extract(month from age(now(), m.joined_at)), 0)::integer
    into v_months
  from public.members m where m.id = p_member_id;

  select coalesce(sum(tm.amount_paise), 0)
    into v_contributed
  from public.transaction_meta tm
  join public.transaction_categories c on c.id = tm.category_id
  where tm.member_id = p_member_id
    and tm.status = 'completed'
    and c.code in ('EMERGENCY_CONTRIBUTION', 'EMERGENCY_REPAYMENT');

  v_pool := public.account_balance((select id from public.accounts where code = 'FUND-EMERGENCY'));

  if v_months < v_min_months then
    v_reasons := v_reasons || format('Member for %s months, minimum is %s', v_months, v_min_months);
  end if;

  if p_amount_paise > v_contributed * v_max_multiplier then
    v_reasons := v_reasons || format('Requested %s exceeds %sx of %s contributed',
                                     p_amount_paise, v_max_multiplier, v_contributed);
  end if;

  if (v_pool - p_amount_paise) < (v_pool * v_floor_bp) then
    v_reasons := v_reasons || 'Disbursement would breach the pool liquidity floor';
  end if;

  return jsonb_build_object(
    'eligible', cardinality(v_reasons) = 0,
    'months_active', v_months,
    'contributed_paise', v_contributed,
    'pool_paise', v_pool,
    'reasons', to_jsonb(v_reasons)
  );
end;
$$;

-- reconcile_ledger writes a reconciliation_runs row and reveals whole-book
-- debit/credit totals. It is a Super Admin action; server-side jobs call it
-- with the service key, where auth.uid() is null.
create or replace function public.reconcile_ledger()
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_debit   bigint;
  v_credit  bigint;
  v_unbalanced integer;
begin
  if auth.uid() is not null and public.current_role_name() <> 'super_admin' then
    raise exception 'Permission denied: only a Super Admin may reconcile the ledger'
      using errcode = '42501';
  end if;

  select coalesce(sum(debit_paise), 0), coalesce(sum(credit_paise), 0)
    into v_debit, v_credit
  from public.ledger_entries;

  select count(*) into v_unbalanced
  from (
    select transaction_id
    from public.ledger_entries
    group by transaction_id
    having sum(debit_paise) <> sum(credit_paise)
  ) t;

  insert into public.reconciliation_runs (debit_total, credit_total, delta_paise, status, run_by)
  values (v_debit, v_credit, v_debit - v_credit,
          case when v_debit = v_credit and v_unbalanced = 0 then 'balanced' else 'drift' end,
          auth.uid());

  return jsonb_build_object(
    'debit_total', v_debit,
    'credit_total', v_credit,
    'delta_paise', v_debit - v_credit,
    'unbalanced_transactions', v_unbalanced,
    'balanced', v_debit = v_credit and v_unbalanced = 0
  );
end;
$$;

-- The wallet view must keep security_invoker after any re-run of block 2.
alter view public.wallet_accounts set (security_invoker = true);

-- Re-apply the grants for the functions just replaced (CREATE OR REPLACE keeps
-- the ACL, but this makes a partial re-run safe).
grant execute on function public.series_inflow_outflow(text, text)     to authenticated;
grant execute on function public.approval_queue(text, integer, integer) to authenticated;
grant execute on function public.wallet_statement(uuid, integer)       to authenticated;
grant execute on function public.check_emergency_eligibility(uuid, bigint) to authenticated;
grant execute on function public.reconcile_ledger()                    to authenticated;

-- =============================================================================
-- 6. LOUD CHECK: any table added later without an allow-list entry
-- =============================================================================
do $$
declare
  v_table text;
  v_missing text[] := '{}';
begin
  for v_table in
    select tablename from pg_tables where schemaname = 'public' order by tablename
  loop
    if not has_table_privilege('authenticated', format('public.%I', v_table), 'select') then
      v_missing := array_append(v_missing, v_table);
    end if;
  end loop;

  if cardinality(v_missing) > 0 then
    raise warning 'Tables with no API read grant (add a policy + allow-list entry in block 8): %',
      array_to_string(v_missing, ', ');
  else
    raise notice 'Access hardening OK: every table has an explicit read decision.';
  end if;
end;
$$;

notify pgrst, 'reload schema';

-- =============================================================================
-- VERIFICATION - run after the block completes
-- =============================================================================
-- 1) No anon grants on tables (expect zero rows):
-- select table_name, privilege_type from information_schema.role_table_grants
--  where table_schema = 'public' and grantee = 'anon';
--
-- 2) Internal helpers are not callable by a signed-in user (expect zero rows):
-- select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
--  where n.nspname = 'public'
--    and p.proname in ('post_leg','post_routed_legs','ensure_member_wallet',
--                      'account_balance','wallet_account','account_for_kind',
--                      'next_reference','setting','required_approvals_for','write_audit')
--    and has_function_privilege('authenticated', p.oid, 'execute');
--
-- 3) A member session must fail these with 42501:
-- select * from public.approval_queue();
-- select * from public.wallet_statement('<other-member-uuid>');
-- select public.series_inflow_outflow();
--
-- 4) A member session must still succeed:
-- select public.has_permission('wallets','view');
-- select * from public.wallet_accounts where member_id = public.current_member_id();
-- select public.wallet_statement(public.current_member_id());
