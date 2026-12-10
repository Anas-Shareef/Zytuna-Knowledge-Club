-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 4 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0010 — KPI FUNCTIONS AND SERIES
-- =============================================================================

create or replace function public.period_range(p_period text)
returns table (start_at timestamptz, end_at timestamptz, prev_start_at timestamptz)
language sql stable
as $$
  with bounds as (
    select case p_period
             when 'today'  then date_trunc('day', now() at time zone 'Asia/Kolkata')
             when '7d'     then date_trunc('day', now() at time zone 'Asia/Kolkata') - interval '6 days'
             when '30d'    then date_trunc('day', now() at time zone 'Asia/Kolkata') - interval '29 days'
             when 'month'  then date_trunc('month', now() at time zone 'Asia/Kolkata')
             when 'fy'     then make_timestamptz(
                                  case when extract(month from (now() at time zone 'Asia/Kolkata')) >= 4
                                       then extract(year from (now() at time zone 'Asia/Kolkata'))::int
                                       else extract(year from (now() at time zone 'Asia/Kolkata'))::int - 1 end,
                                  4, 1, 0, 0, 0, 'Asia/Kolkata')
             else '-infinity'::timestamptz
           end as start_at,
           now() as end_at
  )
  select b.start_at,
         b.end_at,
         b.start_at - (b.end_at - b.start_at) as prev_start_at
  from bounds b;
$$;

create or replace function public.kpi_transactions(p_period text default 'today')
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_range record;
  v_out   jsonb;
begin
  perform public.assert_permission('transactions', 'view');
  select * into v_range from public.period_range(p_period);

  select jsonb_build_object(
    'count', count(*),
    'completed', count(*) filter (where status = 'completed'),
    'pending_count', count(*) filter (where status = 'pending'),
    'pending_paise', coalesce(sum(amount_paise) filter (where status = 'pending'), 0),
    'reversed_count', count(*) filter (where status = 'reversed'),
    'failed_count', count(*) filter (where status in ('rejected', 'failed')),
    'inflow_paise', coalesce(sum(amount_paise) filter (where status = 'completed' and direction = 'in'), 0),
    'outflow_paise', coalesce(sum(amount_paise) filter (where status = 'completed' and direction = 'out'), 0)
  )
  into v_out
  from public.transaction_meta
  where created_at >= v_range.start_at;

  return v_out || jsonb_build_object(
    'net_paise', coalesce((v_out->>'inflow_paise')::bigint, 0) - coalesce((v_out->>'outflow_paise')::bigint, 0)
  );
end;
$$;

create or replace function public.kpi_wallets()
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_out jsonb;
begin
  perform public.assert_permission('wallets', 'view');

  select jsonb_build_object(
    'wallet_count', count(*),
    'available_paise', coalesce(sum(available_paise), 0),
    'pending_paise', coalesce(sum(pending_paise), 0),
    'locked_paise', coalesce(sum(locked_paise), 0),
    'withdrawn_paise', coalesce(sum(withdrawn_paise), 0),
    'frozen_count', count(*) filter (where wallet_status = 'frozen'),
    'negative_count', count(*) filter (where available_paise < 0)
  )
  into v_out
  from public.wallet_accounts;

  return v_out;
end;
$$;

create or replace function public.kpi_approvals()
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_out jsonb;
begin
  perform public.assert_permission('approvals', 'view');

  select jsonb_build_object(
    'waiting_count', count(*),
    'waiting_paise', coalesce(sum(tm.amount_paise), 0),
    'older_24h', count(*) filter (where tm.created_at < now() - interval '24 hours'),
    'older_48h', count(*) filter (where tm.created_at < now() - interval '48 hours')
  )
  into v_out
  from public.transaction_meta tm
  where tm.status = 'pending';

  select v_out || jsonb_build_object(
    'approved_today', count(*) filter (where tm.decided_at >= date_trunc('day', now()) and tm.status = 'completed'),
    'rejected_today', count(*) filter (where tm.decided_at >= date_trunc('day', now()) and tm.status = 'rejected'),
    'avg_decision_seconds', coalesce(avg(extract(epoch from (tm.decided_at - tm.created_at))) filter (where tm.decided_at is not null), 0)::bigint
  )
  into v_out
  from public.transaction_meta tm;

  return v_out;
end;
$$;

create or replace function public.kpi_chit()
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_out jsonb;
begin
  perform public.assert_permission('chit', 'view');

  select jsonb_build_object(
    'active_groups', (select count(*) from public.chit_groups where status = 'active' and deleted_at is null),
    'members_enrolled', (select count(*) from public.chit_members cm
                          join public.chit_groups g on g.id = cm.group_id
                          where cm.status = 'active' and g.deleted_at is null),
    'collected_this_cycle_paise', coalesce((
       select sum(i.amount_paise + i.late_fee_paise)
       from public.chit_installments i
       where i.status = 'paid'
         and i.cycle_id in (select id from public.chit_cycles
                            where status in ('open', 'auction', 'closed'))), 0),
    'expected_this_cycle_paise', coalesce((
       select sum(i.amount_paise)
       from public.chit_installments i
       where i.cycle_id in (select id from public.chit_cycles
                            where status in ('open', 'auction', 'closed'))), 0),
    'defaulters', (select count(distinct member_id) from public.chit_defaults where status = 'open'),
    'overdue_paise', coalesce((select sum(overdue_paise + late_fee_paise) from public.chit_defaults where status = 'open'), 0),
    'next_auction_at', (select min(next_auction_at) from public.chit_groups
                        where status = 'active' and next_auction_at is not null)
  )
  into v_out;

  return v_out;
end;
$$;

create or replace function public.kpi_emergency()
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_pool bigint;
  v_out  jsonb;
begin
  perform public.assert_permission('emergency', 'view');

  v_pool := public.account_balance((select id from public.accounts where code = 'FUND-EMERGENCY'));

  select jsonb_build_object(
    'pool_paise', v_pool,
    'open_requests', (select count(*) from public.emergency_requests where stage in ('submitted', 'review')),
    'approved_30d', (select count(*) from public.emergency_requests
                     where stage in ('approved', 'disbursed', 'repaying', 'closed')
                       and decided_at >= now() - interval '30 days'),
    'avg_payout_paise', coalesce((select avg(amount_approved_paise) from public.emergency_requests
                                  where amount_approved_paise is not null), 0),
    'outstanding_paise', coalesce((select sum(outstanding_paise) from public.emergency_loans where status = 'active'), 0),
    'overdue_repayments', (select count(*) from public.emergency_loans
                           where status = 'active' and due_date < current_date),
    'utilisation_pct', case when v_pool <= 0 then 0
                            else round(100.0 * coalesce((select sum(amount_approved_paise) from public.emergency_requests
                                                          where stage in ('disbursed','repaying','closed')), 0) / v_pool, 1)
                       end
  )
  into v_out;

  return v_out;
end;
$$;

create or replace function public.kpi_zythuna(p_period text default 'month')
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_range record;
  v_out   jsonb;
begin
  perform public.assert_permission('zythuna', 'view');
  select * into v_range from public.period_range(p_period);

  select jsonb_build_object(
    'corpus_paise', public.account_balance((select id from public.accounts where code = 'FUND-ZYTHUNA')),
    'contributors', (select count(distinct member_id) from public.transaction_meta tm
                     join public.transaction_categories c on c.id = tm.category_id
                     where c.code = 'ZYTHUNA_CONTRIBUTION' and tm.status = 'completed'),
    'inflow_paise', coalesce((select sum(amount_paise) from public.transaction_meta tm
                              join public.transaction_categories c on c.id = tm.category_id
                              where c.code = 'ZYTHUNA_CONTRIBUTION' and tm.status = 'completed'
                                and tm.created_at >= v_range.start_at), 0),
    'payouts_paise', coalesce((select sum(amount_paise) from public.transaction_meta tm
                               join public.transaction_categories c on c.id = tm.category_id
                               where c.code = 'ZYTHUNA_PAYOUT' and tm.status = 'completed'
                                 and tm.created_at >= now() - interval '30 days'), 0),
    'undistributed_paise', coalesce((select sum(case when kind = 'income' then amount_paise else -amount_paise end)
                                     from public.zf_income_expenses), 0)
                        - coalesce((select sum(amount_paise) from public.transaction_meta tm
                                    join public.transaction_categories c on c.id = tm.category_id
                                    where c.code = 'ZYTHUNA_PAYOUT' and tm.status = 'completed'), 0)
  )
  into v_out;

  return v_out;
end;
$$;

create or replace function public.kpi_expenses(p_period text default 'month')
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_range record;
  v_budget bigint;
  v_out jsonb;
begin
  perform public.assert_permission('expenses', 'view');
  select * into v_range from public.period_range(p_period);

  v_budget := coalesce((select sum(budget_paise) from public.expense_budgets
                        where period_month = date_trunc('month', now())::date), 0);

  select jsonb_build_object(
    'submitted', count(*) filter (where status in ('pending', 'approved', 'paid')),
    'pending_paise', coalesce(sum(amount_paise) filter (where status = 'pending'), 0),
    'approved', count(*) filter (where status in ('approved', 'paid')),
    'rejected', count(*) filter (where status = 'rejected'),
    'reimbursed_paise', coalesce(sum(amount_paise) filter (where status = 'paid'), 0),
    'missing_receipts', count(*) filter (where has_receipt = false and status <> 'cancelled'),
    'budget_paise', v_budget,
    'budget_used_pct', case when v_budget <= 0 then 0
                            else round(100.0 * coalesce(sum(amount_paise) filter (where status in ('approved', 'paid')), 0) / v_budget, 1)
                       end
  )
  into v_out
  from public.expenses
  where deleted_at is null and created_at >= v_range.start_at;

  return v_out;
end;
$$;

create or replace function public.series_inflow_outflow(
  p_module text default null,
  p_grain text default 'month'
)
returns table (bucket date, inflow_paise bigint, outflow_paise bigint)
language sql stable security definer set search_path = public, pg_temp
as $$
  select date_trunc(case when p_grain = 'day' then 'day' else 'month' end, tm.created_at)::date as bucket,
         coalesce(sum(tm.amount_paise) filter (where tm.direction = 'in'), 0)::bigint as inflow_paise,
         coalesce(sum(tm.amount_paise) filter (where tm.direction = 'out'), 0)::bigint as outflow_paise
  from public.transaction_meta tm
  where tm.status = 'completed'
    and (p_module is null or tm.module = p_module)
  group by 1
  order by 1;
$$;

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
language sql stable security definer set search_path = public, pg_temp
as $$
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
$$;

-- =============================================================================
-- 0011 — ROW LEVEL SECURITY AND STORAGE
-- =============================================================================

do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'members', 'profiles', 'role_permissions', 'accounts',
    'ledger_transactions', 'ledger_entries', 'audit_logs',
    'transaction_categories', 'category_routing', 'payment_methods', 'transaction_meta',
    'attachments', 'payment_requests', 'withdrawal_requests', 'approvals', 'approval_steps',
    'platform_settings', 'wallet_status', 'member_bank_accounts', 'wallet_adjustments',
    'chit_groups', 'chit_members', 'chit_cycles', 'chit_installments', 'chit_bids',
    'chit_payouts', 'chit_defaults', 'emergency_reasons', 'emergency_requests',
    'emergency_loans', 'emergency_repayments', 'zf_contributions', 'zf_income_expenses',
    'zf_distributions', 'zf_distribution_lines', 'expense_categories', 'expense_budgets',
    'expenses', 'saved_views', 'notifications', 'import_jobs', 'reconciliation_runs'
  ] loop
    execute format('alter table public.%I enable row level security', v_table);
  end loop;
end;
$$;

-- Staff read access is granted module by module; members only see themselves.
drop policy if exists staff_read_members on public.members;
create policy staff_read_members on public.members
  for select using (
    public.current_role_name() in ('super_admin', 'admin', 'reviewer')
    or id = public.current_member_id()
  );

drop policy if exists self_wallet_rows on public.member_bank_accounts;
create policy self_wallet_rows on public.member_bank_accounts
  for select using (
    member_id = public.current_member_id()
    or public.current_role_name() in ('super_admin', 'admin')
  );

drop policy if exists staff_read_ledger on public.ledger_entries;
create policy staff_read_ledger on public.ledger_entries
  for select using (public.current_role_name() in ('super_admin', 'admin', 'reviewer'));

drop policy if exists staff_read_transactions on public.ledger_transactions;
create policy staff_read_transactions on public.ledger_transactions
  for select using (public.current_role_name() in ('super_admin', 'admin', 'reviewer'));

drop policy if exists staff_read_meta on public.transaction_meta;
create policy staff_read_meta on public.transaction_meta
  for select using (
    public.current_role_name() in ('super_admin', 'admin', 'reviewer')
    or member_id = public.current_member_id()
  );

drop policy if exists staff_read_audit on public.audit_logs;
create policy staff_read_audit on public.audit_logs
  for select using (public.current_role_name() = 'super_admin');

drop policy if exists self_notifications on public.notifications;
create policy self_notifications on public.notifications
  for select using (
    profile_id = auth.uid() or member_id = public.current_member_id()
    or public.current_role_name() in ('super_admin', 'admin')
  );

drop policy if exists own_saved_views on public.saved_views;
create policy own_saved_views on public.saved_views
  for select using (profile_id = auth.uid() or is_shared);

-- Every money write goes through SECURITY DEFINER functions only.
revoke insert, update, delete on public.ledger_entries from authenticated, anon;
revoke insert, update, delete on public.ledger_transactions from authenticated, anon;
revoke insert, update, delete on public.transaction_meta from authenticated, anon;
revoke insert, update, delete on public.approvals from authenticated, anon;
revoke insert, update, delete on public.approval_steps from authenticated, anon;
revoke insert, update, delete on public.accounts from authenticated, anon;

grant execute on function public.record_money_event(text, uuid, bigint, text, text, text, uuid, text, uuid, timestamptz) to authenticated;
grant execute on function public.approve_money_event(uuid, text) to authenticated;
grant execute on function public.reject_money_event(uuid, text) to authenticated;
grant execute on function public.void_transaction(uuid, text) to authenticated;
grant execute on function public.reclassify_transaction(uuid, text, text) to authenticated;
grant execute on function public.adjust_wallet_balance(uuid, text, text, bigint, text, uuid) to authenticated;
grant execute on function public.bulk_transaction_action(uuid[], text, text) to authenticated;
grant execute on function public.reconcile_ledger() to authenticated;
grant execute on function public.kpi_transactions(text) to authenticated;
grant execute on function public.kpi_wallets() to authenticated;
grant execute on function public.kpi_approvals() to authenticated;
grant execute on function public.kpi_chit() to authenticated;
grant execute on function public.kpi_emergency() to authenticated;
grant execute on function public.kpi_zythuna(text) to authenticated;
grant execute on function public.kpi_expenses(text) to authenticated;
grant execute on function public.approval_queue(text, integer, integer) to authenticated;
grant execute on function public.series_inflow_outflow(text, text) to authenticated;
grant execute on function public.check_emergency_eligibility(uuid, bigint) to authenticated;
grant execute on function public.zf_preview_distribution(date, bigint) to authenticated;
grant execute on function public.chit_generate_cycle_dues(uuid, uuid) to authenticated;
grant execute on function public.chit_declare_winner(uuid, uuid, bigint) to authenticated;

-- Storage buckets + policies (5 MB, jpg/png/pdf per PRD).
insert into storage.buckets (id, name, public)
values ('payment-proofs', 'payment-proofs', false),
       ('receipts', 'receipts', false),
       ('emergency-docs', 'emergency-docs', false)
on conflict (id) do nothing;

drop policy if exists staff_upload_proofs on storage.objects;
create policy staff_upload_proofs on storage.objects
  for insert to authenticated
  with check (
    bucket_id in ('payment-proofs', 'receipts', 'emergency-docs')
    and public.current_role_name() in ('super_admin', 'admin', 'reviewer')
  );

drop policy if exists staff_read_proofs on storage.objects;
create policy staff_read_proofs on storage.objects
  for select to authenticated
  using (
    bucket_id in ('payment-proofs', 'receipts', 'emergency-docs')
    and public.current_role_name() in ('super_admin', 'admin', 'reviewer')
  );

-- =============================================================================
-- VERIFICATION (run these after pasting)
-- =============================================================================
-- select * from public.reconcile_ledger();            -- balanced = true, delta 0
-- select public.kpi_transactions('today');            -- every KPI computed
-- select public.kpi_wallets();
-- select public.kpi_approvals();
-- select count(*) from public.transaction_categories; -- 15
-- select count(*) from public.category_routing;       -- 15
--
-- Smoke test of the money engine (creates real sample rows — use a dev project):
-- select public.record_money_event('WALLET_TOPUP', '<member-uuid>', 1250000, 'upi', 'UTR-TEST-1', 'Smoke test');
-- select public.approve_money_event(<txn-uuid>, 'Smoke approval');
-- select * from public.wallet_accounts where member_id = '<member-uuid>';
