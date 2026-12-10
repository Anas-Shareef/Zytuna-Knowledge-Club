-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 2 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0004 — WALLETS
-- =============================================================================

-- One account row per member per bucket; created on demand.
create or replace function public.wallet_account(p_member_id uuid, p_bucket text)
returns uuid
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_id uuid;
begin
  if p_bucket not in ('available', 'pending', 'locked') then
    raise exception 'Unknown wallet bucket %', p_bucket using errcode = '22023';
  end if;

  select id into v_id
  from public.accounts
  where owner_member_id = p_member_id and wallet_bucket = p_bucket;

  if v_id is null then
    insert into public.accounts (code, name, kind, normal_balance, module, owner_member_id, wallet_bucket)
    values (
      'WALLET-' || p_bucket || ':' || p_member_id,
      'Wallet ' || p_bucket,
      'liability',
      'credit',
      'wallet',
      p_member_id,
      p_bucket
    )
    on conflict (code) do nothing
    returning id into v_id;

    if v_id is null then
      select id into v_id from public.accounts
      where owner_member_id = p_member_id and wallet_bucket = p_bucket;
    end if;
  end if;

  return v_id;
end;
$$;

create or replace function public.ensure_member_wallet(p_member_id uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.wallet_account(p_member_id, 'available');
  perform public.wallet_account(p_member_id, 'pending');
  perform public.wallet_account(p_member_id, 'locked');
end;
$$;

create table if not exists public.wallet_status (
  member_id   uuid primary key references public.members (id) on delete restrict,
  status      text not null default 'active' check (status in ('active', 'frozen')),
  reason      text,
  updated_by  uuid,
  updated_at  timestamptz not null default now()
);

create table if not exists public.member_bank_accounts (
  id            uuid primary key default gen_random_uuid(),
  member_id     uuid not null references public.members (id) on delete restrict,
  bank_name     text not null,
  account_last4 text not null check (account_last4 ~ '^[0-9]{4}$'),
  ifsc          text,
  is_primary    boolean not null default false,
  verified      boolean not null default false,
  deleted_at    timestamptz,
  created_at    timestamptz not null default now()
);

create table if not exists public.wallet_adjustments (
  id                  uuid primary key default gen_random_uuid(),
  transaction_id      uuid unique references public.ledger_transactions (id),
  member_id           uuid not null references public.members (id),
  bucket              text not null check (bucket in ('available', 'pending', 'locked')),
  direction           text not null check (direction in ('increase', 'decrease')),
  amount_paise        bigint not null check (amount_paise > 0),
  reason              text not null,
  status              text not null default 'pending'
                      check (status in ('pending', 'approved', 'rejected')),
  requested_by        uuid,
  second_approver_id  uuid,
  decided_at          timestamptz,
  created_at          timestamptz not null default now()
);

create or replace view public.wallet_accounts as
with bucket_balances as (
  select a.owner_member_id as member_id,
         a.wallet_bucket,
         sum(case when a.normal_balance = 'debit'
                  then e.debit_paise - e.credit_paise
                  else e.credit_paise - e.debit_paise end) as balance_paise,
         max(e.created_at) as last_at
  from public.accounts a
  join public.ledger_entries e on e.account_id = a.id
  where a.wallet_bucket is not null
  group by 1, 2
),
withdrawn as (
  select tm.member_id,
         sum(tm.amount_paise) as withdrawn_paise,
         max(tm.created_at) as last_at
  from public.transaction_meta tm
  join public.transaction_categories c on c.id = tm.category_id
  where c.code = 'WALLET_WITHDRAWAL' and tm.status = 'completed'
  group by 1
)
select
  m.id                                                        as member_id,
  m.full_name,
  m.phone,
  m.kyc_status,
  coalesce(av.balance_paise, 0)                               as available_paise,
  coalesce(pe.balance_paise, 0)                               as pending_paise,
  coalesce(lo.balance_paise, 0)                               as locked_paise,
  coalesce(wd.withdrawn_paise, 0)                             as withdrawn_paise,
  coalesce(ws.status, 'active')                               as wallet_status,
  greatest(
    coalesce(av.last_at, '-infinity'::timestamptz),
    coalesce(pe.last_at, '-infinity'::timestamptz),
    coalesce(lo.last_at, '-infinity'::timestamptz),
    coalesce(wd.last_at, '-infinity'::timestamptz)
  )                                                           as last_activity_at
from public.members m
left join bucket_balances av on av.member_id = m.id and av.wallet_bucket = 'available'
left join bucket_balances pe on pe.member_id = m.id and pe.wallet_bucket = 'pending'
left join bucket_balances lo on lo.member_id = m.id and lo.wallet_bucket = 'locked'
left join withdrawn wd      on wd.member_id = m.id
left join public.wallet_status ws on ws.member_id = m.id
where m.deleted_at is null;

-- =============================================================================
-- 0005 — CHIT FUND
-- =============================================================================

create table if not exists public.chit_groups (
  id                        uuid primary key default gen_random_uuid(),
  name                      text not null,
  status                    text not null default 'draft'
                            check (status in ('draft', 'enrolling', 'active', 'completed', 'cancelled')),
  total_cycles              integer not null check (total_cycles between 2 and 120),
  member_slots              integer not null check (member_slots between 2 and 120),
  monthly_installment_paise bigint not null check (monthly_installment_paise > 0),
  commission_bp             integer not null default 500 check (commission_bp between 0 and 5000),
  auction_method            text not null default 'highest_discount'
                            check (auction_method in ('highest_discount', 'lottery')),
  pot_paise                 bigint generated always as (monthly_installment_paise * member_slots) stored,
  start_date                date,
  next_auction_at           timestamptz,
  deleted_at                timestamptz,
  created_by                uuid,
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);

create table if not exists public.chit_members (
  id                  uuid primary key default gen_random_uuid(),
  group_id            uuid not null references public.chit_groups (id) on delete restrict,
  member_id           uuid not null references public.members (id) on delete restrict,
  ticket_no           integer not null,
  is_prized           boolean not null default false,
  prize_cycle_no      integer,
  guarantor_member_id uuid references public.members (id),
  status              text not null default 'active' check (status in ('active', 'removed')),
  joined_at           timestamptz not null default now(),
  unique (group_id, member_id),
  unique (group_id, ticket_no)
);

create table if not exists public.chit_cycles (
  id                    uuid primary key default gen_random_uuid(),
  group_id              uuid not null references public.chit_groups (id) on delete restrict,
  cycle_no              integer not null check (cycle_no >= 1),
  due_date              date not null,
  status                text not null default 'open'
                        check (status in ('open', 'auction', 'closed', 'settled')),
  winner_member_id      uuid references public.members (id),
  bid_discount_paise    bigint,
  payout_paise          bigint,
  commission_paise      bigint,
  dividend_total_paise  bigint,
  closed_at             timestamptz,
  settled_at            timestamptz,
  created_at            timestamptz not null default now(),
  unique (group_id, cycle_no)
);

create table if not exists public.chit_installments (
  id             uuid primary key default gen_random_uuid(),
  group_id       uuid not null references public.chit_groups (id) on delete restrict,
  cycle_id       uuid not null references public.chit_cycles (id) on delete restrict,
  member_id      uuid not null references public.members (id) on delete restrict,
  amount_paise   bigint not null check (amount_paise > 0),
  late_fee_paise bigint not null default 0,
  due_date       date not null,
  status         text not null default 'pending'
                 check (status in ('pending', 'paid', 'overdue', 'waived')),
  paid_at        timestamptz,
  transaction_id uuid references public.ledger_transactions (id),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  unique (cycle_id, member_id)
);

create table if not exists public.chit_bids (
  id              uuid primary key default gen_random_uuid(),
  cycle_id        uuid not null references public.chit_cycles (id) on delete restrict,
  member_id       uuid not null references public.members (id),
  discount_paise  bigint not null check (discount_paise >= 0),
  created_at      timestamptz not null default now(),
  unique (cycle_id, member_id)
);

create table if not exists public.chit_payouts (
  id             uuid primary key default gen_random_uuid(),
  cycle_id       uuid not null references public.chit_cycles (id) on delete restrict,
  member_id      uuid not null references public.members (id),
  kind           text not null check (kind in ('prize', 'dividend')),
  amount_paise   bigint not null check (amount_paise > 0),
  transaction_id uuid references public.ledger_transactions (id),
  created_at     timestamptz not null default now()
);

create table if not exists public.chit_defaults (
  id                   uuid primary key default gen_random_uuid(),
  group_id             uuid not null references public.chit_groups (id) on delete restrict,
  member_id            uuid not null references public.members (id),
  installment_id       uuid references public.chit_installments (id),
  overdue_paise        bigint not null default 0,
  late_fee_paise       bigint not null default 0,
  status               text not null default 'open'
                       check (status in ('open', 'resolved', 'written_off')),
  notes                text,
  created_at           timestamptz not null default now()
);

drop trigger if exists chit_groups_touch on public.chit_groups;
create trigger chit_groups_touch
  before update on public.chit_groups
  for each row execute function public.set_updated_at();

drop trigger if exists chit_installments_touch on public.chit_installments;
create trigger chit_installments_touch
  before update on public.chit_installments
  for each row execute function public.set_updated_at();

-- Largest-remainder allocation so shares always sum to the exact total.
create or replace function public.allocate_equal(p_total bigint, p_count integer)
returns bigint[]
language plpgsql immutable
as $$
declare
  v_base bigint;
  v_rem  integer;
  v_out  bigint[] := '{}';
  i      integer;
begin
  if p_count <= 0 then
    return '{}';
  end if;

  v_base := p_total / p_count;
  v_rem  := (p_total % p_count)::integer;

  for i in 1 .. p_count loop
    v_out := v_out || (v_base + case when i <= v_rem then 1 else 0 end);
  end loop;

  return v_out;
end;
$$;

-- Generates one installment row per active member for a cycle.
create or replace function public.chit_generate_cycle_dues(p_group_id uuid, p_cycle_id uuid)
returns integer
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_group public.chit_groups;
  v_cycle public.chit_cycles;
  v_count integer := 0;
begin
  perform public.assert_permission('chit', 'create');

  select * into v_group from public.chit_groups where id = p_group_id and deleted_at is null;
  if not found then raise exception 'Chit group not found'; end if;

  select * into v_cycle from public.chit_cycles where id = p_cycle_id and group_id = p_group_id;
  if not found then raise exception 'Chit cycle not found for this group'; end if;

  insert into public.chit_installments (group_id, cycle_id, member_id, amount_paise, due_date)
  select p_group_id, p_cycle_id, cm.member_id, v_group.monthly_installment_paise, v_cycle.due_date
  from public.chit_members cm
  where cm.group_id = p_group_id and cm.status = 'active'
  on conflict (cycle_id, member_id) do nothing;

  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

create or replace function public.chit_open_auction(p_cycle_id uuid)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('chit', 'approve');

  update public.chit_cycles
  set status = 'auction'
  where id = p_cycle_id and status = 'open';

  if not found then
    raise exception 'Cycle % is not open for auction', p_cycle_id;
  end if;
end;
$$;

create or replace function public.chit_place_bid(p_cycle_id uuid, p_member_id uuid, p_discount_paise bigint)
returns void
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_cycle public.chit_cycles;
begin
  perform public.assert_permission('chit', 'create');

  select * into v_cycle from public.chit_cycles where id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if v_cycle.status not in ('open', 'auction') then
    raise exception 'Bids are closed for this cycle';
  end if;

  if exists (
    select 1 from public.chit_members
    where group_id = v_cycle.group_id and member_id = p_member_id and is_prized
  ) then
    raise exception 'Member has already won a prize in this group';
  end if;

  insert into public.chit_bids (cycle_id, member_id, discount_paise)
  values (p_cycle_id, p_member_id, p_discount_paise)
  on conflict (cycle_id, member_id) do update set discount_paise = excluded.discount_paise;
end;
$$;

-- Computes prize, commission and dividends, and stores the allocation.
-- Nothing is posted to the ledger here: chit_settle_cycle does that.
create or replace function public.chit_declare_winner(
  p_cycle_id uuid,
  p_winner_member_id uuid,
  p_discount_paise bigint
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_cycle        public.chit_cycles;
  v_group        public.chit_groups;
  v_commission   bigint;
  v_payout       bigint;
  v_dividend     bigint;
  v_shares       bigint[];
  v_members      uuid[];
  v_total_shared bigint := 0;
  i              integer;
begin
  perform public.assert_permission('chit', 'approve');

  select * into v_cycle from public.chit_cycles where id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if v_cycle.status = 'settled' then raise exception 'Cycle is already settled'; end if;

  select * into v_group from public.chit_groups where id = v_cycle.group_id;

  if p_discount_paise < 0 or p_discount_paise > v_group.pot_paise then
    raise exception 'Discount must be between 0 and the pot (%)', v_group.pot_paise;
  end if;

  v_commission := (v_group.pot_paise * v_group.commission_bp) / 10000;
  v_payout     := v_group.pot_paise - p_discount_paise;
  v_dividend   := p_discount_paise - v_commission;

  if v_dividend < 0 then
    raise exception 'Commission (%) exceeds the discount (%)', v_commission, p_discount_paise;
  end if;

  -- The three components must add up to the pot exactly.
  if v_payout + v_commission + v_dividend <> v_group.pot_paise then
    raise exception 'Allocation does not reconcile to the pot';
  end if;

  select array_agg(cm.member_id order by cm.ticket_no)
    into v_members
  from public.chit_members cm
  where cm.group_id = v_group.id and cm.status = 'active';

  v_shares := public.allocate_equal(v_dividend, coalesce(array_length(v_members, 1), 0));

  delete from public.chit_payouts where cycle_id = p_cycle_id;

  if v_members is not null then
    for i in 1 .. array_length(v_members, 1) loop
      if v_shares[i] > 0 then
        insert into public.chit_payouts (cycle_id, member_id, kind, amount_paise)
        values (p_cycle_id, v_members[i], 'dividend', v_shares[i]);
        v_total_shared := v_total_shared + v_shares[i];
      end if;
    end loop;
  end if;

  insert into public.chit_payouts (cycle_id, member_id, kind, amount_paise)
  values (p_cycle_id, p_winner_member_id, 'prize', v_payout);

  update public.chit_cycles
  set status = 'closed',
      winner_member_id = p_winner_member_id,
      bid_discount_paise = p_discount_paise,
      payout_paise = v_payout,
      commission_paise = v_commission,
      dividend_total_paise = v_total_shared,
      closed_at = now()
  where id = p_cycle_id;

  update public.chit_members
  set is_prized = true, prize_cycle_no = v_cycle.cycle_no
  where group_id = v_group.id and member_id = p_winner_member_id;

  perform public.write_audit('chit.winner_declared', 'chit_cycle', p_cycle_id, null,
    jsonb_build_object('winner', p_winner_member_id, 'discount_paise', p_discount_paise));

  return jsonb_build_object(
    'pot_paise', v_group.pot_paise,
    'payout_paise', v_payout,
    'commission_paise', v_commission,
    'dividend_total_paise', v_total_shared,
    'dividend_lines', coalesce(array_length(v_members, 1), 0),
    'reconciles', (v_payout + v_commission + v_total_shared) = v_group.pot_paise
  );
end;
$$;

-- =============================================================================
-- 0006 — EMERGENCY FUND
-- =============================================================================

create table if not exists public.emergency_reasons (
  code       text primary key,
  name       text not null,
  is_active  boolean not null default true
);

insert into public.emergency_reasons (code, name) values
  ('medical',    'Medical assistance'),
  ('household',  'Household emergency'),
  ('repayment',  'Repayment support'),
  ('bereavement','Bereavement support')
on conflict (code) do nothing;

create table if not exists public.emergency_requests (
  id                     uuid primary key default gen_random_uuid(),
  reference              text not null unique,
  member_id              uuid not null references public.members (id),
  reason_code            text not null references public.emergency_reasons (code),
  amount_requested_paise bigint not null check (amount_requested_paise > 0),
  amount_approved_paise  bigint check (amount_approved_paise > 0),
  term_months            integer check (term_months between 1 and 60),
  interest_bp            integer not null default 0,
  stage                  text not null default 'submitted'
                         check (stage in ('submitted', 'review', 'approved', 'disbursed', 'repaying', 'closed', 'rejected')),
  eligibility            jsonb,
  note                   text,
  transaction_id         uuid references public.ledger_transactions (id),
  requested_by           uuid,
  decided_by             uuid,
  decided_at             timestamptz,
  decision_reason        text,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);

create index if not exists emergency_requests_stage_idx
  on public.emergency_requests (stage, created_at desc);

create table if not exists public.emergency_loans (
  id                uuid primary key default gen_random_uuid(),
  request_id        uuid not null unique references public.emergency_requests (id),
  member_id         uuid not null references public.members (id),
  principal_paise   bigint not null check (principal_paise > 0),
  outstanding_paise bigint not null check (outstanding_paise >= 0),
  interest_bp       integer not null default 0,
  term_months       integer not null,
  disbursed_at      timestamptz not null default now(),
  due_date          date,
  status            text not null default 'active'
                    check (status in ('active', 'repaid', 'written_off')),
  created_at        timestamptz not null default now()
);

create table if not exists public.emergency_repayments (
  id                  uuid primary key default gen_random_uuid(),
  loan_id             uuid not null references public.emergency_loans (id) on delete restrict,
  transaction_id      uuid references public.ledger_transactions (id),
  amount_paise        bigint not null check (amount_paise > 0),
  principal_paise     bigint not null default 0,
  interest_paise      bigint not null default 0,
  paid_at             timestamptz not null default now(),
  created_at          timestamptz not null default now()
);

drop trigger if exists emergency_requests_touch on public.emergency_requests;
create trigger emergency_requests_touch
  before update on public.emergency_requests
  for each row execute function public.set_updated_at();

-- Eligibility is computed, never hard-coded. Returns the reasons when it fails.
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
