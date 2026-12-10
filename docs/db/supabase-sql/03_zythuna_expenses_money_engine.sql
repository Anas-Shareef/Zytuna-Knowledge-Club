-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 3 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0007 — ZYTHUNA FUND
-- =============================================================================

create table if not exists public.zf_contributions (
  id             uuid primary key default gen_random_uuid(),
  member_id      uuid not null references public.members (id),
  cycle_month    date not null,
  amount_paise   bigint not null check (amount_paise > 0),
  transaction_id uuid unique references public.ledger_transactions (id),
  status         text not null default 'pending'
                 check (status in ('pending', 'verified', 'void')),
  created_at     timestamptz not null default now(),
  unique (member_id, cycle_month)
);

create table if not exists public.zf_income_expenses (
  id            uuid primary key default gen_random_uuid(),
  period_month  date not null,
  kind          text not null check (kind in ('income', 'expense')),
  category      text not null,
  amount_paise  bigint not null check (amount_paise > 0),
  note          text,
  created_by    uuid,
  created_at    timestamptz not null default now()
);

create table if not exists public.zf_distributions (
  id                  uuid primary key default gen_random_uuid(),
  period_month        date not null,
  distributable_paise bigint not null check (distributable_paise > 0),
  status              text not null default 'draft'
                      check (status in ('draft', 'confirmed', 'reversed')),
  confirmed_at        timestamptz,
  created_by          uuid,
  created_at          timestamptz not null default now(),
  unique (period_month)
);

create table if not exists public.zf_distribution_lines (
  id              uuid primary key default gen_random_uuid(),
  distribution_id uuid not null references public.zf_distributions (id) on delete cascade,
  member_id       uuid not null references public.members (id),
  share_paise     bigint not null check (share_paise >= 0),
  transaction_id  uuid references public.ledger_transactions (id),
  created_at      timestamptz not null default now()
);

-- Preview uses the same largest-remainder allocation as chit dividends.
create or replace function public.zf_preview_distribution(
  p_period_month date,
  p_distributable_paise bigint
)
returns table (member_id uuid, full_name text, share_paise bigint)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_members uuid[];
  v_names   text[];
  v_shares  bigint[];
  i         integer;
begin
  perform public.assert_permission('zythuna', 'view');

  select array_agg(m.id order by m.joined_at, m.id),
         array_agg(m.full_name order by m.joined_at, m.id)
    into v_members, v_names
  from public.members m
  where m.deleted_at is null
    and exists (
      select 1 from public.transaction_meta tm
      join public.transaction_categories c on c.id = tm.category_id
      where tm.member_id = m.id and c.code = 'ZYTHUNA_CONTRIBUTION' and tm.status = 'completed'
    );

  if v_members is null then
    return;
  end if;

  v_shares := public.allocate_equal(p_distributable_paise, array_length(v_members, 1));

  for i in 1 .. array_length(v_members, 1) loop
    member_id := v_members[i];
    full_name := v_names[i];
    share_paise := v_shares[i];
    return next;
  end loop;
end;
$$;

drop trigger if exists zf_distributions_touch on public.zf_distributions;

-- =============================================================================
-- 0008 — EXPENSES
-- =============================================================================

create table if not exists public.expense_categories (
  id         uuid primary key default gen_random_uuid(),
  code       text not null unique,
  name       text not null,
  is_active  boolean not null default true,
  created_at timestamptz not null default now()
);

insert into public.expense_categories (code, name) values
  ('software',  'Software subscription'),
  ('travel',    'Field travel'),
  ('outreach',  'Member outreach'),
  ('supplies',  'Office supplies'),
  ('audit',     'Audit support'),
  ('other',     'Other')
on conflict (code) do nothing;

create table if not exists public.expense_budgets (
  id            uuid primary key default gen_random_uuid(),
  category_id   uuid not null references public.expense_categories (id) on delete restrict,
  period_month  date not null,
  budget_paise  bigint not null check (budget_paise >= 0),
  created_at    timestamptz not null default now(),
  unique (category_id, period_month)
);

create table if not exists public.expenses (
  id             uuid primary key default gen_random_uuid(),
  reference      text not null unique,
  requester_id   uuid not null references public.members (id),
  category_id    uuid not null references public.expense_categories (id),
  vendor         text,
  amount_paise   bigint not null check (amount_paise > 0),
  expense_date   date not null default current_date,
  fund_module    text not null default 'general'
                 check (fund_module in ('general', 'chit', 'emergency', 'zythuna')),
  has_receipt    boolean not null default false,
  status         text not null default 'draft'
                 check (status in ('draft', 'pending', 'approved', 'rejected', 'paid', 'cancelled')),
  transaction_id uuid references public.ledger_transactions (id),
  note           text,
  decided_by     uuid,
  decided_at     timestamptz,
  decision_reason text,
  deleted_at     timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

create index if not exists expenses_status_idx on public.expenses (status, created_at desc);

drop trigger if exists expenses_touch on public.expenses;
create trigger expenses_touch
  before update on public.expenses
  for each row execute function public.set_updated_at();

-- =============================================================================
-- 0009 — PLATFORM: MONEY ENGINE, SAVED VIEWS, NOTIFICATIONS, RECONCILIATION
-- =============================================================================

create table if not exists public.saved_views (
  id         uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles (id) on delete cascade,
  page       text not null,
  name       text not null,
  query      jsonb not null default '{}'::jsonb,
  is_shared  boolean not null default false,
  created_at timestamptz not null default now(),
  unique (profile_id, page, name)
);

create table if not exists public.notifications (
  id         uuid primary key default gen_random_uuid(),
  profile_id uuid references public.profiles (id) on delete cascade,
  member_id  uuid references public.members (id) on delete cascade,
  title      text not null,
  body       text,
  kind       text not null default 'info' check (kind in ('info', 'warning', 'success', 'error')),
  read_at    timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists notifications_profile_idx
  on public.notifications (profile_id, read_at, created_at desc);

create table if not exists public.import_jobs (
  id          uuid primary key default gen_random_uuid(),
  file_name   text not null,
  status      text not null default 'validated'
              check (status in ('validated', 'committed', 'failed', 'cancelled')),
  rows_total  integer not null default 0,
  rows_ok     integer not null default 0,
  rows_failed integer not null default 0,
  errors      jsonb not null default '[]'::jsonb,
  created_by  uuid,
  created_at  timestamptz not null default now()
);

create table if not exists public.reconciliation_runs (
  id            uuid primary key default gen_random_uuid(),
  debit_total   bigint not null,
  credit_total  bigint not null,
  delta_paise   bigint not null,
  status        text not null check (status in ('balanced', 'drift')),
  run_by        uuid,
  created_at    timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Resolve a routing "kind" to a concrete account.
-- ---------------------------------------------------------------------------
create or replace function public.account_for_kind(p_kind text, p_member_id uuid default null)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_id uuid;
begin
  perform public.assert_account_kind(p_kind);

  case p_kind
    when 'member_available' then
      if p_member_id is null then raise exception 'member_available needs a member'; end if;
      v_id := public.wallet_account(p_member_id, 'available');
    when 'member_pending' then
      if p_member_id is null then raise exception 'member_pending needs a member'; end if;
      v_id := public.wallet_account(p_member_id, 'pending');
    when 'member_locked' then
      if p_member_id is null then raise exception 'member_locked needs a member'; end if;
      v_id := public.wallet_account(p_member_id, 'locked');
    when 'fund_chit' then
      select id into v_id from public.accounts where code = 'FUND-CHIT';
    when 'fund_emergency' then
      select id into v_id from public.accounts where code = 'FUND-EMERGENCY';
    when 'fund_zythuna' then
      select id into v_id from public.accounts where code = 'FUND-ZYTHUNA';
    when 'expense' then
      select id into v_id from public.accounts where code = 'SYS-EXPENSE';
    when 'fee_income' then
      select id into v_id from public.accounts where code = 'SYS-FEE-INCOME';
    when 'bank' then
      select id into v_id from public.accounts where code = 'SYS-BANK';
    when 'suspense' then
      select id into v_id from public.accounts where code = 'SYS-SUSPENSE';
    else
      raise exception 'Unresolved routing kind %', p_kind using errcode = '22023';
  end case;

  if v_id is null then
    raise exception 'No account found for routing kind %', p_kind;
  end if;

  return v_id;
end;
$$;

create or replace function public.post_routed_legs(
  p_transaction_id uuid,
  p_route public.category_routing,
  p_member_id uuid,
  p_amount_paise bigint,
  p_stage text
)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_debit_kind  text;
  v_credit_kind text;
begin
  if p_stage = 'intake' then
    v_debit_kind  := p_route.intake_debit_kind;
    v_credit_kind := p_route.intake_credit_kind;
  else
    v_debit_kind  := p_route.final_debit_kind;
    v_credit_kind := p_route.final_credit_kind;
  end if;

  if v_debit_kind is null then
    return;
  end if;

  perform public.post_leg(p_transaction_id, public.account_for_kind(v_debit_kind, p_member_id),
                          p_amount_paise, 'debit', p_stage);
  perform public.post_leg(p_transaction_id, public.account_for_kind(v_credit_kind, p_member_id),
                          p_amount_paise, 'credit', p_stage);
end;
$$;

-- ---------------------------------------------------------------------------
-- record_money_event — the single intake for every rupee
-- ---------------------------------------------------------------------------
create or replace function public.record_money_event(
  p_category_code   text,
  p_member_id       uuid,
  p_amount_paise    bigint,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_note            text default null,
  p_idempotency_key uuid default null,
  p_linked_type     text default null,
  p_linked_id       uuid default null,
  p_occurred_at     timestamptz default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_cat       public.transaction_categories;
  v_route     public.category_routing;
  v_txn       uuid;
  v_existing  uuid;
  v_status    text;
  v_reference text;
  v_required  integer;
  v_request   uuid;
begin
  select * into v_cat from public.transaction_categories where code = p_category_code;
  if not found then
    raise exception 'Unknown category %', p_category_code using errcode = '22023';
  end if;
  if not v_cat.is_active then
    raise exception 'Category % is inactive', p_category_code using errcode = '22023';
  end if;

  perform public.assert_permission(v_cat.module, 'create');

  if p_amount_paise is null or p_amount_paise <= 0 then
    raise exception 'Amount must be greater than zero';
  end if;

  if p_member_id is not null then
    if not exists (select 1 from public.members
                   where id = p_member_id and status = 'active' and deleted_at is null) then
      raise exception 'Member is not active' using errcode = '22023';
    end if;

    if exists (select 1 from public.wallet_status ws
               where ws.member_id = p_member_id and ws.status = 'frozen') then
      raise exception 'Wallet is frozen for this member' using errcode = '22023';
    end if;
  end if;

  if p_method is not null and not exists (
    select 1 from public.payment_methods where code = p_method and is_active
  ) then
    raise exception 'Unknown or inactive payment method %', p_method using errcode = '22023';
  end if;

  -- Idempotency: same key returns the original transaction, never a duplicate.
  if p_idempotency_key is not null then
    select transaction_id into v_existing
    from public.transaction_meta where idempotency_key = p_idempotency_key;
    if v_existing is not null then
      return v_existing;
    end if;
  end if;

  -- Duplicate UTR guard.
  if p_external_ref is not null and coalesce(public.setting('duplicate_utr', 'block'), 'block') = 'block' then
    if exists (select 1 from public.transaction_meta
               where external_ref = p_external_ref and method = p_method) then
      raise exception 'Duplicate reference % for %', p_external_ref, p_method using errcode = '23505';
    end if;
  end if;

  select * into v_route from public.category_routing where category_id = v_cat.id;
  if not found then
    raise exception 'No routing configured for %', v_cat.code;
  end if;

  if v_cat.code in ('ADJUSTMENT', 'REVERSAL') then
    raise exception 'Use adjust_wallet_balance() / void_transaction() for %', v_cat.code;
  end if;

  v_status := case when v_route.auto_post then 'completed' else 'pending' end;
  v_reference := public.next_reference('ZF');

  insert into public.ledger_transactions (reference, occurred_at, description, created_by)
  values (v_reference, coalesce(p_occurred_at, now()), coalesce(p_note, v_cat.name), auth.uid())
  returning id into v_txn;

  insert into public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction, method,
    external_ref, status, note, linked_type, linked_id, idempotency_key, requested_by
  ) values (
    v_txn, v_cat.id, v_cat.module, p_member_id, p_amount_paise, v_cat.direction, p_method,
    p_external_ref, v_status, p_note, p_linked_type, p_linked_id, p_idempotency_key, auth.uid()
  );

  perform public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'intake');

  if v_route.auto_post then
    perform public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'final');
    perform public.assert_balanced(v_txn);
  end if;

  if not v_route.auto_post and not v_cat.requires_approval then
    -- Nothing to approve: behave like an auto-posted entry.
    update public.transaction_meta set status = 'completed', decided_at = now(), decided_by = auth.uid()
    where transaction_id = v_txn;
    v_status := 'completed';
    perform public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'final');
    perform public.assert_balanced(v_txn);
  end if;

  v_required := public.required_approvals_for(p_amount_paise);

  if v_status = 'pending' then
    if v_cat.code = 'WALLET_WITHDRAWAL' then
      insert into public.withdrawal_requests (transaction_id, member_id, amount_paise, requested_by)
      values (v_txn, p_member_id, p_amount_paise, auth.uid())
      on conflict (transaction_id) do nothing;
    else
      insert into public.payment_requests (
        transaction_id, category_id, member_id, amount_paise, method, external_ref,
        note, domain_type, domain_id, requested_by
      ) values (
        v_txn, v_cat.id, p_member_id, p_amount_paise, p_method, p_external_ref,
        p_note, p_linked_type, p_linked_id, auth.uid()
      )
      on conflict (transaction_id) do nothing;
      v_request := v_txn;
    end if;

    insert into public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
    values ('transaction', v_txn, 'pending', auth.uid(), v_required)
    on conflict do nothing;
  end if;

  perform public.write_audit('transaction.recorded', 'transaction', v_txn, null,
    jsonb_build_object('category', v_cat.code, 'amount_paise', p_amount_paise, 'status', v_status));

  return v_txn;
end;
$$;

-- ---------------------------------------------------------------------------
-- Domain side effects that must follow an approval
-- ---------------------------------------------------------------------------
create or replace function public.apply_domain_approval(p_transaction_id uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_meta  public.transaction_meta;
  v_code  text;
begin
  select tm.* into v_meta
  from public.transaction_meta tm
  where tm.transaction_id = p_transaction_id;

  select c.code into v_code
  from public.transaction_meta tm
  join public.transaction_categories c on c.id = tm.category_id
  where tm.transaction_id = p_transaction_id;

  case v_code
    when 'CHIT_INSTALLMENT' then
      update public.chit_installments
      set status = 'paid', paid_at = now(), transaction_id = p_transaction_id
      where id = v_meta.linked_id;

      update public.chit_defaults
      set status = 'resolved'
      where installment_id = v_meta.linked_id and status = 'open';

    when 'EMERGENCY_DISBURSEMENT' then
      update public.emergency_requests
      set stage = 'disbursed', transaction_id = p_transaction_id
      where id = v_meta.linked_id;

      insert into public.emergency_loans (request_id, member_id, principal_paise, outstanding_paise,
                                          interest_bp, term_months, due_date)
      select r.id, r.member_id, coalesce(r.amount_approved_paise, r.amount_requested_paise),
             coalesce(r.amount_approved_paise, r.amount_requested_paise),
             r.interest_bp, coalesce(r.term_months, 12),
             (current_date + (coalesce(r.term_months, 12) || ' months')::interval)::date
      from public.emergency_requests r
      where r.id = v_meta.linked_id
      on conflict (request_id) do nothing;

    when 'EMERGENCY_REPAYMENT' then
      update public.emergency_loans l
      set outstanding_paise = greatest(l.outstanding_paise - v_meta.amount_paise, 0),
          status = case when l.outstanding_paise - v_meta.amount_paise <= 0 then 'repaid' else 'active' end
      where l.id = v_meta.linked_id;

      insert into public.emergency_repayments (loan_id, transaction_id, amount_paise, principal_paise)
      values (v_meta.linked_id, p_transaction_id, v_meta.amount_paise, v_meta.amount_paise);

    when 'WALLET_WITHDRAWAL' then
      update public.withdrawal_requests
      set status = 'paid', decided_by = auth.uid(), decided_at = now()
      where transaction_id = p_transaction_id;

    when 'ZYTHUNA_CONTRIBUTION' then
      update public.zf_contributions
      set status = 'verified'
      where transaction_id = p_transaction_id;

    when 'EXPENSE_PAYMENT', 'EXPENSE_REIMBURSEMENT' then
      update public.expenses
      set status = 'paid', transaction_id = p_transaction_id
      where id = v_meta.linked_id;

    when 'CHIT_PRIZE_PAYOUT', 'CHIT_DIVIDEND' then
      update public.chit_payouts
      set transaction_id = p_transaction_id
      where cycle_id = v_meta.linked_id
        and member_id = v_meta.member_id
        and kind = case when v_code = 'CHIT_DIVIDEND' then 'dividend' else 'prize' end;

    else
      null;
  end case;

  if v_meta.linked_type = 'emergency_request' and v_code = 'EMERGENCY_DISBURSEMENT' then
    update public.emergency_requests set stage = 'repaying' where id = v_meta.linked_id;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- approve_money_event — four-eyes aware
-- ---------------------------------------------------------------------------
create or replace function public.approve_money_event(
  p_transaction_id uuid,
  p_note text default null
)
returns text
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_meta      public.transaction_meta;
  v_cat       public.transaction_categories;
  v_route     public.category_routing;
  v_approval  public.approvals;
  v_required  integer;
  v_count     integer;
  v_final_legs integer;
begin
  select * into v_meta from public.transaction_meta where transaction_id = p_transaction_id;
  if not found then
    raise exception 'Transaction % not found', p_transaction_id;
  end if;
  if v_meta.status <> 'pending' then
    raise exception 'Transaction % is %, not pending', p_transaction_id, v_meta.status;
  end if;

  select * into v_cat from public.transaction_categories where id = v_meta.category_id;
  perform public.assert_permission(v_cat.module, 'approve');

  if v_meta.member_id is not null and exists (
    select 1 from public.wallet_status where member_id = v_meta.member_id and status = 'frozen'
  ) then
    raise exception 'Wallet is frozen for this member';
  end if;

  select * into v_approval
  from public.approvals
  where entity_type = 'transaction' and entity_id = p_transaction_id
  order by created_at
  limit 1;

  if v_approval.id is null then
    insert into public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
    values ('transaction', p_transaction_id, 'pending', v_meta.requested_by,
            public.required_approvals_for(v_meta.amount_paise))
    returning * into v_approval;
  end if;

  if v_approval.required_approvals > 1 then
    if exists (
      select 1 from public.approval_steps
      where approval_id = v_approval.id and approver_id = auth.uid()
    ) then
      raise exception 'A distinct second approver is required for this amount' using errcode = '42501';
    end if;
  end if;

  insert into public.approval_steps (approval_id, approver_id, decision, note)
  values (v_approval.id, auth.uid(), 'approved', p_note)
  on conflict (approval_id, approver_id) do nothing;

  v_required := v_approval.required_approvals;
  select count(*) into v_count from public.approval_steps
  where approval_id = v_approval.id and decision = 'approved';

  if v_count < v_required then
    perform public.write_audit('transaction.approval_cast', 'transaction', p_transaction_id, null,
      jsonb_build_object('approvals', v_count, 'required', v_required));
    return 'awaiting_second_approver';
  end if;

  select count(*) into v_final_legs
  from public.ledger_entries
  where transaction_id = p_transaction_id
    and (memo is null or memo not like '% intake');

  select * into v_route from public.category_routing where category_id = v_cat.id;

  if v_final_legs = 0 then
    perform public.post_routed_legs(p_transaction_id, v_route, v_meta.member_id, v_meta.amount_paise, 'final');
    perform public.assert_balanced(p_transaction_id);
  end if;

  update public.transaction_meta
  set status = 'completed', decided_by = auth.uid(), decided_at = now()
  where transaction_id = p_transaction_id;

  update public.approvals
  set status = 'approved'
  where id = v_approval.id;

  perform public.apply_domain_approval(p_transaction_id);

  perform public.write_audit('transaction.approved', 'transaction', p_transaction_id,
    jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'completed'));

  insert into public.notifications (member_id, title, body, kind)
  select v_meta.member_id, 'Payment completed', c.name || ' · ' || (v_meta.amount_paise / 100)::text || ' INR', 'success'
  from public.transaction_categories c
  where c.id = v_meta.category_id and v_meta.member_id is not null;

  return 'completed';
end;
$$;

-- ---------------------------------------------------------------------------
-- reverse_transaction — the only way to undo posted money
-- ---------------------------------------------------------------------------
create or replace function public.reverse_transaction(
  p_transaction_id uuid,
  p_reason text,
  p_new_status text
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_meta      public.transaction_meta;
  v_reversal  uuid;
  v_reference text;
  v_cat       uuid;
  v_entry     record;
begin
  select * into v_meta from public.transaction_meta where transaction_id = p_transaction_id;
  if not found then raise exception 'Transaction % not found', p_transaction_id; end if;
  if v_meta.status in ('reversed', 'rejected') then
    raise exception 'Transaction % is already %', p_transaction_id, v_meta.status;
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'A reason is required';
  end if;

  if p_new_status = 'reversed' then
    perform public.assert_permission(v_meta.module, 'reverse');
    if coalesce(public.setting('void_window_days', '0')::integer, 0) > 0
       and v_meta.created_at < now() - (coalesce(public.setting('void_window_days', '0')::integer, 0) || ' days')::interval then
      raise exception 'The voiding window has closed for this transaction';
    end if;
  end if;

  v_reference := public.next_reference('ZF-RV');

  insert into public.ledger_transactions (reference, occurred_at, description, reversal_of, created_by)
  values (v_reference, now(), 'Reversal: ' || p_reason, p_transaction_id, auth.uid())
  returning id into v_reversal;

  for v_entry in
    select account_id, debit_paise, credit_paise, memo
    from public.ledger_entries
    where transaction_id = p_transaction_id
  loop
    perform public.post_leg(
      v_reversal,
      v_entry.account_id,
      case when v_entry.debit_paise > 0 then v_entry.debit_paise else v_entry.credit_paise end,
      case when v_entry.debit_paise > 0 then 'credit' else 'debit' end,
      'reversal'
    );
  end loop;

  perform public.assert_balanced(v_reversal);

  select id into v_cat from public.transaction_categories where code = 'REVERSAL';

  insert into public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction,
    method, status, note, linked_type, linked_id, requested_by, decided_by, decided_at
  ) values (
    v_reversal, v_cat, v_meta.module, v_meta.member_id, v_meta.amount_paise, 'internal',
    v_meta.method, 'completed', p_reason, 'transaction', p_transaction_id, auth.uid(), auth.uid(), now()
  );

  update public.transaction_meta
  set status = p_new_status,
      decided_by = auth.uid(),
      decided_at = now(),
      rejection_reason = case when p_new_status = 'rejected' then p_reason else rejection_reason end
  where transaction_id = p_transaction_id;

  update public.approvals
  set status = case when p_new_status = 'rejected' then 'rejected' else 'cancelled' end,
      reason = p_reason
  where entity_type = 'transaction' and entity_id = p_transaction_id;

  perform public.write_audit('transaction.' || p_new_status, 'transaction', p_transaction_id,
    jsonb_build_object('status', v_meta.status), jsonb_build_object('status', p_new_status, 'reversal', v_reversal));

  if p_new_status = 'rejected' then
    insert into public.notifications (member_id, title, body, kind)
    select v_meta.member_id, 'Request rejected', p_reason, 'warning'
    where v_meta.member_id is not null;
  end if;

  return v_reversal;
end;
$$;

create or replace function public.reject_money_event(p_transaction_id uuid, p_reason text)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_meta public.transaction_meta;
begin
  select * into v_meta from public.transaction_meta where transaction_id = p_transaction_id;
  if not found then raise exception 'Transaction % not found', p_transaction_id; end if;
  perform public.assert_permission(v_meta.module, 'approve');

  if v_meta.status <> 'pending' then
    raise exception 'Only pending requests can be rejected';
  end if;

  return public.reverse_transaction(p_transaction_id, p_reason, 'rejected');
end;
$$;

create or replace function public.void_transaction(p_transaction_id uuid, p_reason text)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  return public.reverse_transaction(p_transaction_id, p_reason, 'reversed');
end;
$$;

-- ---------------------------------------------------------------------------
-- reclassify_transaction — atomic reversal + re-post
-- ---------------------------------------------------------------------------
create or replace function public.reclassify_transaction(
  p_transaction_id uuid,
  p_new_category_code text,
  p_reason text
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_meta   public.transaction_meta;
  v_cat    public.transaction_categories;
  v_route  public.category_routing;
  v_new    uuid;
  v_ref    text;
begin
  perform public.assert_permission('transactions', 'reverse');

  select * into v_meta from public.transaction_meta where transaction_id = p_transaction_id;
  if not found then raise exception 'Transaction % not found', p_transaction_id; end if;
  if v_meta.status <> 'completed' then
    raise exception 'Only completed transactions can be reclassified';
  end if;

  select * into v_cat from public.transaction_categories
  where code = p_new_category_code and is_active;
  if not found then raise exception 'Unknown or inactive category %', p_new_category_code; end if;

  select * into v_route from public.category_routing where category_id = v_cat.id;
  if v_route.final_debit_kind is null then
    raise exception 'Category % cannot be used for reclassification', p_new_category_code;
  end if;

  perform public.reverse_transaction(p_transaction_id, coalesce(p_reason, 'Reclassified'), 'reversed');

  v_ref := public.next_reference('ZF');

  insert into public.ledger_transactions (reference, occurred_at, description, created_by)
  values (v_ref, now(), 'Reclassified: ' || coalesce(p_reason, v_cat.name), auth.uid())
  returning id into v_new;

  insert into public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction,
    method, external_ref, status, note, linked_type, linked_id, requested_by, decided_by, decided_at
  ) values (
    v_new, v_cat.id, v_cat.module, v_meta.member_id, v_meta.amount_paise, v_cat.direction,
    v_meta.method, null, 'completed', coalesce(p_reason, v_meta.note), v_meta.linked_type, v_meta.linked_id,
    auth.uid(), auth.uid(), now()
  );

  perform public.post_routed_legs(v_new, v_route, v_meta.member_id, v_meta.amount_paise, 'final');
  perform public.assert_balanced(v_new);

  perform public.write_audit('transaction.reclassified', 'transaction', p_transaction_id,
    jsonb_build_object('category_id', v_meta.category_id),
    jsonb_build_object('category_id', v_cat.id, 'replacement', v_new));

  return v_new;
end;
$$;

-- ---------------------------------------------------------------------------
-- Wallet adjustments (deliberate, reason-first, second approver above limit)
-- ---------------------------------------------------------------------------
create or replace function public.adjust_wallet_balance(
  p_member_id uuid,
  p_bucket text,
  p_direction text,
  p_amount_paise bigint,
  p_reason text,
  p_second_approver_id uuid default null
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_cat    uuid;
  v_txn    uuid;
  v_ref    text;
  v_wallet uuid;
  v_offset uuid;
  v_required integer;
begin
  perform public.assert_permission('wallets', 'create');

  if p_amount_paise is null or p_amount_paise <= 0 then
    raise exception 'Adjustment amount must be positive';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'An adjustment reason is required';
  end if;

  v_required := public.required_approvals_for(p_amount_paise);
  if v_required > 1 and p_second_approver_id is null then
    raise exception 'A second approver is required above the four-eyes threshold';
  end if;

  select id into v_cat from public.transaction_categories where code = 'ADJUSTMENT';
  v_ref := public.next_reference('ZF-ADJ');

  insert into public.ledger_transactions (reference, description, created_by)
  values (v_ref, 'Adjustment: ' || p_reason, auth.uid())
  returning id into v_txn;

  v_wallet := public.wallet_account(p_member_id, p_bucket);
  v_offset := public.account_for_kind('suspense', null);

  if p_direction = 'increase' then
    perform public.post_leg(v_txn, v_wallet, p_amount_paise, 'credit', p_reason);
    perform public.post_leg(v_txn, v_offset, p_amount_paise, 'debit', p_reason);
  else
    perform public.post_leg(v_txn, v_wallet, p_amount_paise, 'debit', p_reason);
    perform public.post_leg(v_txn, v_offset, p_amount_paise, 'credit', p_reason);
  end if;

  perform public.assert_balanced(v_txn);

  insert into public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction,
    status, note, requested_by, decided_by, decided_at
  ) values (
    v_txn, v_cat, 'wallet', p_member_id, p_amount_paise, 'internal',
    'completed', p_reason, auth.uid(), auth.uid(), now()
  );

  insert into public.wallet_adjustments (
    transaction_id, member_id, bucket, direction, amount_paise, reason,
    status, requested_by, second_approver_id, decided_at
  ) values (
    v_txn, p_member_id, p_bucket, p_direction, p_amount_paise, p_reason,
    'approved', auth.uid(), p_second_approver_id, now()
  );

  perform public.write_audit('wallet.adjusted', 'transaction', v_txn, null,
    jsonb_build_object('member_id', p_member_id, 'bucket', p_bucket,
                       'direction', p_direction, 'amount_paise', p_amount_paise));

  return v_txn;
end;
$$;

-- ---------------------------------------------------------------------------
-- Bulk actions: one transaction per row, per-row result report
-- ---------------------------------------------------------------------------
create or replace function public.bulk_transaction_action(
  p_transaction_ids uuid[],
  p_action text,
  p_reason text default null
)
returns table (transaction_id uuid, ok boolean, message text)
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_id uuid;
begin
  if p_action not in ('approve', 'reject', 'void', 'tag') then
    raise exception 'Unsupported bulk action %', p_action using errcode = '22023';
  end if;

  perform public.assert_permission(
    'transactions',
    case p_action
      when 'approve' then 'approve'
      when 'reject'  then 'approve'
      when 'void'    then 'reverse'
      else 'edit'
    end
  );

  foreach v_id in array p_transaction_ids loop
    begin
      if p_action = 'approve' then
        perform public.approve_money_event(v_id, p_reason);
        transaction_id := v_id; ok := true; message := 'approved'; return next;
      elsif p_action = 'reject' then
        perform public.reject_money_event(v_id, p_reason);
        transaction_id := v_id; ok := true; message := 'rejected'; return next;
      elsif p_action = 'void' then
        perform public.void_transaction(v_id, p_reason);
        transaction_id := v_id; ok := true; message := 'voided'; return next;
      else
        update public.transaction_meta
        set tags = array(select distinct unnest(tags || coalesce(p_reason, '')))
        where transaction_id = v_id;
        transaction_id := v_id; ok := true; message := 'tagged'; return next;
      end if;
    exception when others then
      transaction_id := v_id; ok := false; message := sqlerrm; return next;
    end;
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- Reconciliation
-- ---------------------------------------------------------------------------
create or replace function public.reconcile_ledger()
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_debit   bigint;
  v_credit  bigint;
  v_unbalanced integer;
begin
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
