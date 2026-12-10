-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 5 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0011b — READ POLICIES (staff, member self-service, reference data)
-- Without these, every RLS-enabled table would return zero rows.
-- Writes stay blocked: money is only written by SECURITY DEFINER functions.
-- =============================================================================

-- Reference / configuration tables: every signed-in user may read.
do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'transaction_categories', 'category_routing', 'payment_methods',
    'platform_settings', 'emergency_reasons', 'expense_categories', 'role_permissions'
  ] loop
    execute format('drop policy if exists ref_read on public.%I', v_table);
    execute format('create policy ref_read on public.%I for select to authenticated using (true)', v_table);
  end loop;
end;
$$;

-- Operational tables: staff read everything they are allowed to see.
do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'accounts', 'ledger_transactions', 'ledger_entries', 'audit_logs',
    'transaction_meta', 'attachments', 'payment_requests', 'withdrawal_requests',
    'approvals', 'approval_steps', 'wallet_status', 'wallet_adjustments',
    'member_bank_accounts', 'chit_groups', 'chit_members', 'chit_cycles',
    'chit_installments', 'chit_bids', 'chit_payouts', 'chit_defaults',
    'emergency_requests', 'emergency_loans', 'emergency_repayments',
    'zf_contributions', 'zf_income_expenses', 'zf_distributions',
    'zf_distribution_lines', 'expense_budgets', 'expenses',
    'saved_views', 'notifications', 'import_jobs', 'reconciliation_runs',
    'profiles'
  ] loop
    execute format('drop policy if exists staff_read on public.%I', v_table);
    execute format(
      'create policy staff_read on public.%I for select to authenticated
         using (public.current_role_name() in (''super_admin'', ''admin'', ''reviewer''))',
      v_table);
  end loop;
end;
$$;

-- A profile owner can always read their own row.
drop policy if exists self_profile on public.profiles;
create policy self_profile on public.profiles
  for select to authenticated using (id = auth.uid());

-- Members read their own domain rows.
drop policy if exists self_payment_requests on public.payment_requests;
create policy self_payment_requests on public.payment_requests
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_withdrawals on public.withdrawal_requests;
create policy self_withdrawals on public.withdrawal_requests
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_emergency_requests on public.emergency_requests;
create policy self_emergency_requests on public.emergency_requests
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_emergency_loans on public.emergency_loans;
create policy self_emergency_loans on public.emergency_loans
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_emergency_repayments on public.emergency_repayments;
create policy self_emergency_repayments on public.emergency_repayments
  for select to authenticated using (
    exists (select 1 from public.emergency_loans l
            where l.id = loan_id and l.member_id = public.current_member_id())
  );

drop policy if exists self_zf_contributions on public.zf_contributions;
create policy self_zf_contributions on public.zf_contributions
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_expenses on public.expenses;
create policy self_expenses on public.expenses
  for select to authenticated using (requester_id = public.current_member_id());

drop policy if exists self_chit_rows on public.chit_members;
create policy self_chit_rows on public.chit_members
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_chit_installments on public.chit_installments;
create policy self_chit_installments on public.chit_installments
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_chit_payouts on public.chit_payouts;
create policy self_chit_payouts on public.chit_payouts
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_chit_defaults on public.chit_defaults;
create policy self_chit_defaults on public.chit_defaults
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_wallet_adjustments on public.wallet_adjustments;
create policy self_wallet_adjustments on public.wallet_adjustments
  for select to authenticated using (member_id = public.current_member_id());

drop policy if exists self_wallet_status on public.wallet_status;
create policy self_wallet_status on public.wallet_status
  for select to authenticated using (member_id = public.current_member_id());

-- Saved views and notifications can be created by their owner.
drop policy if exists own_saved_views_write on public.saved_views;
create policy own_saved_views_write on public.saved_views
  for insert to authenticated with check (profile_id = auth.uid());

drop policy if exists own_saved_views_update on public.saved_views;
create policy own_saved_views_update on public.saved_views
  for update to authenticated using (profile_id = auth.uid()) with check (profile_id = auth.uid());

drop policy if exists own_saved_views_delete on public.saved_views;
create policy own_saved_views_delete on public.saved_views
  for delete to authenticated using (profile_id = auth.uid());

drop policy if exists own_notifications_update on public.notifications;
create policy own_notifications_update on public.notifications
  for update to authenticated using (profile_id = auth.uid()) with check (profile_id = auth.uid());

-- Attachments: the uploader may insert the metadata row.
drop policy if exists staff_insert_attachments on public.attachments;
create policy staff_insert_attachments on public.attachments
  for insert to authenticated
  with check (public.current_role_name() in ('super_admin', 'admin', 'reviewer'));

-- =============================================================================
-- 0011c — DOMAIN WRAPPERS
-- Thin, permission-checked entry points that every page calls. Each one funnels
-- into record_money_event(), so categories, routing, approvals, four-eyes and
-- the ledger stay in one place.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- CHIT
-- ---------------------------------------------------------------------------
create or replace function public.chit_record_installment(
  p_installment_id uuid,
  p_method text default 'upi',
  p_external_ref text default null,
  p_idempotency_key uuid default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_inst   public.chit_installments;
  v_amount bigint;
begin
  perform public.assert_permission('chit', 'create');

  select * into v_inst from public.chit_installments where id = p_installment_id;
  if not found then
    raise exception 'Installment % not found', p_installment_id using errcode = '22023';
  end if;
  if v_inst.status in ('paid', 'waived') then
    raise exception 'Installment is already %', v_inst.status using errcode = '22023';
  end if;

  v_amount := v_inst.amount_paise + v_inst.late_fee_paise;

  return public.record_money_event(
    'CHIT_INSTALLMENT',
    v_inst.member_id,
    v_amount,
    p_method,
    p_external_ref,
    format('Chit installment due %s', v_inst.due_date),
    p_idempotency_key,
    'chit_installment',
    v_inst.id,
    null
  );
end;
$$;

create or replace function public.chit_settle_cycle(
  p_cycle_id uuid,
  p_method text default 'wallet'
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_cycle     public.chit_cycles;
  v_payout    public.chit_payouts;
  v_txn       uuid;
  v_prize     bigint := 0;
  v_dividend  bigint := 0;
  v_lines     integer := 0;
  v_pending   integer := 0;
begin
  perform public.assert_permission('chit', 'approve');

  select * into v_cycle from public.chit_cycles where id = p_cycle_id;
  if not found then
    raise exception 'Cycle % not found', p_cycle_id using errcode = '22023';
  end if;
  if v_cycle.status not in ('closed', 'auction') then
    raise exception 'Declare a winner before settling cycle %', v_cycle.cycle_no;
  end if;

  for v_payout in
    select * from public.chit_payouts
    where cycle_id = p_cycle_id and transaction_id is null
    order by kind, amount_paise desc
  loop
    v_txn := public.record_money_event(
      case v_payout.kind when 'prize' then 'CHIT_PRIZE_PAYOUT' else 'CHIT_DIVIDEND' end,
      v_payout.member_id,
      v_payout.amount_paise,
      p_method,
      null,
      format('Chit cycle %s %s', v_cycle.cycle_no, v_payout.kind),
      gen_random_uuid(),
      'chit_cycle',
      p_cycle_id,
      null
    );

    update public.chit_payouts set transaction_id = v_txn where id = v_payout.id;
    v_lines := v_lines + 1;

    if v_payout.kind = 'prize' then
      v_prize := v_prize + v_payout.amount_paise;
      if exists (select 1 from public.transaction_meta tm
                 where tm.transaction_id = v_txn and tm.status = 'pending') then
        v_pending := v_pending + 1;
      end if;
    else
      v_dividend := v_dividend + v_payout.amount_paise;
    end if;
  end loop;

  update public.chit_cycles
  set status = 'settled', settled_at = now()
  where id = p_cycle_id and status = 'closed';

  update public.chit_groups g
  set status = 'completed'
  where g.id = v_cycle.group_id
    and not exists (
      select 1 from public.chit_cycles c
      where c.group_id = g.id and c.status <> 'settled'
    );

  perform public.write_audit('chit.cycle_settled', 'chit_cycle', p_cycle_id, null,
    jsonb_build_object('lines', v_lines, 'prize_paise', v_prize, 'dividend_paise', v_dividend));

  return jsonb_build_object(
    'lines', v_lines,
    'prize_paise', v_prize,
    'dividend_paise', v_dividend,
    'awaiting_approval', v_pending
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- ZYTHUNA FUND
-- ---------------------------------------------------------------------------
create or replace function public.zf_record_contribution(
  p_member_id uuid,
  p_cycle_month date,
  p_amount_paise bigint,
  p_method text default 'upi',
  p_external_ref text default null,
  p_idempotency_key uuid default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_month date := date_trunc('month', p_cycle_month)::date;
  v_id    uuid;
  v_txn   uuid;
begin
  perform public.assert_permission('zythuna', 'create');

  if exists (select 1 from public.zf_contributions
             where member_id = p_member_id and cycle_month = v_month) then
    raise exception 'A contribution for % already exists for this member', v_month
      using errcode = '23505';
  end if;

  insert into public.zf_contributions (member_id, cycle_month, amount_paise)
  values (p_member_id, v_month, p_amount_paise)
  returning id into v_id;

  v_txn := public.record_money_event(
    'ZYTHUNA_CONTRIBUTION',
    p_member_id,
    p_amount_paise,
    p_method,
    p_external_ref,
    format('Zythuna contribution %s', to_char(v_month, 'Mon YYYY')),
    p_idempotency_key,
    'zf_contribution',
    v_id,
    null
  );

  update public.zf_contributions set transaction_id = v_txn where id = v_id;

  return v_txn;
end;
$$;

create or replace function public.zf_run_distribution(
  p_period_month date,
  p_distributable_paise bigint,
  p_method text default 'wallet'
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_month    date := date_trunc('month', p_period_month)::date;
  v_dist     uuid;
  v_line     record;
  v_txn      uuid;
  v_total    bigint := 0;
  v_members  integer := 0;
  v_auto     integer := 0;
  v_pending  integer := 0;
begin
  perform public.assert_permission('zythuna', 'approve');

  if p_distributable_paise is null or p_distributable_paise <= 0 then
    raise exception 'Distributable amount must be positive';
  end if;

  if exists (select 1 from public.zf_distributions
             where period_month = v_month and status <> 'reversed') then
    raise exception 'A distribution already exists for %', v_month using errcode = '23505';
  end if;

  insert into public.zf_distributions (period_month, distributable_paise, status, created_by)
  values (v_month, p_distributable_paise, 'draft', auth.uid())
  returning id into v_dist;

  for v_line in
    select * from public.zf_preview_distribution(v_month, p_distributable_paise)
  loop
    v_txn := public.record_money_event(
      'ZYTHUNA_PAYOUT',
      v_line.member_id,
      v_line.share_paise,
      p_method,
      null,
      format('Zythuna distribution %s', to_char(v_month, 'Mon YYYY')),
      gen_random_uuid(),
      'zf_distribution',
      v_dist,
      null
    );

    insert into public.zf_distribution_lines (distribution_id, member_id, share_paise, transaction_id)
    values (v_dist, v_line.member_id, v_line.share_paise, v_txn);

    v_total := v_total + v_line.share_paise;
    v_members := v_members + 1;

    if public.required_approvals_for(v_line.share_paise) = 1 then
      perform public.approve_money_event(v_txn, 'Distribution confirmed');
      v_auto := v_auto + 1;
    else
      v_pending := v_pending + 1;
    end if;
  end loop;

  if v_members = 0 then
    raise exception 'No Zythuna contributors found for this period';
  end if;

  if v_total <> p_distributable_paise then
    raise exception 'Allocation mismatch: % allocated of %', v_total, p_distributable_paise;
  end if;

  update public.zf_distributions
  set status = 'confirmed', confirmed_at = now()
  where id = v_dist;

  perform public.write_audit('zf.distribution_run', 'zf_distribution', v_dist, null,
    jsonb_build_object('period_month', v_month, 'total_paise', v_total, 'members', v_members));

  return jsonb_build_object(
    'distribution_id', v_dist,
    'period_month', v_month,
    'members', v_members,
    'total_paise', v_total,
    'auto_posted', v_auto,
    'awaiting_approval', v_pending
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- EMERGENCY FUND
-- ---------------------------------------------------------------------------
create or replace function public.emergency_submit(
  p_member_id uuid,
  p_reason_code text,
  p_amount_paise bigint,
  p_term_months integer default 12,
  p_note text default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_id   uuid;
  v_ref  text := public.next_reference('ZF-EM');
  v_elig jsonb;
begin
  perform public.assert_permission('emergency', 'create');

  if p_amount_paise is null or p_amount_paise <= 0 then
    raise exception 'Requested amount must be positive';
  end if;

  v_elig := public.check_emergency_eligibility(p_member_id, p_amount_paise);

  insert into public.emergency_requests (
    reference, member_id, reason_code, amount_requested_paise, term_months,
    interest_bp, stage, eligibility, note, requested_by
  ) values (
    v_ref, p_member_id, p_reason_code, p_amount_paise, coalesce(p_term_months, 12),
    coalesce(public.setting('emergency_interest_bp', '0')::integer, 0),
    'submitted', v_elig, p_note, auth.uid()
  )
  returning id into v_id;

  perform public.write_audit('emergency.submitted', 'emergency_request', v_id, null,
    jsonb_build_object('member_id', p_member_id, 'amount_paise', p_amount_paise, 'eligible', v_elig));

  return v_id;
end;
$$;

create or replace function public.emergency_decide(
  p_request_id uuid,
  p_approve boolean,
  p_amount_approved_paise bigint default null,
  p_term_months integer default null,
  p_interest_bp integer default null,
  p_reason text default null
)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_req    public.emergency_requests;
  v_amount bigint;
begin
  perform public.assert_permission('emergency', 'approve');

  select * into v_req from public.emergency_requests where id = p_request_id;
  if not found then
    raise exception 'Emergency request % not found', p_request_id using errcode = '22023';
  end if;
  if v_req.stage not in ('submitted', 'review') then
    raise exception 'Request is already %', v_req.stage using errcode = '22023';
  end if;

  if not p_approve then
    update public.emergency_requests
    set stage = 'rejected', decided_by = auth.uid(), decided_at = now(),
        decision_reason = coalesce(p_reason, 'Rejected')
    where id = p_request_id;

    perform public.write_audit('emergency.rejected', 'emergency_request', p_request_id, null,
      jsonb_build_object('reason', p_reason));
    return;
  end if;

  v_amount := coalesce(p_amount_approved_paise, v_req.amount_requested_paise);
  if v_amount <= 0 or v_amount > v_req.amount_requested_paise then
    raise exception 'Approved amount must be between 1 and the requested amount';
  end if;

  update public.emergency_requests
  set stage = 'approved',
      amount_approved_paise = v_amount,
      term_months = coalesce(p_term_months, term_months),
      interest_bp = coalesce(p_interest_bp, interest_bp),
      decided_by = auth.uid(),
      decided_at = now(),
      decision_reason = p_reason
  where id = p_request_id;

  insert into public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
  values ('emergency_request', p_request_id, 'pending', v_req.requested_by,
          public.required_approvals_for(v_amount));

  perform public.write_audit('emergency.approved', 'emergency_request', p_request_id,
    jsonb_build_object('stage', v_req.stage),
    jsonb_build_object('stage', 'approved', 'amount_paise', v_amount));
end;
$$;

create or replace function public.emergency_disburse(
  p_request_id uuid,
  p_method text default 'bank',
  p_external_ref text default null,
  p_idempotency_key uuid default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_req      public.emergency_requests;
  v_amount   bigint;
  v_pool     bigint;
  v_floor_bp bigint := coalesce(public.setting('emergency_liquidity_floor_bp', '2000')::bigint, 0);
  v_txn      uuid;
begin
  perform public.assert_permission('emergency', 'approve');

  select * into v_req from public.emergency_requests where id = p_request_id;
  if not found then
    raise exception 'Emergency request % not found', p_request_id using errcode = '22023';
  end if;
  if v_req.stage <> 'approved' then
    raise exception 'Only approved requests can be disbursed (current: %)', v_req.stage;
  end if;

  v_amount := coalesce(v_req.amount_approved_paise, v_req.amount_requested_paise);
  v_pool := public.account_balance((select id from public.accounts where code = 'FUND-EMERGENCY'));

  if v_pool < v_amount then
    raise exception 'Fund pool holds % paise, requested %', v_pool, v_amount;
  end if;
  if (v_pool - v_amount) < ((v_pool * v_floor_bp) / 10000) then
    raise exception 'Disbursement would breach the liquidity floor';
  end if;
  if public.required_approvals_for(v_amount) > 1 then
    raise exception 'Above the four-eyes threshold: approve from the Approvals queue';
  end if;

  v_txn := public.record_money_event(
    'EMERGENCY_DISBURSEMENT',
    v_req.member_id,
    v_amount,
    p_method,
    p_external_ref,
    format('Emergency disbursement %s', v_req.reference),
    p_idempotency_key,
    'emergency_request',
    p_request_id,
    null
  );

  perform public.approve_money_event(v_txn, 'Emergency disbursement approved');

  return v_txn;
end;
$$;

create or replace function public.emergency_repay(
  p_loan_id uuid,
  p_amount_paise bigint,
  p_method text default 'wallet',
  p_external_ref text default null,
  p_idempotency_key uuid default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_loan      public.emergency_loans;
  v_available bigint;
  v_txn       uuid;
begin
  perform public.assert_permission('emergency', 'create');

  select * into v_loan from public.emergency_loans where id = p_loan_id;
  if not found then
    raise exception 'Loan % not found', p_loan_id using errcode = '22023';
  end if;
  if v_loan.status <> 'active' then
    raise exception 'Loan is %', v_loan.status using errcode = '22023';
  end if;
  if p_amount_paise is null or p_amount_paise <= 0 or p_amount_paise > v_loan.outstanding_paise then
    raise exception 'Repayment must be between 1 and the outstanding amount (%)', v_loan.outstanding_paise;
  end if;

  v_available := public.account_balance(public.wallet_account(v_loan.member_id, 'available'));
  if v_available < p_amount_paise then
    raise exception 'Wallet available balance % paise is too low for a % paise repayment',
      v_available, p_amount_paise;
  end if;

  if public.required_approvals_for(p_amount_paise) > 1 then
    raise exception 'Above the four-eyes threshold: approve from the Approvals queue';
  end if;

  v_txn := public.record_money_event(
    'EMERGENCY_REPAYMENT',
    v_loan.member_id,
    p_amount_paise,
    p_method,
    p_external_ref,
    'Emergency loan repayment',
    p_idempotency_key,
    'emergency_loan',
    p_loan_id,
    null
  );

  perform public.approve_money_event(v_txn, 'Repayment recorded');

  return v_txn;
end;
$$;

-- ---------------------------------------------------------------------------
-- EXPENSES
-- ---------------------------------------------------------------------------
insert into public.platform_settings (key, value, description) values
  ('receipt_required_above_paise', '100000', 'Receipt becomes mandatory above ₹1,000')
on conflict (key) do nothing;

create or replace function public.expense_submit(
  p_requester_id uuid,
  p_category_id uuid,
  p_amount_paise bigint,
  p_vendor text default null,
  p_expense_date date default current_date,
  p_fund_module text default 'general',
  p_has_receipt boolean default false,
  p_note text default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_id       uuid;
  v_ref      text := public.next_reference('ZF-EX');
  v_required bigint := coalesce(public.setting('receipt_required_above_paise', '100000')::bigint, 0);
begin
  perform public.assert_permission('expenses', 'create');

  if p_amount_paise is null or p_amount_paise <= 0 then
    raise exception 'Expense amount must be positive';
  end if;
  if v_required > 0 and p_amount_paise > v_required and not coalesce(p_has_receipt, false) then
    raise exception 'A receipt is required above % paise', v_required;
  end if;

  insert into public.expenses (
    reference, requester_id, category_id, vendor, amount_paise, expense_date,
    fund_module, has_receipt, status, note
  ) values (
    v_ref, p_requester_id, p_category_id, p_vendor, p_amount_paise,
    coalesce(p_expense_date, current_date), coalesce(p_fund_module, 'general'),
    coalesce(p_has_receipt, false), 'pending', p_note
  )
  returning id into v_id;

  perform public.write_audit('expense.submitted', 'expense', v_id, null,
    jsonb_build_object('amount_paise', p_amount_paise, 'requester_id', p_requester_id));

  return v_id;
end;
$$;

create or replace function public.expense_decide(
  p_expense_id uuid,
  p_approve boolean,
  p_reason text default null
)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_exp public.expenses;
begin
  perform public.assert_permission('expenses', 'approve');

  select * into v_exp from public.expenses where id = p_expense_id and deleted_at is null;
  if not found then
    raise exception 'Expense % not found', p_expense_id using errcode = '22023';
  end if;
  if v_exp.status <> 'pending' then
    raise exception 'Expense is %, not pending', v_exp.status using errcode = '22023';
  end if;

  update public.expenses
  set status = case when p_approve then 'approved' else 'rejected' end,
      decided_by = auth.uid(),
      decided_at = now(),
      decision_reason = p_reason
  where id = p_expense_id;

  perform public.write_audit(
    case when p_approve then 'expense.approved' else 'expense.rejected' end,
    'expense', p_expense_id,
    jsonb_build_object('status', v_exp.status),
    jsonb_build_object('status', case when p_approve then 'approved' else 'rejected' end, 'reason', p_reason));
end;
$$;

create or replace function public.expense_pay(
  p_expense_id uuid,
  p_method text default 'bank',
  p_external_ref text default null,
  p_idempotency_key uuid default null,
  p_reimburse_to_wallet boolean default true
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_exp  public.expenses;
  v_code text;
  v_txn  uuid;
begin
  perform public.assert_permission('expenses', 'approve');

  select * into v_exp from public.expenses where id = p_expense_id and deleted_at is null;
  if not found then
    raise exception 'Expense % not found', p_expense_id using errcode = '22023';
  end if;
  if v_exp.status <> 'approved' then
    raise exception 'Expense is %, not approved', v_exp.status using errcode = '22023';
  end if;

  if public.required_approvals_for(v_exp.amount_paise) > 1 then
    raise exception 'Above the four-eyes threshold: approve from the Approvals queue';
  end if;

  v_code := case when coalesce(p_reimburse_to_wallet, true)
                 then 'EXPENSE_REIMBURSEMENT' else 'EXPENSE_PAYMENT' end;

  v_txn := public.record_money_event(
    v_code,
    v_exp.requester_id,
    v_exp.amount_paise,
    p_method,
    p_external_ref,
    format('Expense %s', v_exp.reference),
    p_idempotency_key,
    'expense',
    p_expense_id,
    null
  );

  perform public.approve_money_event(v_txn, 'Expense paid');

  update public.expenses
  set status = 'paid', transaction_id = v_txn
  where id = p_expense_id;

  return v_txn;
end;
$$;

-- ---------------------------------------------------------------------------
-- Wallets: withdrawal request + statement helper
-- ---------------------------------------------------------------------------
create or replace function public.wallet_withdraw(
  p_member_id uuid,
  p_amount_paise bigint,
  p_method text default 'bank',
  p_external_ref text default null,
  p_idempotency_key uuid default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_available bigint;
begin
  perform public.assert_permission('wallets', 'create');

  v_available := public.account_balance(public.wallet_account(p_member_id, 'available'));
  if v_available < p_amount_paise then
    raise exception 'Available balance % paise is below the requested % paise',
      v_available, p_amount_paise;
  end if;

  return public.record_money_event(
    'WALLET_WITHDRAWAL', p_member_id, p_amount_paise, p_method, p_external_ref,
    'Wallet withdrawal', p_idempotency_key, 'withdrawal', p_member_id, null
  );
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
language sql stable security definer set search_path = public, pg_temp
as $$
  select tm.transaction_id, lt.reference, lt.occurred_at, c.name, tm.status,
         tm.direction, tm.amount_paise
  from public.transaction_meta tm
  join public.ledger_transactions lt on lt.id = tm.transaction_id
  join public.transaction_categories c on c.id = tm.category_id
  where tm.member_id = p_member_id
  order by lt.occurred_at desc
  limit coalesce(p_limit, 50);
$$;

-- ---------------------------------------------------------------------------
-- Grants for everything added above
-- ---------------------------------------------------------------------------
grant execute on function public.chit_record_installment(uuid, text, text, uuid) to authenticated;
grant execute on function public.chit_settle_cycle(uuid, text) to authenticated;
grant execute on function public.zf_record_contribution(uuid, date, bigint, text, text, uuid) to authenticated;
grant execute on function public.zf_run_distribution(date, bigint, text) to authenticated;
grant execute on function public.emergency_submit(uuid, text, bigint, integer, text) to authenticated;
grant execute on function public.emergency_decide(uuid, boolean, bigint, integer, integer, text) to authenticated;
grant execute on function public.emergency_disburse(uuid, text, text, uuid) to authenticated;
grant execute on function public.emergency_repay(uuid, bigint, text, text, uuid) to authenticated;
grant execute on function public.expense_submit(uuid, uuid, bigint, text, date, text, boolean, text) to authenticated;
grant execute on function public.expense_decide(uuid, boolean, text) to authenticated;
grant execute on function public.expense_pay(uuid, text, text, uuid, boolean) to authenticated;
grant execute on function public.wallet_withdraw(uuid, bigint, text, text, uuid) to authenticated;
grant execute on function public.wallet_statement(uuid, integer) to authenticated;

-- =============================================================================
-- FINAL VERIFICATION
-- =============================================================================
-- 1) select * from public.reconcile_ledger();                 -- balanced = true
-- 2) select count(*) from public.transaction_categories;      -- 15
-- 3) select count(*) from public.category_routing;            -- 15
-- 4) select public.kpi_transactions('today');
-- 5) select public.kpi_wallets();
-- 6) select public.kpi_approvals();
--
-- End of schema.
