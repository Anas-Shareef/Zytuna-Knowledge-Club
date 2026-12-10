-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 1 OF 5
-- Run after every earlier block has succeeded.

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
