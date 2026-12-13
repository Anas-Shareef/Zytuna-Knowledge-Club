-- =============================================================================
--  ZYTHUNA FINANCE — DYNAMIC SUPER ADMIN MONEY PAGES
--  Target: Supabase / Postgres 15+
--  Covers PRD migrations 0002 → 0011 (plus an idempotent 0001-compatible core).
--
--  HOW TO USE
--    1. Open Lovable → Supabase → SQL editor.
--    2. Paste this entire file and Run. It is written to be safe to re-run.
--    3. Ask Lovable to keep it as the schema source of truth (migrations
--       0002_categories_routing … 0011_rls).
--    4. Verify:  select * from public.reconcile_ledger();
--                select * from public.kpi_transactions('today');
--
--  IMPORTANT
--    * If your project already has 0001_core_ledger.sql, Part 0 below is
--      written with IF NOT EXISTS / CREATE OR REPLACE, so it will not drop
--      anything. If your 0001 uses different column names, align Part 0 with
--      it before running — every later section depends on this contract.
--    * Nothing in here deletes rows. "Delete" is always a soft delete
--      (deleted_at) or a reversal, per PRD section 4.
--    * Every money column is bigint paise. No floats, no money type.
--
--  CONVENTIONS
--    * Ledger entry: exactly one of debit_paise / credit_paise is > 0.
--    * Balance of an account:
--          normal_balance = 'debit'  → (sum debits − sum credits)
--          normal_balance = 'credit' → (sum credits − sum debits)
--      Member wallet buckets, the three fund pools and system income are
--      credit-normal (liabilities / fund balances from the club's point of
--      view). Bank, suspense and expenses are debit-normal.
--      So "money collected into a fund" CREDITS the fund account and a
--      disbursement DEBITS it; account_balance() already applies this.
--    * "Void" = create a mirrored reversal + mark transaction_meta.reversed.
--      The original ledger transaction is never modified or removed.
-- =============================================================================


-- =============================================================================
-- PART 0 — CORE LEDGER CONTRACT (equivalent of 0001_core_ledger.sql)
-- Skip this part only if 0001 already defines the same objects.
-- =============================================================================

create extension if not exists "pgcrypto";

-- ---------------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------
create table if not exists public.members (
  id            uuid primary key default gen_random_uuid(),
  full_name     text not null,
  email         text,
  phone         text,
  status        text not null default 'active'
                check (status in ('active', 'inactive')),
  kyc_status    text not null default 'pending'
                check (kyc_status in ('pending', 'verified', 'rejected')),
  joined_at     timestamptz not null default now(),
  deleted_at    timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

create unique index if not exists members_email_key
  on public.members (lower(email)) where email is not null and deleted_at is null;

-- ---------------------------------------------------------------------------
-- Staff profiles  (auth.users → role)
-- ---------------------------------------------------------------------------
create table if not exists public.profiles (
  id                  uuid primary key references auth.users (id) on delete cascade,
  full_name           text,
  role                text not null default 'member'
                      check (role in ('super_admin', 'admin', 'reviewer', 'member')),
  member_id           uuid references public.members (id),
  approval_limit_paise bigint not null default 0,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

create table if not exists public.role_permissions (
  role    text not null,
  module  text not null,
  action  text not null check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export', 'reverse')),
  allowed boolean not null default true,
  primary key (role, module, action)
);

insert into public.role_permissions (role, module, action, allowed) values
  ('super_admin', 'transactions', 'reverse', true),
  ('admin',       'transactions', 'view',    true),
  ('admin',       'transactions', 'create',  true),
  ('admin',       'transactions', 'export',  true),
  ('admin',       'wallets',      'view',    true),
  ('admin',       'wallets',      'create',  true),
  ('admin',       'wallets',      'approve', true),
  ('admin',       'approvals',    'view',    true),
  ('admin',       'approvals',    'approve', true),
  ('admin',       'chit',         'view',    true),
  ('admin',       'chit',         'create',  true),
  ('admin',       'chit',         'approve', true),
  ('admin',       'emergency',    'view',    true),
  ('admin',       'emergency',    'create',  true),
  ('admin',       'emergency',    'approve', true),
  ('admin',       'zythuna',      'view',    true),
  ('admin',       'zythuna',      'create',  true),
  ('admin',       'expenses',     'view',    true),
  ('admin',       'expenses',     'create',  true),
  ('admin',       'expenses',     'approve', true),
  ('reviewer',    'approvals',    'view',    true),
  ('reviewer',    'approvals',    'approve', true)
on conflict (role, module, action) do nothing;

create or replace function public.current_role_name()
returns text
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce((select p.role from public.profiles p where p.id = auth.uid()), 'member');
$$;

create or replace function public.current_member_id()
returns uuid
language sql stable security definer set search_path = public, pg_temp
as $$
  select p.member_id from public.profiles p where p.id = auth.uid();
$$;

create or replace function public.has_permission(p_module text, p_action text)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select public.current_role_name() = 'super_admin'
      or exists (
           select 1
           from public.role_permissions rp
           where rp.role = public.current_role_name()
             and rp.module = p_module
             and rp.action = p_action
             and rp.allowed
         );
$$;

create or replace function public.assert_permission(p_module text, p_action text)
returns void
language plpgsql
as $$
begin
  if not public.has_permission(p_module, p_action) then
    raise exception 'Permission denied: % / %', p_module, p_action using errcode = '42501';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Chart of accounts
-- ---------------------------------------------------------------------------
create table if not exists public.accounts (
  id               uuid primary key default gen_random_uuid(),
  code             text not null unique,
  name             text not null,
  kind             text not null check (kind in ('asset', 'liability', 'equity', 'income', 'expense')),
  normal_balance   text not null default 'debit' check (normal_balance in ('debit', 'credit')),
  module           text,
  owner_member_id  uuid references public.members (id) on delete restrict,
  wallet_bucket    text check (wallet_bucket in ('available', 'pending', 'locked')),
  is_system        boolean not null default false,
  is_active        boolean not null default true,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create unique index if not exists accounts_member_bucket_key
  on public.accounts (owner_member_id, wallet_bucket)
  where owner_member_id is not null;

insert into public.accounts (code, name, kind, normal_balance, module, is_system) values
  ('SYS-BANK',       'Bank / cash custody',        'asset',       'debit',  null,        true),
  ('SYS-SUSPENSE',   'Suspense / external clearing','asset',      'debit',  null,        true),
  ('SYS-EXPENSE',    'Operating expenses',         'expense',     'debit',  'expenses',  true),
  ('SYS-FEE-INCOME', 'Fee income',                 'income',      'credit', 'system',    true),
  ('FUND-CHIT',      'Chit fund pool',             'equity',      'credit', 'chit',      true),
  ('FUND-EMERGENCY', 'Emergency fund pool',        'equity',      'credit', 'emergency', true),
  ('FUND-ZYTHUNA',   'Zythuna fund pool',          'equity',      'credit', 'zythuna',   true)
on conflict (code) do nothing;

-- ---------------------------------------------------------------------------
-- Immutable double-entry ledger
-- ---------------------------------------------------------------------------
create table if not exists public.ledger_transactions (
  id            uuid primary key default gen_random_uuid(),
  reference     text not null unique,
  occurred_at   timestamptz not null default now(),
  description   text,
  reversal_of   uuid references public.ledger_transactions (id),
  created_by    uuid,
  created_at    timestamptz not null default now()
);

create table if not exists public.ledger_entries (
  id             uuid primary key default gen_random_uuid(),
  transaction_id uuid not null references public.ledger_transactions (id) on delete restrict,
  account_id     uuid not null references public.accounts (id) on delete restrict,
  debit_paise    bigint not null default 0 check (debit_paise >= 0),
  credit_paise   bigint not null default 0 check (credit_paise >= 0),
  memo           text,
  created_at     timestamptz not null default now(),
  constraint ledger_entries_one_side
    check ((debit_paise > 0) <> (credit_paise > 0))
);

create index if not exists ledger_entries_account_idx
  on public.ledger_entries (account_id);
create index if not exists ledger_entries_transaction_idx
  on public.ledger_entries (transaction_id);

-- Ledger rows are append-only. Corrections are reversals, never updates.
create or replace function public.deny_ledger_mutation()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Ledger rows are immutable. Post a reversal instead.'
    using errcode = '42501';
end;
$$;

drop trigger if exists ledger_entries_immutable on public.ledger_entries;
create trigger ledger_entries_immutable
  before update or delete on public.ledger_entries
  for each row execute function public.deny_ledger_mutation();

drop trigger if exists ledger_transactions_immutable on public.ledger_transactions;
create trigger ledger_transactions_immutable
  before update or delete on public.ledger_transactions
  for each row execute function public.deny_ledger_mutation();

-- ---------------------------------------------------------------------------
-- Audit trail
-- ---------------------------------------------------------------------------
create table if not exists public.audit_logs (
  id          uuid primary key default gen_random_uuid(),
  actor_id    uuid,
  action      text not null,
  entity_type text,
  entity_id   uuid,
  before      jsonb,
  after       jsonb,
  created_at  timestamptz not null default now()
);

create index if not exists audit_logs_entity_idx
  on public.audit_logs (entity_type, entity_id, created_at desc);

create or replace function public.write_audit(
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_before jsonb default null,
  p_after jsonb default null
)
returns void
language sql security definer set search_path = public, pg_temp
as $$
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, before, after)
  values (auth.uid(), p_action, p_entity_type, p_entity_id, p_before, p_after);
$$;

-- ---------------------------------------------------------------------------
-- Balance helpers
-- ---------------------------------------------------------------------------
create or replace function public.account_balance(p_account_id uuid)
returns bigint
language sql stable security definer set search_path = public, pg_temp
as $$
  select case a.normal_balance
           when 'debit'  then coalesce(sum(e.debit_paise) - sum(e.credit_paise), 0)
           else               coalesce(sum(e.credit_paise) - sum(e.debit_paise), 0)
         end
  from public.accounts a
  left join public.ledger_entries e on e.account_id = a.id
  where a.id = p_account_id
  group by a.normal_balance;
$$;

-- Every transaction must balance to zero.
create or replace function public.assert_balanced(p_transaction_id uuid)
returns void
language plpgsql
as $$
declare
  v_delta bigint;
begin
  select coalesce(sum(debit_paise), 0) - coalesce(sum(credit_paise), 0)
    into v_delta
  from public.ledger_entries
  where transaction_id = p_transaction_id;

  if v_delta <> 0 then
    raise exception 'Unbalanced ledger transaction %: delta % paise', p_transaction_id, v_delta;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Reference generator: ZF-YYYYMMDD-000001 (Asia/Kolkata, race-safe)
-- ---------------------------------------------------------------------------
create or replace function public.next_reference(p_prefix text default 'ZF')
returns text
language plpgsql
security definer set search_path = public, pg_temp
as $$
declare
  v_day  text := to_char(timezone('Asia/Kolkata', now()), 'YYYYMMDD');
  v_next integer;
begin
  perform pg_advisory_xact_lock(hashtext('ref:' || p_prefix || v_day));

  select count(*) + 1
    into v_next
  from public.ledger_transactions
  where reference like p_prefix || '-' || v_day || '-%';

  return p_prefix || '-' || v_day || '-' || lpad(v_next::text, 6, '0');
end;
$$;

-- ---------------------------------------------------------------------------
-- Post legs helper (used by every money function)
-- ---------------------------------------------------------------------------
create or replace function public.post_leg(
  p_transaction_id uuid,
  p_account_id uuid,
  p_amount_paise bigint,
  p_side text,
  p_memo text default null
)
returns void
language plpgsql
security definer set search_path = public, pg_temp
as $$
begin
  if p_amount_paise is null or p_amount_paise <= 0 then
    raise exception 'Ledger leg amount must be positive (got %)', p_amount_paise;
  end if;

  insert into public.ledger_entries (transaction_id, account_id, debit_paise, credit_paise, memo)
  values (
    p_transaction_id,
    p_account_id,
    case when p_side = 'debit'  then p_amount_paise else 0 end,
    case when p_side = 'credit' then p_amount_paise else 0 end,
    p_memo
  );
end;
$$;

-- =============================================================================
-- 0002 — CATEGORIES, ROUTING, PAYMENT METHODS, TRANSACTION META
-- =============================================================================

create table if not exists public.transaction_categories (
  id                uuid primary key default gen_random_uuid(),
  code              text not null unique,
  name              text not null,
  direction         text not null check (direction in ('in', 'out', 'internal')),
  module            text not null check (module in ('wallet', 'chit', 'emergency', 'zythuna', 'expenses', 'system')),
  requires_approval boolean not null default true,
  is_active         boolean not null default true,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

create table if not exists public.category_routing (
  id                  uuid primary key default gen_random_uuid(),
  category_id         uuid not null unique
                      references public.transaction_categories (id) on delete restrict,
  -- Legs posted at intake (money visible as Pending). Null kind = nothing posted yet.
  intake_debit_kind   text,
  intake_credit_kind  text,
  -- Legs posted on approval / auto-post.
  final_debit_kind    text,
  final_credit_kind   text,
  target_fund_module  text,
  auto_post           boolean not null default false,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  constraint category_routing_pair
    check ((intake_debit_kind is null) = (intake_credit_kind is null)
       and (final_debit_kind  is null) = (final_credit_kind  is null))
);

-- Allowed account kinds a category may route to.
create or replace function public.assert_account_kind(p_kind text)
returns void
language plpgsql
as $$
begin
  if p_kind is not null and p_kind not in (
       'member_available', 'member_pending', 'member_locked',
       'fund_chit', 'fund_emergency', 'fund_zythuna',
       'expense', 'fee_income', 'bank', 'suspense'
     ) then
    raise exception 'Unknown routing account kind: %', p_kind using errcode = '22023';
  end if;
end;
$$;

create table if not exists public.payment_methods (
  code       text primary key,
  name       text not null,
  is_active  boolean not null default true,
  sort_order integer not null default 0
);

insert into public.payment_methods (code, name, sort_order) values
  ('upi',    'UPI',          10),
  ('bank',   'Bank transfer', 20),
  ('cash',   'Cash',         30),
  ('wallet', 'Wallet',       40),
  ('cheque', 'Cheque',       50)
on conflict (code) do nothing;

-- Metadata for every ledger transaction. The ledger itself stays untouched.
create table if not exists public.transaction_meta (
  transaction_id  uuid primary key
                  references public.ledger_transactions (id) on delete restrict,
  category_id     uuid not null references public.transaction_categories (id),
  module          text not null,
  member_id       uuid references public.members (id),
  amount_paise    bigint not null check (amount_paise > 0),
  direction       text not null check (direction in ('in', 'out', 'internal')),
  method          text references public.payment_methods (code),
  external_ref    text,
  status          text not null default 'pending'
                  check (status in ('pending', 'completed', 'rejected', 'reversed', 'failed')),
  note            text,
  tags            text[] not null default '{}',
  linked_type     text,
  linked_id       uuid,
  idempotency_key uuid unique,
  requested_by    uuid,
  decided_by      uuid,
  decided_at      timestamptz,
  rejection_reason text,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create index if not exists transaction_meta_status_idx
  on public.transaction_meta (status, created_at desc);
create index if not exists transaction_meta_member_idx
  on public.transaction_meta (member_id, created_at desc);
create index if not exists transaction_meta_category_idx
  on public.transaction_meta (category_id, created_at desc);
create index if not exists transaction_meta_module_idx
  on public.transaction_meta (module, created_at desc);

-- Duplicate UTR control (PRD Q5). Default: block. Flip to a warning by
-- dropping this index if the club wants the softer behaviour.
create unique index if not exists transaction_meta_external_ref_key
  on public.transaction_meta (method, external_ref)
  where external_ref is not null;

drop trigger if exists transaction_categories_touch on public.transaction_categories;
create trigger transaction_categories_touch
  before update on public.transaction_categories
  for each row execute function public.set_updated_at();

drop trigger if exists category_routing_touch on public.category_routing;
create trigger category_routing_touch
  before update on public.category_routing
  for each row execute function public.set_updated_at();

drop trigger if exists transaction_meta_touch on public.transaction_meta;
create trigger transaction_meta_touch
  before update on public.transaction_meta
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Seed the 15 categories and their routing (PRD 3.1)
-- ---------------------------------------------------------------------------
insert into public.transaction_categories (code, name, direction, module, requires_approval) values
  ('WALLET_TOPUP',           'Wallet top-up',              'in',       'wallet',    true),
  ('WALLET_WITHDRAWAL',      'Wallet withdrawal',          'out',      'wallet',    true),
  ('CHIT_INSTALLMENT',       'Chit installment',           'in',       'chit',      true),
  ('CHIT_PRIZE_PAYOUT',      'Chit prize payout',          'out',      'chit',      true),
  ('CHIT_DIVIDEND',          'Chit dividend',              'internal', 'chit',      false),
  ('EMERGENCY_CONTRIBUTION', 'Emergency contribution',     'in',       'emergency', true),
  ('EMERGENCY_DISBURSEMENT', 'Emergency disbursement',     'out',      'emergency', true),
  ('EMERGENCY_REPAYMENT',    'Emergency repayment',        'in',       'emergency', true),
  ('ZYTHUNA_CONTRIBUTION',   'Zythuna contribution',       'in',       'zythuna',   true),
  ('ZYTHUNA_PAYOUT',         'Zythuna distribution',       'out',      'zythuna',   true),
  ('EXPENSE_PAYMENT',        'Expense payment',            'out',      'expenses',  true),
  ('EXPENSE_REIMBURSEMENT',  'Expense reimbursement',      'out',      'expenses',  true),
  ('FEE_INCOME',             'Fee income',                 'in',       'system',    false),
  ('ADJUSTMENT',             'Manual adjustment',          'internal', 'system',    true),
  ('REVERSAL',               'Reversal',                   'internal', 'system',    true)
on conflict (code) do nothing;

with routing (code, intake_debit, intake_credit, final_debit, final_credit, fund, auto) as (
  values
    ('WALLET_TOPUP',           'suspense',         'member_pending',  'member_pending', 'member_available', null,        false),
    ('WALLET_WITHDRAWAL',      'member_available', 'member_locked',   'member_locked',  'bank',             null,        false),
    ('CHIT_INSTALLMENT',       'suspense',         'member_pending',  'member_pending', 'fund_chit',        'chit',      false),
    ('CHIT_PRIZE_PAYOUT',      null,               null,              'fund_chit',      'member_available', 'chit',      false),
    ('CHIT_DIVIDEND',          null,               null,              'fund_chit',      'member_available', 'chit',      true),
    ('EMERGENCY_CONTRIBUTION', 'suspense',         'member_pending',  'member_pending', 'fund_emergency',   'emergency', false),
    ('EMERGENCY_DISBURSEMENT', null,               null,              'fund_emergency', 'member_available', 'emergency', false),
    ('EMERGENCY_REPAYMENT',    'member_available', 'member_locked',   'member_locked',  'fund_emergency',   'emergency', false),
    ('ZYTHUNA_CONTRIBUTION',   'suspense',         'member_pending',  'member_pending', 'fund_zythuna',     'zythuna',   false),
    ('ZYTHUNA_PAYOUT',         null,               null,              'fund_zythuna',   'member_available', 'zythuna',   false),
    ('EXPENSE_PAYMENT',        null,               null,              'expense',        'bank',             'expenses',  false),
    ('EXPENSE_REIMBURSEMENT',  null,               null,              'expense',        'member_available', 'expenses',  false),
    ('FEE_INCOME',             null,               null,              'bank',           'fee_income',       'system',    true),
    ('ADJUSTMENT',             null,               null,              null,             null,               'system',    false),
    ('REVERSAL',               null,               null,              null,             null,               'system',    true)
)
insert into public.category_routing (
  category_id, intake_debit_kind, intake_credit_kind,
  final_debit_kind, final_credit_kind, target_fund_module, auto_post
)
select c.id, r.intake_debit, r.intake_credit, r.final_debit, r.final_credit, r.fund, r.auto
from routing r
join public.transaction_categories c on c.code = r.code
on conflict (category_id) do nothing;

-- =============================================================================
-- 0003 — REQUESTS, APPROVALS (FOUR-EYES), ATTACHMENTS
-- =============================================================================

create table if not exists public.attachments (
  id           uuid primary key default gen_random_uuid(),
  entity_type  text not null,
  entity_id    uuid,
  storage_path text not null,
  file_name    text not null,
  mime_type    text not null check (mime_type in ('image/jpeg', 'image/png', 'application/pdf')),
  size_bytes   bigint not null check (size_bytes > 0 and size_bytes <= 5242880),
  uploaded_by  uuid,
  created_at   timestamptz not null default now()
);

create index if not exists attachments_entity_idx
  on public.attachments (entity_type, entity_id);

create table if not exists public.payment_requests (
  id               uuid primary key default gen_random_uuid(),
  transaction_id   uuid not null unique references public.ledger_transactions (id),
  category_id      uuid not null references public.transaction_categories (id),
  member_id        uuid references public.members (id),
  amount_paise     bigint not null check (amount_paise > 0),
  method           text references public.payment_methods (code),
  external_ref     text,
  note             text,
  status           text not null default 'pending'
                   check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  domain_type      text,
  domain_id        uuid,
  requested_by     uuid,
  decided_by       uuid,
  decided_at       timestamptz,
  decision_reason  text,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create table if not exists public.withdrawal_requests (
  id             uuid primary key default gen_random_uuid(),
  transaction_id uuid not null unique references public.ledger_transactions (id),
  member_id      uuid not null references public.members (id),
  amount_paise   bigint not null check (amount_paise > 0),
  bank_account_id uuid,
  status         text not null default 'pending'
                 check (status in ('pending', 'approved', 'paid', 'rejected', 'cancelled')),
  requested_by   uuid,
  decided_by     uuid,
  decided_at     timestamptz,
  decision_reason text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

create table if not exists public.approvals (
  id                 uuid primary key default gen_random_uuid(),
  entity_type        text not null check (entity_type in (
                       'transaction', 'payment_request', 'withdrawal', 'emergency_request',
                       'expense', 'adjustment', 'chit_payout', 'zf_distribution')),
  entity_id          uuid not null,
  status             text not null default 'pending'
                     check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by       uuid,
  required_approvals integer not null default 1 check (required_approvals >= 1),
  reason             text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

create index if not exists approvals_entity_idx
  on public.approvals (entity_type, entity_id);
create index if not exists approvals_status_idx
  on public.approvals (status, created_at desc);

create table if not exists public.approval_steps (
  id             uuid primary key default gen_random_uuid(),
  approval_id    uuid not null references public.approvals (id) on delete cascade,
  approver_id    uuid not null,
  decision       text not null check (decision in ('approved', 'rejected', 'info_requested')),
  note           text,
  decided_at     timestamptz not null default now(),
  unique (approval_id, approver_id)
);

-- PRD Q4: amount above which two distinct approvers are required.
create table if not exists public.platform_settings (
  key         text primary key,
  value       text not null,
  description text,
  updated_at  timestamptz not null default now()
);

insert into public.platform_settings (key, value, description) values
  ('four_eyes_threshold_paise', '2500000', 'Amount above which two approvers are required (₹25,000)'),
  ('void_window_days',          '0',       '0 = posted transactions can be voided at any time'),
  ('late_fee_paise',            '50000',   'Chit late fee (₹500)'),
  ('chit_commission_bp',        '500',     'Chit commission in basis points (5%)'),
  ('emergency_liquidity_floor_bp', '2000', 'Minimum pool liquidity after a disbursement (20%)'),
  ('emergency_max_multiplier_bp',  '30000','Max loan = 3x contributions (300%)'),
  ('emergency_min_months',      '6',       'Minimum contribution months before eligibility'),
  ('emergency_interest_bp',     '0',       'Default interest, basis points'),
  ('duplicate_utr',             'block',   'block | warn')
on conflict (key) do nothing;

create or replace function public.setting(p_key text, p_default text default null)
returns text
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce((select value from public.platform_settings where key = p_key), p_default);
$$;

create or replace function public.required_approvals_for(p_amount_paise bigint)
returns integer
language sql stable security definer set search_path = public, pg_temp
as $$
  select case
           when p_amount_paise > coalesce(public.setting('four_eyes_threshold_paise', '0')::bigint, 0) then 2
           else 1
         end;
$$;

drop trigger if exists payment_requests_touch on public.payment_requests;
create trigger payment_requests_touch
  before update on public.payment_requests
  for each row execute function public.set_updated_at();

drop trigger if exists withdrawal_requests_touch on public.withdrawal_requests;
create trigger withdrawal_requests_touch
  before update on public.withdrawal_requests
  for each row execute function public.set_updated_at();

drop trigger if exists approvals_touch on public.approvals;
create trigger approvals_touch
  before update on public.approvals
  for each row execute function public.set_updated_at();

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

-- =============================================================================
-- 0012 - API GRANTS AND RLS (see supabase-sql/07_api_grants_rls.sql)
-- Fixes 403 permission denied for table ... and closes anonymous access.
-- =============================================================================

-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 7 OF 7
-- Run after 06_enable_realtime.sql has succeeded. This block is idempotent.
--
-- Fixes PostgREST 403 responses such as:
--   GET /rest/v1/chit_groups -> 42501 permission denied for table chit_groups
-- A missing GRANT is not the same as RLS: RLS filters rows, GRANTs open the API.
-- After this block every signed-in user can reach the tables, and RLS decides
-- which rows they see. Anonymous visitors get no table or function access.

-- ---------------------------------------------------------------------------
-- 1. Signed-in users may reach the API objects. RLS filters the rows.
-- ---------------------------------------------------------------------------
grant usage on schema public to authenticated;

grant select on all tables in schema public to authenticated;

-- Future objects created by the same owner inherit read access.
alter default privileges in schema public grant select on tables to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Writes stay closed. Money is only written by SECURITY DEFINER functions.
-- ---------------------------------------------------------------------------
revoke insert, update, delete, truncate on all tables in schema public from authenticated;

-- The only client-writable rows: personal saved views, own notification state,
-- and attachment metadata (the file itself goes to Storage under a policy).
grant insert, update, delete on public.saved_views to authenticated;
grant insert, update on public.notifications to authenticated;
grant insert on public.attachments to authenticated;

-- ---------------------------------------------------------------------------
-- 3. RPC access. Functions are SECURITY DEFINER and check has_permission().
-- ---------------------------------------------------------------------------
revoke execute on all functions in schema public from public;
revoke execute on all functions in schema public from anon;
grant execute on all functions in schema public to authenticated;
grant execute on all functions in schema public to service_role;

-- Anonymous visitors keep schema usage (PostgREST needs it) but no data access.
revoke all on all tables in schema public from anon;
grant select on all tables in schema public to service_role;

-- ---------------------------------------------------------------------------
-- 4. The wallet view must honour RLS. Without security_invoker it would run as
--    its owner and every signed-in user could read every wallet balance.
-- ---------------------------------------------------------------------------
alter view public.wallet_accounts set (security_invoker = true);

-- ---------------------------------------------------------------------------
-- 5. Chit rows for members: a member sees only groups they belong to.
--    Staff keep their broader staff_read policies from block 5.
-- ---------------------------------------------------------------------------
drop policy if exists member_read_chit_groups on public.chit_groups;
create policy member_read_chit_groups on public.chit_groups
  for select to authenticated
  using (
    exists (
      select 1 from public.chit_members m
      where m.group_id = chit_groups.id
        and m.member_id = public.current_member_id()
    )
  );

drop policy if exists member_read_chit_cycles on public.chit_cycles;
create policy member_read_chit_cycles on public.chit_cycles
  for select to authenticated
  using (
    exists (
      select 1 from public.chit_members m
      where m.group_id = chit_cycles.group_id
        and m.member_id = public.current_member_id()
    )
  );

drop policy if exists member_read_chit_bids on public.chit_bids;
create policy member_read_chit_bids on public.chit_bids
  for select to authenticated
  using (
    exists (
      select 1
      from public.chit_cycles c
      join public.chit_members m on m.group_id = c.group_id
      where c.id = chit_bids.cycle_id
        and m.member_id = public.current_member_id()
    )
  );

-- Ask PostgREST to reload its schema cache so the new grants apply immediately.
notify pgrst, 'reload schema';

-- ---------------------------------------------------------------------------
-- VERIFICATION - run after the block completes
-- ---------------------------------------------------------------------------
-- 1) Effective API privileges (expect authenticated rows, no anon rows):
-- select grantee, privilege_type
-- from information_schema.role_table_grants
-- where table_schema = 'public' and table_name = 'chit_groups'
-- order by grantee, privilege_type;
--
-- 2) Signed in as a Super Admin, these must return 200 (not 403):
-- select * from public.chit_groups limit 1;
-- select * from public.wallet_accounts limit 1;
-- select public.kpi_approvals();
--
-- 3) RLS sanity: signed in as a member, chit_groups must return only their groups:
-- select id, name from public.chit_groups;

-- =============================================================================
-- 0013 - ACCESS HARDENING (see supabase-sql/08_access_hardening.sql)
-- Replaces blanket grants with per-table / per-function allow-lists, makes new
-- objects default-deny, and adds the missing permission checks. Run last.
-- =============================================================================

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


-- =============================================================================
--  END OF MONEY PAGES  -  SUPER ADMIN > ADMINS (install block 09)
--  The block below is kept identical to docs/db/supabase-sql/09_admins_dynamic.sql.
-- =============================================================================

-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 9 OF 9
-- Dynamic Super Admin > Admins page. Run after 08_access_hardening.sql.
-- This block is idempotent, but re-run 08 after it if you ever re-run 08.
--
-- RECONCILIATION WITH THE INSTALLED SCHEMA (read this before changing anything)
--
-- The Admins PRD proposes a separate `user_roles` table and a permission catalog
-- of `members.view` / `funds.manage` style names. The installed schema already
-- has one source of truth for roles: `public.profiles.role`, read by
-- `current_role_name()` and by every RLS policy in blocks 4, 5 and 7. Creating a
-- second role table would mean rewriting all of those policies and would leave
-- two places that can disagree.
--
-- This block therefore keeps `profiles.role` as the only role store and adds the
-- three things that were genuinely missing:
--   1. profile lifecycle columns (email, status, avatar, suspended_*)
--   2. per-admin module permissions (`admin_permissions`) that are authoritative
--      for role `admin`, so the checkboxes in the UI really decide access
--   3. an invitation flow with a 7-day expiry and one pending invite per email
--
-- Deviations from the PRD are deliberate and listed in docs/admins-page.md.

-- =============================================================================
-- 1. PROFILE LIFECYCLE
-- =============================================================================
alter table public.profiles add column if not exists email          text;
alter table public.profiles add column if not exists phone          text;
alter table public.profiles add column if not exists avatar_url     text;
alter table public.profiles add column if not exists status         text not null default 'active';
alter table public.profiles add column if not exists invited_at     timestamptz;
alter table public.profiles add column if not exists suspended_at   timestamptz;
alter table public.profiles add column if not exists suspended_reason text;
alter table public.profiles add column if not exists last_seen_at   timestamptz;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'profiles_status_check' and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_status_check
      check (status in ('invited', 'active', 'suspended'));
  end if;
end;
$$;

-- Existing staff rows predate the column; copy the address from Auth once.
update public.profiles p
   set email = u.email
  from auth.users u
 where u.id = p.id
   and p.email is null;

create index if not exists profiles_role_status_idx
  on public.profiles (role, status);

-- =============================================================================
-- 2. PERMISSION CATALOG
--    One controlled list. `admin_permissions` and `role_permissions` are
--    constrained by it, so the UI, the policies and the database cannot drift.
-- =============================================================================
create table if not exists public.permission_catalog (
  module     text not null,
  action     text not null
             check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export', 'reverse')),
  label      text not null,
  sort_order integer not null default 0,
  primary key (module, action)
);

insert into public.permission_catalog (module, action, label, sort_order) values
  ('transactions', 'view',    'View transactions',        10),
  ('transactions', 'create',  'Record transactions',      11),
  ('transactions', 'approve', 'Approve transactions',     12),
  ('transactions', 'export',  'Export transactions',      13),
  ('transactions', 'reverse', 'Void or reclassify',       14),
  ('wallets',      'view',    'View wallets',             20),
  ('wallets',      'create',  'Top up wallets',           21),
  ('wallets',      'approve', 'Approve wallet actions',   22),
  ('approvals',    'view',    'View approval queue',      30),
  ('approvals',    'approve', 'Approve requests',         31),
  ('chit',         'view',    'View chit fund',           40),
  ('chit',         'create',  'Manage chit cycles',       41),
  ('chit',         'approve', 'Approve chit payouts',     42),
  ('emergency',    'view',    'View emergency fund',      50),
  ('emergency',    'create',  'Submit emergency requests',51),
  ('emergency',    'approve', 'Approve emergency loans',  52),
  ('zythuna',      'view',    'View Zythuna fund',        60),
  ('zythuna',      'create',  'Record contributions',     61),
  ('expenses',     'view',    'View expenses',            70),
  ('expenses',     'create',  'Submit expenses',          71),
  ('expenses',     'approve', 'Approve expenses',         72),
  ('members',      'view',    'View members',             80),
  ('members',      'edit',    'Edit members',             81),
  ('reports',      'view',    'View reports',             90),
  ('reports',      'export',  'Export reports',           91),
  ('audit',        'view',    'View audit log',          100),
  ('admins',       'view',    'View admins',             110),
  ('admins',       'edit',    'Manage admins',           111),
  ('roles',        'view',    'View roles',              120),
  ('settings',     'view',    'View settings',           130),
  ('settings',     'edit',    'Edit settings',           131),
  ('notifications','view',    'View notifications',      140)
on conflict (module, action) do nothing;

-- Keep role_permissions honest: a typo in a module or action is now impossible.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'role_permissions_catalog_fk'
      and conrelid = 'public.role_permissions'::regclass
  ) then
    -- Drop rows that are not in the catalog first, otherwise the FK cannot be added.
    delete from public.role_permissions rp
     where not exists (
       select 1 from public.permission_catalog c
       where c.module = rp.module and c.action = rp.action
     );
    alter table public.role_permissions
      add constraint role_permissions_catalog_fk
      foreign key (module, action) references public.permission_catalog (module, action);
  end if;
end;
$$;

-- =============================================================================
-- 3. PER-ADMIN PERMISSIONS
--    Authoritative for role `admin` (see has_permission below). Super Admin
--    permissions are implicit and are not stored here.
-- =============================================================================
create table if not exists public.admin_permissions (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  module     text not null,
  action     text not null,
  granted_by uuid references public.profiles (id),
  granted_at timestamptz not null default now(),
  primary key (user_id, module, action),
  foreign key (module, action) references public.permission_catalog (module, action)
);

create index if not exists admin_permissions_user_idx
  on public.admin_permissions (user_id);

-- Existing admins keep the access they had: seed each one from the admin
-- template, because from now on `has_permission()` answers role `admin` from
-- this table only. Without this backfill every current admin would lose access.
insert into public.admin_permissions (user_id, module, action)
select p.id, rp.module, rp.action
  from public.profiles p
  join public.role_permissions rp
    on rp.role = 'admin' and rp.allowed
 where p.role = 'admin'
on conflict (user_id, module, action) do nothing;

-- =============================================================================
-- 4. INVITATIONS
-- =============================================================================
create table if not exists public.admin_invitations (
  id          uuid primary key default gen_random_uuid(),
  email       text not null,
  full_name   text,
  permissions text[] not null default '{}',
  token       uuid not null default gen_random_uuid(),
  status      text not null default 'pending'
              check (status in ('pending', 'accepted', 'revoked', 'expired')),
  invited_by  uuid references public.profiles (id),
  expires_at  timestamptz not null default now() + interval '7 days',
  accepted_by uuid references public.profiles (id),
  accepted_at timestamptz,
  created_at  timestamptz not null default now()
);

-- Only one pending invitation per email address (case-insensitive).
create unique index if not exists admin_invitations_pending_email_key
  on public.admin_invitations (lower(email))
  where status = 'pending';

create index if not exists admin_invitations_status_idx
  on public.admin_invitations (status, expires_at);

-- =============================================================================
-- 5. THE ROLE AND PERMISSION READERS
--    A suspended profile is treated as a plain member immediately, so every
--    existing RLS policy stops granting staff visibility on the next request.
-- =============================================================================
create or replace function public.current_role_name()
returns text
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce(
           (select case when p.status = 'active' then p.role else 'member' end
              from public.profiles p
             where p.id = auth.uid()),
           'member'
         );
$$;

create or replace function public.has_permission(p_module text, p_action text)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select case public.current_role_name()
           when 'super_admin' then true
           when 'admin' then exists (
             select 1 from public.admin_permissions ap
              where ap.user_id = auth.uid()
                and ap.module = p_module
                and ap.action = p_action
           )
           else exists (
             select 1 from public.role_permissions rp
              where rp.role = public.current_role_name()
                and rp.module = p_module
                and rp.action = p_action
                and rp.allowed
           )
         end;
$$;

create or replace function public.assert_super_admin()
returns void
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  if public.current_role_name() <> 'super_admin' then
    raise exception 'Only a Super Admin can manage admins' using errcode = '42501';
  end if;
end;
$$;

create or replace function public.assert_permission_keys(p_keys text[])
returns void
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_bad text;
begin
  select string_agg(t.k, ', ') into v_bad
    from unnest(coalesce(p_keys, '{}'::text[])) as t(k)
   where not exists (
     select 1 from public.permission_catalog c
      where c.module || '.' || c.action = t.k
   );

  if v_bad is not null then
    raise exception 'Unknown permission: %', v_bad using errcode = '22023';
  end if;
end;
$$;

-- Default permission set for a new admin, taken from the seeded admin template.
create or replace function public.admin_default_permissions()
returns text[]
language sql stable security definer set search_path = public, pg_temp
as $$
  select coalesce(
           array_agg(rp.module || '.' || rp.action order by rp.module, rp.action),
           '{}'::text[]
         )
    from public.role_permissions rp
   where rp.role = 'admin' and rp.allowed;
$$;

-- =============================================================================
-- 6. LAST SUPER ADMIN PROTECTION
-- =============================================================================
create or replace function public.protect_last_super_admin()
returns trigger
language plpgsql
as $$
begin
  if tg_op = 'DELETE' and old.role = 'super_admin' then
    if (select count(*) from public.profiles where role = 'super_admin' and id <> old.id) = 0 then
      raise exception 'The last Super Admin cannot be removed' using errcode = '23514';
    end if;
  elsif tg_op = 'UPDATE' and old.role = 'super_admin' and new.role <> 'super_admin' then
    if (select count(*) from public.profiles where role = 'super_admin' and id <> old.id) = 0 then
      raise exception 'The last Super Admin cannot be demoted' using errcode = '23514';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

drop trigger if exists protect_last_super_admin on public.profiles;
create trigger protect_last_super_admin
  before update of role or delete on public.profiles
  for each row execute function public.protect_last_super_admin();

-- =============================================================================
-- 7. READ RPCs
-- =============================================================================
create or replace function public.admin_list(
  p_search text default null,
  p_status text default null,
  p_limit integer default 25,
  p_offset integer default 0
)
returns table (
  user_id uuid,
  full_name text,
  email text,
  role text,
  status text,
  permissions text[],
  last_sign_in_at timestamptz,
  created_at timestamptz,
  total_count bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_super_admin();

  return query
  select p.id,
         p.full_name,
         p.email,
         p.role,
         p.status,
         coalesce((
           select array_agg(ap.module || '.' || ap.action order by ap.module, ap.action)
             from public.admin_permissions ap
            where ap.user_id = p.id
         ), '{}'::text[]) as permissions,
         u.last_sign_in_at,
         p.created_at,
         count(*) over () as total_count
    from public.profiles p
    left join auth.users u on u.id = p.id
   where p.role <> 'member'
     and (p_status is null or p.status = p_status)
     and (
       p_search is null
       or p_search = ''
       or p.full_name ilike '%' || p_search || '%'
       or p.email ilike '%' || p_search || '%'
     )
   order by (p.role = 'super_admin') desc, p.created_at asc
   limit greatest(1, least(coalesce(p_limit, 25), 100))
   offset greatest(coalesce(p_offset, 0), 0);
end;
$$;

create or replace function public.admin_stats()
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_out jsonb;
begin
  perform public.assert_super_admin();

  select jsonb_build_object(
           'total_admins',     count(*) filter (where role in ('admin', 'reviewer')),
           'active_admins',    count(*) filter (where role in ('admin', 'reviewer') and status = 'active'),
           'suspended_admins', count(*) filter (where role in ('admin', 'reviewer') and status = 'suspended'),
           'super_admins',     count(*) filter (where role = 'super_admin'),
           'pending_invites',  (select count(*) from public.admin_invitations
                                 where status = 'pending' and expires_at > now())
         )
    into v_out
    from public.profiles;

  return v_out;
end;
$$;

create or replace function public.admin_pending_invitations()
returns table (
  id uuid,
  email text,
  full_name text,
  permissions text[],
  status text,
  expires_at timestamptz,
  created_at timestamptz,
  invited_by_name text,
  is_expired boolean
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_super_admin();

  return query
  select i.id, i.email, i.full_name, i.permissions, i.status, i.expires_at,
         i.created_at, p.full_name, (i.expires_at <= now())
    from public.admin_invitations i
    left join public.profiles p on p.id = i.invited_by
   where i.status = 'pending'
   order by i.created_at desc;
end;
$$;

create or replace function public.admin_permission_catalog()
returns table (module text, action text, label text, sort_order integer)
language sql stable security definer set search_path = public, pg_temp
as $$
  select c.module, c.action, c.label, c.sort_order
    from public.permission_catalog c
   order by c.sort_order, c.action;
$$;

create or replace function public.admin_recent_activity(p_limit integer default 20)
returns table (
  id uuid,
  action text,
  entity_type text,
  entity_id uuid,
  actor_name text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_super_admin();

  return query
  select a.id, a.action, a.entity_type, a.entity_id, p.full_name, a.created_at
    from public.audit_logs a
    left join public.profiles p on p.id = a.actor_id
   where a.entity_type in ('profile', 'admin_invitation', 'admin_permissions')
   order by a.created_at desc
   limit greatest(1, least(coalesce(p_limit, 20), 100));
end;
$$;

-- Candidate list for "promote a member to admin". Covers people who already
-- have a profile row and verified Auth users who have never signed in.
create or replace function public.admin_member_candidates(
  p_search text default null,
  p_limit integer default 20
)
returns table (
  user_id uuid,
  full_name text,
  email text,
  role text,
  status text,
  total_count bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_super_admin();

  return query
  select u.id,
         coalesce(p.full_name, u.raw_user_meta_data ->> 'full_name'),
         coalesce(p.email, u.email),
         coalesce(p.role, 'member'),
         coalesce(p.status, 'active'),
         count(*) over ()
    from auth.users u
    left join public.profiles p on p.id = u.id
   where coalesce(p.role, 'member') = 'member'
     and (
       p_search is null
       or p_search = ''
       or coalesce(p.full_name, '') ilike '%' || p_search || '%'
       or coalesce(p.email, u.email) ilike '%' || p_search || '%'
     )
   order by u.created_at desc
   limit greatest(1, least(coalesce(p_limit, 20), 50));
end;
$$;

-- =============================================================================
-- 8. WRITE RPCs
-- =============================================================================
create or replace function public.admin_invite(
  p_email text,
  p_full_name text default null,
  p_permissions text[] default null
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_permissions text[] := coalesce(p_permissions, public.admin_default_permissions());
  v_id uuid;
  v_token uuid;
  v_expires timestamptz;
begin
  perform public.assert_super_admin();

  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Enter a valid email address' using errcode = '22023';
  end if;

  perform public.assert_permission_keys(v_permissions);

  if exists (
    select 1 from public.profiles
     where lower(email) = v_email and role <> 'member'
  ) then
    raise exception 'A staff profile already exists for %', v_email using errcode = '23505';
  end if;

  select id into v_id
    from public.admin_invitations
   where lower(email) = v_email and status = 'pending';

  if v_id is not null then
    raise exception 'An invitation is already pending for %. Revoke or resend it instead.', v_email
      using errcode = '23505';
  end if;

  insert into public.admin_invitations (email, full_name, permissions, invited_by)
  values (v_email, nullif(trim(coalesce(p_full_name, '')), ''), v_permissions, auth.uid())
  returning id, token, expires_at into v_id, v_token, v_expires;

  perform public.write_audit(
    'admin.invite', 'admin_invitation', v_id, null,
    jsonb_build_object('email', v_email, 'permissions', to_jsonb(v_permissions))
  );

  return jsonb_build_object('invitation_id', v_id, 'token', v_token, 'expires_at', v_expires);
end;
$$;

create or replace function public.admin_revoke_invitation(p_id uuid, p_reason text default null)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_row public.admin_invitations;
begin
  perform public.assert_super_admin();

  select * into v_row from public.admin_invitations where id = p_id;
  if not found then raise exception 'Invitation not found' using errcode = 'P0002'; end if;
  if v_row.status <> 'pending' then
    raise exception 'Only a pending invitation can be revoked' using errcode = '23514';
  end if;

  update public.admin_invitations
     set status = 'revoked'
   where id = p_id;

  perform public.write_audit(
    'admin.revoke_invite', 'admin_invitation', p_id,
    jsonb_build_object('status', v_row.status),
    jsonb_build_object('status', 'revoked', 'reason', p_reason)
  );

  return true;
end;
$$;

create or replace function public.admin_resend_invitation(p_id uuid)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_row public.admin_invitations;
begin
  perform public.assert_super_admin();

  select * into v_row from public.admin_invitations where id = p_id;
  if not found then raise exception 'Invitation not found' using errcode = 'P0002'; end if;
  if v_row.status <> 'pending' then
    raise exception 'Only a pending invitation can be resent' using errcode = '23514';
  end if;

  update public.admin_invitations
     set token = gen_random_uuid(),
         expires_at = now() + interval '7 days'
   where id = p_id
  returning * into v_row;

  perform public.write_audit(
    'admin.resend_invite', 'admin_invitation', p_id, null,
    jsonb_build_object('expires_at', v_row.expires_at)
  );

  return jsonb_build_object('invitation_id', v_row.id, 'token', v_row.token, 'expires_at', v_row.expires_at);
end;
$$;

-- Called by the invited user after sign-in. Returns false when there is nothing
-- to accept, so the app can call it on every login without branching.
create or replace function public.accept_admin_invitation(p_token uuid default null)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_confirmed timestamptz;
  v_row public.admin_invitations;
  v_existing_role text;
  v_key text;
begin
  if v_uid is null then
    return false;
  end if;

  select lower(u.email), u.email_confirmed_at into v_email, v_confirmed
    from auth.users u where u.id = v_uid;

  if v_email is null then
    return false;
  end if;

  select * into v_row
    from public.admin_invitations
   where lower(email) = v_email
     and status = 'pending'
     and expires_at > now()
     and (p_token is null or token = p_token)
   order by created_at desc
   limit 1;

  if not found then
    return false;
  end if;

  if v_confirmed is null then
    raise exception 'Verify your email address before accepting the invitation'
      using errcode = '42501';
  end if;

  select role into v_existing_role from public.profiles where id = v_uid;

  -- Never demote an existing Super Admin because of a stale invitation.
  if v_existing_role is distinct from 'super_admin' then
    insert into public.profiles (id, full_name, email, role, status)
    values (v_uid, coalesce(v_row.full_name, split_part(v_email, '@', 1)), v_email, 'admin', 'active')
    on conflict (id) do update
      set role = 'admin',
          status = 'active',
          email = coalesce(profiles.email, excluded.email),
          full_name = coalesce(profiles.full_name, excluded.full_name);

    for v_key in select unnest(v_row.permissions) loop
      insert into public.admin_permissions (user_id, module, action, granted_by)
      values (v_uid, split_part(v_key, '.', 1), split_part(v_key, '.', 2), v_row.invited_by)
      on conflict (user_id, module, action) do nothing;
    end loop;
  end if;

  update public.admin_invitations
     set status = 'accepted',
         accepted_by = v_uid,
         accepted_at = now()
   where id = v_row.id;

  perform public.write_audit(
    'admin.accept_invite', 'admin_invitation', v_row.id,
    jsonb_build_object('status', 'pending'),
    jsonb_build_object('status', 'accepted', 'user_id', v_uid)
  );

  return true;
end;
$$;

create or replace function public.admin_grant(
  p_user_id uuid,
  p_permissions text[] default null,
  p_reason text default null
)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_permissions text[] := coalesce(p_permissions, public.admin_default_permissions());
  v_role text;
  v_before jsonb;
  v_key text;
begin
  perform public.assert_super_admin();
  perform public.assert_permission_keys(v_permissions);

  select role into v_role from public.profiles where id = p_user_id;
  if v_role = 'super_admin' then
    raise exception 'This user is already a Super Admin' using errcode = '23514';
  end if;
  if v_role is null and not exists (select 1 from auth.users where id = p_user_id) then
    raise exception 'User not found' using errcode = 'P0002';
  end if;

  select jsonb_build_object('role', role, 'status', status) into v_before
    from public.profiles where id = p_user_id;

  -- Promote in place, or create the profile row for a verified Auth user who has
  -- never signed in, so promotion works for both cases.
  insert into public.profiles (id, full_name, email, role, status)
  select u.id,
         coalesce(u.raw_user_meta_data ->> 'full_name', split_part(u.email, '@', 1)),
         u.email,
         'admin',
         'active'
    from auth.users u
   where u.id = p_user_id
  on conflict (id) do update
    set role = 'admin',
        status = 'active',
        suspended_at = null,
        suspended_reason = null;

  delete from public.admin_permissions where user_id = p_user_id;
  for v_key in select unnest(v_permissions) loop
    insert into public.admin_permissions (user_id, module, action, granted_by)
    values (p_user_id, split_part(v_key, '.', 1), split_part(v_key, '.', 2), auth.uid());
  end loop;

  perform public.write_audit(
    'admin.grant', 'profile', p_user_id, v_before,
    jsonb_build_object('role', 'admin', 'permissions', to_jsonb(v_permissions), 'reason', p_reason)
  );

  return true;
end;
$$;

create or replace function public.admin_set_permissions(
  p_user_id uuid,
  p_permissions text[],
  p_reason text default null
)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_role text;
  v_before text[];
  v_key text;
begin
  perform public.assert_super_admin();
  perform public.assert_permission_keys(p_permissions);

  select role into v_role from public.profiles where id = p_user_id;
  if not found then raise exception 'Profile not found' using errcode = 'P0002'; end if;
  if v_role = 'super_admin' then
    raise exception 'Super Admin permissions are implicit and cannot be edited'
      using errcode = '23514';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot change your own permissions' using errcode = '42501';
  end if;

  select coalesce(array_agg(module || '.' || action order by module, action), '{}')
    into v_before
    from public.admin_permissions where user_id = p_user_id;

  delete from public.admin_permissions where user_id = p_user_id;
  for v_key in select unnest(coalesce(p_permissions, '{}'::text[])) loop
    insert into public.admin_permissions (user_id, module, action, granted_by)
    values (p_user_id, split_part(v_key, '.', 1), split_part(v_key, '.', 2), auth.uid());
  end loop;

  perform public.write_audit(
    'admin.set_permissions', 'admin_permissions', p_user_id,
    jsonb_build_object('permissions', to_jsonb(v_before)),
    jsonb_build_object('permissions', to_jsonb(p_permissions), 'reason', p_reason)
  );

  return true;
end;
$$;

create or replace function public.admin_set_status(
  p_user_id uuid,
  p_status text,
  p_reason text default null
)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_role text;
  v_before text;
begin
  perform public.assert_super_admin();

  if p_status not in ('active', 'suspended') then
    raise exception 'Status must be active or suspended' using errcode = '22023';
  end if;
  if p_status = 'suspended' and coalesce(trim(p_reason), '') = '' then
    raise exception 'A reason is required to suspend an admin' using errcode = '22023';
  end if;

  select role, status into v_role, v_before from public.profiles where id = p_user_id;
  if not found then raise exception 'Profile not found' using errcode = 'P0002'; end if;
  if v_role = 'super_admin' then
    raise exception 'A Super Admin cannot be suspended or reactivated here'
      using errcode = '23514';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot change your own status' using errcode = '42501';
  end if;

  update public.profiles
     set status = p_status,
         suspended_at = case when p_status = 'suspended' then now() else null end,
         suspended_reason = case when p_status = 'suspended' then p_reason else null end
   where id = p_user_id;

  perform public.write_audit(
    'admin.set_status', 'profile', p_user_id,
    jsonb_build_object('status', v_before),
    jsonb_build_object('status', p_status, 'reason', p_reason)
  );

  return true;
end;
$$;

create or replace function public.admin_remove(p_user_id uuid, p_reason text default null)
returns boolean
language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_role text;
begin
  perform public.assert_super_admin();

  select role into v_role from public.profiles where id = p_user_id;
  if not found then raise exception 'Profile not found' using errcode = 'P0002'; end if;
  if v_role = 'super_admin' then
    raise exception 'A Super Admin cannot be removed here' using errcode = '23514';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot remove your own admin rights' using errcode = '42501';
  end if;

  update public.profiles set role = 'member', status = 'active' where id = p_user_id;
  delete from public.admin_permissions where user_id = p_user_id;

  perform public.write_audit(
    'admin.remove', 'profile', p_user_id,
    jsonb_build_object('role', v_role),
    jsonb_build_object('role', 'member', 'reason', p_reason)
  );

  return true;
end;
$$;

-- =============================================================================
-- 9. RLS AND API ACCESS FOR THE NEW TABLES
-- =============================================================================
alter table public.permission_catalog  enable row level security;
alter table public.admin_permissions   enable row level security;
alter table public.admin_invitations   enable row level security;

drop policy if exists ref_read_permission_catalog on public.permission_catalog;
create policy ref_read_permission_catalog on public.permission_catalog
  for select to authenticated using (true);

drop policy if exists read_admin_permissions on public.admin_permissions;
create policy read_admin_permissions on public.admin_permissions
  for select to authenticated
  using (user_id = auth.uid() or public.current_role_name() = 'super_admin');

drop policy if exists read_admin_invitations on public.admin_invitations;
create policy read_admin_invitations on public.admin_invitations
  for select to authenticated
  using (public.current_role_name() = 'super_admin');

-- The staff roster is Super Admin only. `self_profile` from block 5 keeps
-- everyone able to read their own row; this policy adds the roster read.
drop policy if exists super_admin_read_profiles on public.profiles;
create policy super_admin_read_profiles on public.profiles
  for select to authenticated
  using (public.current_role_name() = 'super_admin');

-- Block 8 makes new objects default-deny, so grant on purpose.
grant select on public.permission_catalog to authenticated;
grant select on public.admin_permissions  to authenticated;
grant select on public.admin_invitations  to authenticated;

revoke insert, update, delete on public.permission_catalog from authenticated;
revoke insert, update, delete on public.admin_permissions  from authenticated;
revoke insert, update, delete on public.admin_invitations  from authenticated;

revoke execute on function public.assert_super_admin()             from public, anon, authenticated;
revoke execute on function public.assert_permission_keys(text[])   from public, anon, authenticated;
revoke execute on function public.admin_default_permissions()      from public, anon, authenticated;
revoke execute on function public.protect_last_super_admin()       from public, anon, authenticated;

grant execute on function public.admin_list(text, text, integer, integer) to authenticated;
grant execute on function public.admin_stats()                            to authenticated;
grant execute on function public.admin_pending_invitations()              to authenticated;
grant execute on function public.admin_permission_catalog()               to authenticated;
grant execute on function public.admin_recent_activity(integer)           to authenticated;
grant execute on function public.admin_member_candidates(text, integer)  to authenticated;
grant execute on function public.admin_invite(text, text, text[])         to authenticated;
grant execute on function public.admin_revoke_invitation(uuid, text)      to authenticated;
grant execute on function public.admin_resend_invitation(uuid)            to authenticated;
grant execute on function public.accept_admin_invitation(uuid)            to authenticated;
grant execute on function public.admin_grant(uuid, text[], text)          to authenticated;
grant execute on function public.admin_set_permissions(uuid, text[], text) to authenticated;
grant execute on function public.admin_set_status(uuid, text, text)       to authenticated;
grant execute on function public.admin_remove(uuid, text)                 to authenticated;

grant execute on all functions in schema public to service_role;

notify pgrst, 'reload schema';

-- =============================================================================
-- 10. BOOTSTRAP (run once, with your own email)
-- =============================================================================
-- The first Super Admin must already exist in Authentication > Users.
-- select id, email from auth.users order by created_at;
--
-- insert into public.profiles (id, full_name, email, role, status)
-- values ('<auth-user-uuid>', 'Super Admin', '<your-email>', 'super_admin', 'active')
-- on conflict (id) do update
--   set role = 'super_admin', status = 'active', email = excluded.email;

-- =============================================================================
-- VERIFICATION
-- =============================================================================
-- 1) As a Super Admin: expect one row with your details.
-- select * from public.admin_list();
-- select public.admin_stats();
--
-- 2) As an admin without the `admins.view` key: expect 42501.
-- select public.admin_list();
--
-- 3) Invite round-trip (Super Admin):
-- select public.admin_invite('new.admin@example.com', 'New Admin', array['members.view','wallets.view']);
-- select * from public.admin_pending_invitations();
--
-- 4) Acceptance (signed in as that email, after verifying it):
-- select public.accept_admin_invitation();
-- select * from public.admin_permissions where user_id = auth.uid();
--
-- 5) Self-protection: as a Super Admin, expect an error.
-- select public.admin_set_status(auth.uid(), 'suspended', 'test');



-- =============================================================================
--  END OF MONEY PAGES  -  DIRECT ADMIN ACCOUNTS (install block 10)
--  The block below is kept identical to docs/db/supabase-sql/10_admin_accounts.sql.
-- =============================================================================

-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 10 OF 10
-- "Add admin" = create the account now. Run after 09_admins_dynamic.sql.
--
-- WHY THIS EXISTS
-- The Admins page no longer sends invitation emails. A Super Admin types an
-- email, a name, a temporary password and the module permissions, and the
-- account exists immediately: no email round-trip, no pending invitation, no
-- 7-day wait, no Edge Function required.
--
-- HOW IT WORKS
-- Creating an Auth user needs the Admin API or a direct write to `auth.users`.
-- The service-role key must never reach the browser, so this block does the
-- write inside a SECURITY DEFINER function that only a Super Admin can execute:
--   1. assert_super_admin()
--   2. insert the Auth user with a bcrypt password and a confirmed email
--   3. insert the matching auth.identities row (email provider)
--   4. upsert the profile as admin / active, replace the permission set
--   5. write one audit row
-- Everything happens in one transaction: if any step fails, no half-created
-- account is left behind.
--
-- If you would rather use Supabase's Admin API (auth.admin.createUser), see
-- docs/edge-functions/optional-functions.md. That path needs a deployed Edge
-- Function and the service-role key; this block does not.
--
-- Re-run 08, 09, then 10 whenever you re-run 08.

-- bcrypt lives in pgcrypto. Supabase installs it under the `extensions` schema,
-- so the functions below resolve it through search_path instead of assuming a
-- schema name.
create extension if not exists pgcrypto;

-- =============================================================================
-- 1. CREATE THE ACCOUNT
-- =============================================================================
create or replace function public.admin_create_account(
  p_email text,
  p_full_name text,
  p_password text,
  p_permissions text[] default null
)
returns jsonb
language plpgsql security definer
set search_path = public, extensions, pg_temp
as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_name text := nullif(trim(coalesce(p_full_name, '')), '');
  v_password text := coalesce(p_password, '');
  v_permissions text[] := coalesce(p_permissions, public.admin_default_permissions());
  v_uid uuid := gen_random_uuid();
  v_instance uuid;
  v_key text;
begin
  perform public.assert_super_admin();

  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Enter a valid email address' using errcode = '22023';
  end if;

  if length(v_password) < 10 then
    raise exception 'Use a temporary password of at least 10 characters' using errcode = '22023';
  end if;

  perform public.assert_permission_keys(v_permissions);

  if exists (select 1 from auth.users u where lower(u.email) = v_email) then
    raise exception 'An account already exists for %. Use "Promote member" instead.', v_email
      using errcode = '23505';
  end if;

  -- Reuse the instance id that already created the existing users, so this row
  -- matches whatever GoTrue version owns the project.
  select u.instance_id into v_instance
    from auth.users u
   order by u.created_at
   limit 1;

  if v_instance is null then
    v_instance := '00000000-0000-0000-0000-000000000000';
  end if;

  insert into auth.users (
    id,
    instance_id,
    aud,
    role,
    email,
    encrypted_password,
    email_confirmed_at,
    created_at,
    updated_at,
    raw_app_meta_data,
    raw_user_meta_data,
    confirmation_token,
    recovery_token,
    email_change_token_new,
    email_change
  ) values (
    v_uid,
    v_instance,
    'authenticated',
    'authenticated',
    v_email,
    crypt(v_password, gen_salt('bf', 10)),
    now(),
    now(),
    now(),
    jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email')),
    jsonb_build_object('full_name', coalesce(v_name, split_part(v_email, '@', 1))),
    '',
    '',
    '',
    ''
  );

  -- Password sign-in works without this row, but the Auth dashboard and the
  -- account's provider list read it, so keep it consistent.
  insert into auth.identities (
    user_id,
    provider_id,
    provider,
    identity_data,
    created_at,
    updated_at
  ) values (
    v_uid,
    v_uid::text,
    'email',
    jsonb_build_object(
      'sub', v_uid::text,
      'email', v_email,
      'email_verified', true,
      'phone_verified', false
    ),
    now(),
    now()
  );

  insert into public.profiles (id, full_name, email, role, status)
  values (v_uid, coalesce(v_name, split_part(v_email, '@', 1)), v_email, 'admin', 'active')
  on conflict (id) do update
    set role = 'admin',
        status = 'active',
        email = excluded.email,
        full_name = coalesce(profiles.full_name, excluded.full_name),
        suspended_at = null,
        suspended_reason = null;

  delete from public.admin_permissions where user_id = v_uid;
  for v_key in select unnest(v_permissions) loop
    insert into public.admin_permissions (user_id, module, action, granted_by)
    values (v_uid, split_part(v_key, '.', 1), split_part(v_key, '.', 2), auth.uid());
  end loop;

  perform public.write_audit(
    'admin.create_account', 'profile', v_uid, null,
    jsonb_build_object('email', v_email, 'permissions', to_jsonb(v_permissions))
  );

  return jsonb_build_object('user_id', v_uid, 'email', v_email);
end;
$$;

-- =============================================================================
-- 2. RETIRE THE INVITATION FLOW
--    Block 9 created it for the email round-trip. The page no longer uses it,
--    so the write paths are closed instead of left reachable. The tables stay:
--    if email invitations come back, re-grant these and the data is still there.
-- =============================================================================
revoke execute on function public.admin_invite(text, text, text[])      from authenticated;
revoke execute on function public.admin_revoke_invitation(uuid, text)   from authenticated;
revoke execute on function public.admin_resend_invitation(uuid)         from authenticated;
revoke execute on function public.admin_pending_invitations()           from authenticated;
revoke execute on function public.accept_admin_invitation(uuid)         from authenticated;

-- =============================================================================
-- 3. GRANTS
-- =============================================================================
grant execute on function public.admin_create_account(text, text, text, text[]) to authenticated;

notify pgrst, 'reload schema';

-- =============================================================================
-- VERIFICATION
-- =============================================================================
-- 1) As a Super Admin, create a test admin (never reuse a real password):
-- select public.admin_create_account(
--   'test.admin@example.com',
--   'Test Admin',
--   'Temp-Passw0rd-123',
--   array['members.view', 'reports.view']
-- );
--
-- 2) The Auth user exists and can authenticate:
-- select id, email, email_confirmed_at, aud, role,
--        left(encrypted_password, 7) as hash_prefix, updated_at
--   from auth.users where lower(email) = 'test.admin@example.com';
-- -- expect: email_confirmed_at set, hash_prefix = '$2a$10$'
--
-- 3) The profile and permissions are in place:
-- select p.role, p.status, array_agg(ap.module || '.' || ap.action order by ap.module, ap.action)
--   from public.profiles p
--   left join public.admin_permissions ap on ap.user_id = p.id
--  where lower(p.email) = 'test.admin@example.com'
--  group by p.role, p.status;
--
-- 4) Sign in as the test admin with the temporary password in the app, then
--    delete the test account:
-- delete from auth.users where lower(email) = 'test.admin@example.com';
--
-- 5) A non-Super-Admin calling admin_create_account must get 42501:
-- select public.admin_create_account('x@example.com', 'X', 'Temp-Passw0rd-123');

