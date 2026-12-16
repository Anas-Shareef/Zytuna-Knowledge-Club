-- =============================================================================
-- 00_COMPLETE_SCHEMA.sql
-- Zytuna Knowledge Club — Complete Schema for FRESH Installations ONLY (v3.0.0)
--
-- WARNING: DO NOT EXECUTE THIS FILE AGAINST AN EXISTING PRODUCTION DATABASE!
-- For existing databases, run ONE file only: 01_PRD3_DATABASE_UPGRADE.sql
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.members') IS NOT NULL THEN
    RAISE EXCEPTION 'STOP: public.members already exists. Do NOT run 00_COMPLETE_SCHEMA.sql on an existing database. Run 01_PRD3_DATABASE_UPGRADE.sql instead.';
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- SECTION FROM: 01_core_categories_requests.sql
-- -----------------------------------------------------------------------------
-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 1 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
--  ZYTHUNA FINANCE â€” DYNAMIC SUPER ADMIN MONEY PAGES
--  Target: Supabase / Postgres 15+
--  Covers PRD migrations 0002 â†’ 0011 (plus an idempotent 0001-compatible core).
--
--  HOW TO USE
--    1. Open Lovable â†’ Supabase â†’ SQL editor.
--    2. Paste this entire file and Run. It is written to be safe to re-run.
--    3. Ask Lovable to keep it as the schema source of truth (migrations
--       0002_categories_routing â€¦ 0011_rls).
--    4. Verify:  select * from public.reconcile_ledger();
--                select * from public.kpi_transactions('today');
--
--  IMPORTANT
--    * If your project already has 0001_core_ledger.sql, Part 0 below is
--      written with IF NOT EXISTS / CREATE OR REPLACE, so it will not drop
--      anything. If your 0001 uses different column names, align Part 0 with
--      it before running â€” every later section depends on this contract.
--    * Nothing in here deletes rows. "Delete" is always a soft delete
--      (deleted_at) or a reversal, per PRD section 4.
--    * Every money column is bigint paise. No floats, no money type.
--
--  CONVENTIONS
--    * Ledger entry: exactly one of debit_paise / credit_paise is > 0.
--    * Balance of an account:
--          normal_balance = 'debit'  â†’ (sum debits âˆ’ sum credits)
--          normal_balance = 'credit' â†’ (sum credits âˆ’ sum debits)
--      Member wallet buckets, the three fund pools and system income are
--      credit-normal (liabilities / fund balances from the club's point of
--      view). Bank, suspense and expenses are debit-normal.
--      So "money collected into a fund" CREDITS the fund account and a
--      disbursement DEBITS it; account_balance() already applies this.
--    * "Void" = create a mirrored reversal + mark transaction_meta.reversed.
--      The original ledger transaction is never modified or removed.
-- =============================================================================


-- =============================================================================
-- PART 0 â€” CORE LEDGER CONTRACT (equivalent of 0001_core_ledger.sql)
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
-- Staff profiles  (auth.users â†’ role)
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
-- 0002 â€” CATEGORIES, ROUTING, PAYMENT METHODS, TRANSACTION META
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
-- 0003 â€” REQUESTS, APPROVALS (FOUR-EYES), ATTACHMENTS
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
  ('four_eyes_threshold_paise', '2500000', 'Amount above which two approvers are required (â‚¹25,000)'),
  ('void_window_days',          '0',       '0 = posted transactions can be voided at any time'),
  ('late_fee_paise',            '50000',   'Chit late fee (â‚¹500)'),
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 02_wallets_chit_emergency.sql
-- -----------------------------------------------------------------------------
-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 2 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0004 â€” WALLETS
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
-- 0005 â€” CHIT FUND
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
-- 0006 â€” EMERGENCY FUND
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 03_zythuna_expenses_money_engine.sql
-- -----------------------------------------------------------------------------
-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 3 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0007 â€” ZYTHUNA FUND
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
-- 0008 â€” EXPENSES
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
-- 0009 â€” PLATFORM: MONEY ENGINE, SAVED VIEWS, NOTIFICATIONS, RECONCILIATION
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
-- record_money_event â€” the single intake for every rupee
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
-- approve_money_event â€” four-eyes aware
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
    and memo = 'final';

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
  select v_meta.member_id, 'Payment completed', c.name || ' Â· ' || (v_meta.amount_paise / 100)::text || ' INR', 'success'
  from public.transaction_categories c
  where c.id = v_meta.category_id and v_meta.member_id is not null;

  return 'completed';
end;
$$;

-- ---------------------------------------------------------------------------
-- reverse_transaction â€” the only way to undo posted money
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
-- reclassify_transaction â€” atomic reversal + re-post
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 04_kpis_rls_storage.sql
-- -----------------------------------------------------------------------------
-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 4 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0010 â€” KPI FUNCTIONS AND SERIES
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
-- 0011 â€” ROW LEVEL SECURITY AND STORAGE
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
-- Smoke test of the money engine (creates real sample rows â€” use a dev project):
-- select public.record_money_event('WALLET_TOPUP', '<member-uuid>', 1250000, 'upi', 'UTR-TEST-1', 'Smoke test');
-- select public.approve_money_event(<txn-uuid>, 'Smoke approval');
-- select * from public.wallet_accounts where member_id = '<member-uuid>';

-- -----------------------------------------------------------------------------
-- SECTION FROM: 05_rls_reads_domain_actions.sql
-- -----------------------------------------------------------------------------
-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 5 OF 5
-- Run after every earlier block has succeeded.

-- =============================================================================
-- 0011b â€” READ POLICIES (staff, member self-service, reference data)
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
-- 0011c â€” DOMAIN WRAPPERS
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
  ('receipt_required_above_paise', '100000', 'Receipt becomes mandatory above â‚¹1,000')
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 06_enable_realtime.sql
-- -----------------------------------------------------------------------------
-- ZYTHUNA FINANCE - REALTIME
-- Run this once after installation blocks 01 through 05.
-- It keeps the sidebar approval badge and queued transaction screens current.

do $$
begin
  alter publication supabase_realtime add table public.transaction_meta;
exception
  when duplicate_object then null;
end;
$$;

do $$
begin
  alter publication supabase_realtime add table public.approvals;
exception
  when duplicate_object then null;
end;
$$;

-- -----------------------------------------------------------------------------
-- SECTION FROM: 07_api_grants_rls.sql
-- -----------------------------------------------------------------------------
-- ZYTHUNA FINANCE - SUPABASE INSTALL BLOCK 7 OF 8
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 08_access_hardening.sql
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 09_admins_dynamic.sql
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 10_admin_accounts.sql
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- SECTION FROM: 11_auth_context_roles_member_flow.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 11_auth_context_roles_member_flow.sql
-- Run AFTER blocks 01-10. Then re-run 08 only if its final WARNING lists a new object.
-- Fixes: my_context() missing (login gate), role_set_permissions() missing,
--        no sign-up trigger, no member approval status, members-page RPCs,
--        and 'wallet' vs 'wallets' module normalization in has_permission().
-- =============================================================================

-- A. Member approval + member number + notes -----------------------------------
alter table public.members
  add column if not exists approval_status  text not null default 'approved',
  add column if not exists member_number    text,
  add column if not exists rejection_reason text,
  add column if not exists notes            text,
  add column if not exists approved_by      uuid references public.profiles (id),
  add column if not exists approved_at      timestamptz;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'members_approval_status_check') then
    alter table public.members add constraint members_approval_status_check
      check (approval_status in ('pending','approved','rejected','suspended'));
  end if;
end $$;

create unique index if not exists members_member_number_key
  on public.members (member_number) where member_number is not null;
create sequence if not exists public.member_number_seq start 1001;

-- Existing members stay 'approved' (column default). Give them numbers once.
update public.members
   set member_number = 'ZKC-' || nextval('public.member_number_seq')
 where member_number is null and approval_status = 'approved';

-- Optional auto-approve setting (defaults to false: manual approval required)
insert into public.platform_settings (key, value, description) values
  ('auto_approve_members', 'false', 'Automatically approve new public member sign-ups (true | false)'),
  ('org_name',             'Zytuna Knowledge Club', 'Display name of the club'),
  ('timezone',             'Asia/Kolkata', 'Club operational timezone'),
  ('lock_period_days',     '0', 'Days after which ledger transactions cannot be voided (0 = no lock)')
on conflict (key) do nothing;

-- Normalize singular 'wallet' (used in transaction_categories) to 'wallets' (used in permission_catalog)
create or replace function public.has_permission(p_module text, p_action text)
returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$
  select case public.current_role_name()
           when 'super_admin' then true
           when 'admin' then exists (
             select 1 from public.admin_permissions ap
              where ap.user_id = auth.uid()
                and ap.module in (p_module, case when p_module = 'wallet' then 'wallets' else p_module end)
                and ap.action = p_action
           )
           else exists (
             select 1 from public.role_permissions rp
              where rp.role = public.current_role_name()
                and rp.module in (p_module, case when p_module = 'wallet' then 'wallets' else p_module end)
                and rp.action = p_action
                and rp.allowed
           )
         end;
$$;

-- B. Sign-up trigger: every new public auth user gets a member + member profile -
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_member       uuid;
  v_name         text;
  v_auto_approve boolean;
  v_approval     text;
  v_mem_num      text;
begin
  if exists (select 1 from public.profiles where id = new.id) then
    return new;
  end if;
  -- Invited or directly created staff accounts do not become pending members.
  if exists (select 1 from public.admin_invitations i where lower(i.email) = lower(new.email)) then
    return new;
  end if;
  if coalesce(new.raw_app_meta_data ->> 'staff_account', '') = 'true' then
    return new;
  end if;

  v_name := coalesce(nullif(trim(new.raw_user_meta_data ->> 'full_name'), ''), split_part(new.email, '@', 1));
  v_auto_approve := lower(coalesce(public.setting('auto_approve_members', 'false'), 'false')) = 'true';
  v_approval := case when v_auto_approve then 'approved' else 'pending' end;

  select m.id into v_member from public.members m
   where lower(m.email) = lower(new.email) and m.deleted_at is null limit 1;

  if v_member is null then
    v_mem_num := case when v_auto_approve then 'ZKC-' || nextval('public.member_number_seq') else null end;
    insert into public.members (full_name, email, phone, status, approval_status, member_number, approved_at)
    values (
      v_name,
      new.email,
      nullif(trim(new.raw_user_meta_data ->> 'phone'), ''),
      'active',
      v_approval,
      v_mem_num,
      case when v_auto_approve then now() else null end
    )
    returning id into v_member;
  end if;

  insert into public.profiles (id, full_name, email, phone, role, status, member_id)
  values (new.id, v_name, new.email, nullif(trim(new.raw_user_meta_data ->> 'phone'), ''),
          'member', 'active', v_member);

  if not v_auto_approve then
    insert into public.notifications (profile_id, title, body, kind)
    select p.id, 'New member awaiting approval', v_name || ' (' || coalesce(new.email, 'no email') || ') registered.', 'info'
      from public.profiles p
     where p.role = 'super_admin' and p.status = 'active';
  end if;

  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- One-time backfill for users who signed up before this trigger existed
insert into public.members (full_name, email, phone, status, approval_status)
select coalesce(nullif(trim(u.raw_user_meta_data ->> 'full_name'), ''), split_part(u.email, '@', 1)),
       u.email, nullif(trim(u.raw_user_meta_data ->> 'phone'), ''), 'active', 'pending'
  from auth.users u
 where not exists (select 1 from public.profiles p where p.id = u.id)
   and not exists (select 1 from public.admin_invitations i where lower(i.email) = lower(u.email))
   and not exists (select 1 from public.members m where lower(m.email) = lower(u.email) and m.deleted_at is null);

insert into public.profiles (id, full_name, email, phone, role, status, member_id)
select u.id, coalesce(nullif(trim(u.raw_user_meta_data ->> 'full_name'), ''), split_part(u.email, '@', 1)),
       u.email, nullif(trim(u.raw_user_meta_data ->> 'phone'), ''), 'member', 'active',
       (select m.id from public.members m where lower(m.email) = lower(u.email) and m.deleted_at is null limit 1)
  from auth.users u
 where not exists (select 1 from public.profiles p where p.id = u.id)
   and not exists (select 1 from public.admin_invitations i where lower(i.email) = lower(u.email))
on conflict (id) do nothing;

-- Clean up any stray member links on non-member staff profiles (e.g. created by block 10)
update public.profiles
   set member_id = null
 where role in ('super_admin', 'admin', 'reviewer')
   and member_id is not null
   and exists (select 1 from public.members m where m.id = profiles.member_id and m.approval_status = 'pending');

-- C. my_context(): the login gate calls this -----------------------------------
create or replace function public.my_context()
returns jsonb language sql stable security definer set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'user_id',          p.id,
    'email',            coalesce(p.email, u.email),
    'full_name',        p.full_name,
    'primary_role',     p.role,
    'account_status',   p.status,
    'member_id',        p.member_id,
    'member_status',    case when p.role = 'member' then m.approval_status else null end,
    'member_number',    case when p.role = 'member' then m.member_number else null end,
    'rejection_reason', case when p.role = 'member' then m.rejection_reason else null end,
    'permissions', coalesce(case p.role
        when 'super_admin' then (select array_agg(c.module || '.' || c.action) from public.permission_catalog c)
        when 'admin'       then (select array_agg(ap.module || '.' || ap.action)
                                   from public.admin_permissions ap where ap.user_id = p.id)
        else                    (select array_agg(rp.module || '.' || rp.action)
                                   from public.role_permissions rp where rp.role = p.role and rp.allowed)
      end, '{}'::text[]))
  from public.profiles p
  left join auth.users u on u.id = p.id
  left join public.members m on m.id = p.member_id
  where p.id = auth.uid();
$$;

-- D. Roles page: save a role's permission set -----------------------------------
create or replace function public.role_set_permissions(p_role text, p_permissions text[])
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_before jsonb;
begin
  perform public.assert_super_admin();
  if p_role in ('super_admin') then raise exception 'Super Admin permissions are fixed' using errcode = '42501'; end if;
  if p_role = 'admin' then raise exception 'Admin permissions are set per person on the Admins page' using errcode = '22023'; end if;
  if p_role not in ('reviewer','member') then raise exception 'Unknown role %', p_role using errcode = '22023'; end if;

  select coalesce(jsonb_agg(module || '.' || action order by module, action), '[]')
    into v_before from public.role_permissions where role = p_role and allowed;

  delete from public.role_permissions where role = p_role;
  insert into public.role_permissions (role, module, action, allowed)
  select p_role, split_part(k, '.', 1), split_part(k, '.', 2), true
    from unnest(coalesce(p_permissions, '{}')) k
   where exists (select 1 from public.permission_catalog c
                  where c.module = split_part(k, '.', 1) and c.action = split_part(k, '.', 2));

  perform public.write_audit('role.permissions_set', 'role', null,
          jsonb_build_object('role', p_role, 'permissions', v_before),
          jsonb_build_object('role', p_role, 'permissions', to_jsonb(p_permissions)));
end $$;

-- E. Member approval & management RPCs -----------------------------------------
create or replace function public.approve_member(p_member_id uuid)
returns text language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_num text;
begin
  if not public.has_permission('members', 'edit') then
    raise exception 'Not allowed to approve members' using errcode = '42501';
  end if;
  update public.members
     set approval_status = 'approved', status = 'active', rejection_reason = null,
         member_number = coalesce(member_number, 'ZKC-' || nextval('public.member_number_seq')),
         approved_by = auth.uid(), approved_at = now(), updated_at = now()
   where id = p_member_id and deleted_at is null
   returning member_number into v_num;
  if v_num is null then raise exception 'Member not found'; end if;

  perform public.ensure_member_wallet(p_member_id);

  insert into public.notifications (member_id, title, body, kind)
  values (p_member_id, 'Membership approved', 'Welcome to Zytuna Knowledge Club. Your member number is ' || v_num || '.', 'success');

  perform public.write_audit('member.approved', 'member', p_member_id, null,
          jsonb_build_object('member_number', v_num));
  return v_num;
end $$;

create or replace function public.reject_member(p_member_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if not public.has_permission('members', 'edit') then
    raise exception 'Not allowed to reject members' using errcode = '42501';
  end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'A reason is required'; end if;
  update public.members
     set approval_status = 'rejected', rejection_reason = p_reason, updated_at = now()
   where id = p_member_id and deleted_at is null;
  if not found then raise exception 'Member not found'; end if;

  insert into public.notifications (member_id, title, body, kind)
  values (p_member_id, 'Membership application update', 'Your membership registration was declined: ' || p_reason, 'error');

  perform public.write_audit('member.rejected', 'member', p_member_id, null,
          jsonb_build_object('reason', p_reason));
end $$;

-- RPCs expected by MembersPage (src/components/members-page.tsx)
create or replace function public.member_stats()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('members', 'view');
  return (
    select jsonb_build_object(
      'total',     count(*) filter (where deleted_at is null),
      'pending',   count(*) filter (where deleted_at is null and approval_status = 'pending'),
      'approved',  count(*) filter (where deleted_at is null and approval_status = 'approved'),
      'suspended', count(*) filter (where deleted_at is null and approval_status = 'suspended'),
      'rejected',  count(*) filter (where deleted_at is null and approval_status = 'rejected'),
      'new_30d',   count(*) filter (where deleted_at is null and joined_at >= now() - interval '30 days')
    )
    from public.members
  );
end $$;

create or replace function public.member_list(
  p_search text default null,
  p_status text default null,
  p_limit  integer default 25,
  p_offset integer default 0
)
returns table (
  id uuid,
  user_id uuid,
  member_number text,
  full_name text,
  email text,
  phone text,
  status text,
  joined_at timestamptz,
  last_sign_in_at timestamptz,
  notes text,
  rejection_reason text,
  total_count bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_q text := nullif(trim(coalesce(p_search, '')), '');
begin
  perform public.assert_permission('members', 'view');
  return query
  select m.id,
         p.id as user_id,
         m.member_number,
         m.full_name,
         m.email,
         m.phone,
         case when m.status = 'inactive' then 'inactive' else m.approval_status end as status,
         m.joined_at,
         u.last_sign_in_at,
         m.notes,
         m.rejection_reason,
         count(*) over () as total_count
    from public.members m
    left join public.profiles p on p.member_id = m.id
    left join auth.users u on u.id = p.id
   where m.deleted_at is null
     and (
       p_status is null or p_status = ''
       or (p_status = 'inactive' and m.status = 'inactive')
       or (p_status <> 'inactive' and m.approval_status = p_status)
     )
     and (
       v_q is null
       or m.full_name ilike '%' || v_q || '%'
       or coalesce(m.email, '') ilike '%' || v_q || '%'
       or coalesce(m.phone, '') ilike '%' || v_q || '%'
       or coalesce(m.member_number, '') ilike '%' || v_q || '%'
     )
   order by (m.approval_status = 'pending') desc, m.joined_at desc
   limit greatest(1, least(coalesce(p_limit, 25), 100))
   offset greatest(coalesce(p_offset, 0), 0);
end $$;

create or replace function public.member_review(
  p_member_id uuid,
  p_decision  text,
  p_reason    text default null
)
returns text language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  if p_decision = 'approved' then
    return public.approve_member(p_member_id);
  elsif p_decision = 'rejected' then
    perform public.reject_member(p_member_id, coalesce(p_reason, 'Rejected by administrator'));
    return 'rejected';
  else
    raise exception 'Decision must be approved or rejected' using errcode = '22023';
  end if;
end $$;

create or replace function public.member_set_status(
  p_member_id uuid,
  p_status    text,
  p_reason    text default null
)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_before text;
begin
  perform public.assert_permission('members', 'edit');
  if p_status not in ('approved', 'suspended', 'inactive') then
    raise exception 'Invalid member status %', p_status using errcode = '22023';
  end if;

  select approval_status into v_before from public.members where id = p_member_id and deleted_at is null;
  if not found then raise exception 'Member not found'; end if;

  if p_status = 'inactive' then
    update public.members set status = 'inactive', updated_at = now() where id = p_member_id;
  elsif p_status = 'suspended' then
    update public.members set approval_status = 'suspended', status = 'active', updated_at = now() where id = p_member_id;
    update public.profiles set status = 'suspended', suspended_at = now(), suspended_reason = p_reason where member_id = p_member_id and role = 'member';
  else
    update public.members
       set approval_status = 'approved',
           status = 'active',
           member_number = coalesce(member_number, 'ZKC-' || nextval('public.member_number_seq')),
           updated_at = now()
     where id = p_member_id;
    update public.profiles set status = 'active', suspended_at = null, suspended_reason = null where member_id = p_member_id and role = 'member';
  end if;

  perform public.write_audit('member.status_changed', 'member', p_member_id,
    jsonb_build_object('status', v_before),
    jsonb_build_object('status', p_status, 'reason', p_reason));
end $$;

create or replace function public.member_update_notes(
  p_member_id uuid,
  p_notes     text
)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('members', 'edit');
  update public.members set notes = p_notes, updated_at = now() where id = p_member_id and deleted_at is null;
  if not found then raise exception 'Member not found'; end if;
  perform public.write_audit('member.notes_updated', 'member', p_member_id, null, null);
end $$;

-- F. Access (block 08 is default-deny, so every new function needs an explicit decision)
revoke all on function public.handle_new_user() from public, anon, authenticated;
revoke all on function
  public.my_context(),
  public.role_set_permissions(text, text[]),
  public.approve_member(uuid),
  public.reject_member(uuid, text),
  public.member_stats(),
  public.member_list(text, text, integer, integer),
  public.member_review(uuid, text, text),
  public.member_set_status(uuid, text, text),
  public.member_update_notes(uuid, text)
  from public, anon, authenticated;

grant execute on function
  public.my_context(),
  public.role_set_permissions(text, text[]),
  public.approve_member(uuid),
  public.reject_member(uuid, text),
  public.member_stats(),
  public.member_list(text, text, integer, integer),
  public.member_review(uuid, text, text),
  public.member_set_status(uuid, text, text),
  public.member_update_notes(uuid, text)
  to authenticated;

-- a member can read their own member row (needed by the member portal)
drop policy if exists member_reads_own_row on public.members;
create policy member_reads_own_row on public.members for select to authenticated
  using (id = public.current_member_id());


-- G. Bootstrap the first Super Admin (edit the email, run once, keep commented otherwise)
-- update public.profiles set role = 'super_admin', status = 'active' where email = 'YOU@EXAMPLE.COM';

-- -----------------------------------------------------------------------------
-- SECTION FROM: 13_chit_schedule_draws_push.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 13_chit_schedule_draws_push.sql
-- Run after 01-12; then re-run 08 only if its final WARNING lists new objects.
-- Covers: fixed monthly due_day (24th), grace_days, receiver_method (spin/manual/auction),
--         my_chit_dues() countdown RPC, chit_daily_job(), chit_draws (CSPRNG spin + manual),
--         Financial Manager role template, push_subscriptions + notification_prefs.
-- =============================================================================

-- A. Chit rules: fixed monthly due day, grace, receiver method ----------------
alter table public.chit_groups
  add column if not exists due_day          smallint not null default 24,
  add column if not exists grace_days       smallint not null default 0,
  add column if not exists receiver_method  text     not null default 'manual',
  add column if not exists require_paid_up  boolean  not null default true,
  add column if not exists max_redraws      smallint not null default 1;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'chit_groups_due_day_check') then
    alter table public.chit_groups add constraint chit_groups_due_day_check check (due_day between 1 and 28);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'chit_groups_grace_check') then
    alter table public.chit_groups add constraint chit_groups_grace_check check (grace_days between 0 and 10);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'chit_groups_receiver_method_check') then
    alter table public.chit_groups add constraint chit_groups_receiver_method_check
      check (receiver_method in ('auction','spin','manual'));
  end if;
end $$;

-- Expand action check constraints on permission_catalog & role_permissions for chit draw actions
do $$
declare
  v_cname text;
begin
  select conname into v_cname
    from pg_constraint
   where conrelid = 'public.permission_catalog'::regclass
     and contype = 'c'
     and pg_get_constraintdef(oid) like '%action%';
  if v_cname is not null then
    execute format('alter table public.permission_catalog drop constraint %I', v_cname);
  end if;
  alter table public.permission_catalog
    add constraint permission_catalog_action_check
    check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export', 'reverse', 'draw', 'select', 'redraw', 'override'));

  select conname into v_cname
    from pg_constraint
   where conrelid = 'public.role_permissions'::regclass
     and contype = 'c'
     and pg_get_constraintdef(oid) like '%action%';
  if v_cname is not null then
    execute format('alter table public.role_permissions drop constraint %I', v_cname);
  end if;
  alter table public.role_permissions
    add constraint role_permissions_action_check
    check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export', 'reverse', 'draw', 'select', 'redraw', 'override'));
end $$;

-- New permissions + "Financial Manager" template ------------------------------
insert into public.permission_catalog (module, action, label, sort_order) values
  ('chit','draw',     'Run chit spin draw',              43),
  ('chit','select',   'Select chit receiver manually',   44),
  ('chit','redraw',   'Redraw a provisional spin',       45),
  ('chit','override', 'Override chit eligibility',       46)
on conflict (module, action) do nothing;

create table if not exists public.admin_role_templates (
  code text primary key,
  name text not null,
  permissions text[] not null
);

alter table public.admin_role_templates enable row level security;
drop policy if exists ref_read_templates on public.admin_role_templates;
create policy ref_read_templates on public.admin_role_templates
  for select to authenticated using (true);
revoke all on public.admin_role_templates from public, anon, authenticated;
grant select on public.admin_role_templates to authenticated;

insert into public.admin_role_templates (code, name, permissions) values
  ('financial_manager', 'Financial Manager', array[
    'chit.view','chit.create','chit.approve','chit.draw','chit.select','chit.redraw','chit.override',
    'wallets.view','wallets.approve','transactions.view','transactions.approve','transactions.export',
    'expenses.view','expenses.approve','members.view','approvals.view','approvals.approve'])
on conflict (code) do update set permissions = excluded.permissions;

create or replace function public.admin_apply_template(p_user uuid, p_code text)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_perms text[]; v_n integer;
begin
  perform public.assert_super_admin();
  if (select role from public.profiles where id = p_user) is distinct from 'admin' then
    raise exception 'Template can only be applied to an Admin account';
  end if;
  select permissions into v_perms from public.admin_role_templates where code = p_code;
  if v_perms is null then raise exception 'Unknown template %', p_code; end if;
  insert into public.admin_permissions (user_id, module, action, granted_by)
  select p_user, split_part(k,'.',1), split_part(k,'.',2), auth.uid()
    from unnest(v_perms) k
   where exists (select 1 from public.permission_catalog c
                  where c.module = split_part(k,'.',1) and c.action = split_part(k,'.',2))
  on conflict (user_id, module, action) do nothing;
  get diagnostics v_n = row_count;
  perform public.write_audit('admin.template_applied','profile',p_user,null,
          jsonb_build_object('template',p_code,'added',v_n));
  return v_n;
end $$;

-- B. Monthly schedule: cycles due on due_day; member countdown ----------------
create or replace function public.chit_create_group(
  p_name                      text,
  p_total_cycles              integer,
  p_member_slots              integer,
  p_monthly_installment_paise bigint,
  p_commission_bp             integer default 500,
  p_due_day                   smallint default 24,
  p_grace_days                smallint default 0,
  p_receiver_method           text default 'spin',
  p_require_paid_up           boolean default true,
  p_max_redraws               smallint default 1,
  p_start_date                date default current_date
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_id uuid;
begin
  perform public.assert_permission('chit','create');
  if coalesce(trim(p_name), '') = '' then
    raise exception 'Group name is required' using errcode = '22023';
  end if;

  insert into public.chit_groups (
    name, status, total_cycles, member_slots, monthly_installment_paise,
    commission_bp, auction_method, due_day, grace_days, receiver_method,
    require_paid_up, max_redraws, start_date, created_by
  ) values (
    trim(p_name),
    'enrolling',
    p_total_cycles,
    p_member_slots,
    p_monthly_installment_paise,
    p_commission_bp,
    case when p_receiver_method = 'auction' then 'highest_discount' else 'lottery' end,
    p_due_day,
    p_grace_days,
    p_receiver_method,
    p_require_paid_up,
    p_max_redraws,
    p_start_date,
    auth.uid()
  ) returning id into v_id;

  if p_start_date is not null then
    perform public.chit_schedule_cycles(v_id);
  end if;

  perform public.write_audit('chit.group_created', 'chit_group', v_id, null,
    jsonb_build_object('name', trim(p_name), 'receiver_method', p_receiver_method, 'due_day', p_due_day));
  return v_id;
end $$;

create or replace function public.chit_enroll_member(
  p_group_id  uuid,
  p_member_id uuid,
  p_ticket_no integer default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_group  public.chit_groups;
  v_ticket integer;
  v_count  integer;
  v_id     uuid;
begin
  perform public.assert_permission('chit', 'create');
  select * into v_group from public.chit_groups where id = p_group_id and deleted_at is null;
  if not found then raise exception 'Chit group not found'; end if;

  select count(*) into v_count from public.chit_members where group_id = p_group_id and status = 'active';
  if v_count >= v_group.member_slots then
    raise exception 'All % slots in this chit group are filled', v_group.member_slots;
  end if;

  v_ticket := coalesce(p_ticket_no, (select coalesce(max(ticket_no), 0) + 1 from public.chit_members where group_id = p_group_id));

  insert into public.chit_members (group_id, member_id, ticket_no, status)
  values (p_group_id, p_member_id, v_ticket, 'active')
  returning id into v_id;

  if v_count + 1 >= v_group.member_slots and v_group.status in ('draft', 'enrolling') then
    update public.chit_groups set status = 'active', updated_at = now() where id = p_group_id;
  end if;

  perform public.write_audit('chit.member_enrolled', 'chit_group', p_group_id, null,
    jsonb_build_object('member_id', p_member_id, 'ticket_no', v_ticket));
  return v_id;
end $$;

create or replace function public.chit_schedule_cycles(p_group_id uuid)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare g public.chit_groups; v_n integer;
begin
  perform public.assert_permission('chit','create');
  select * into g from public.chit_groups where id = p_group_id and deleted_at is null;
  if not found then raise exception 'Chit group not found'; end if;
  if g.start_date is null then raise exception 'Set the group start date first'; end if;
  insert into public.chit_cycles (group_id, cycle_no, due_date)
  select g.id, n,
         (date_trunc('month', g.start_date) + make_interval(months => n - 1)
                                            + make_interval(days => g.due_day - 1))::date
    from generate_series(1, g.total_cycles) n
  on conflict (group_id, cycle_no) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- Member-facing dues with deadline instant (end of due day, India time) and state.
create or replace function public.my_chit_dues()
returns table (
  installment_id uuid,
  group_id       uuid,
  group_name     text,
  cycle_no       integer,
  amount_paise   bigint,
  late_fee_paise bigint,
  due_date       date,
  due_at         timestamptz,
  paid_at        timestamptz,
  reference      text,
  state          text,
  seconds_left   bigint
)
language sql stable security definer set search_path = public, pg_temp
as $$
  select i.id,
         g.id,
         g.name,
         c.cycle_no,
         i.amount_paise,
         i.late_fee_paise,
         i.due_date,
         d.due_at,
         i.paid_at,
         coalesce(lt.reference, pending_lt.reference) as reference,
         case when i.status = 'paid'   then 'paid'
              when i.status = 'waived' then 'waived'
              when pending_tm.transaction_id is not null then 'pending_verification'
              when now() > d.due_at + make_interval(days => g.grace_days) then 'expired'
              when i.due_date = (now() at time zone 'Asia/Kolkata')::date then 'due_today'
              else 'upcoming' end as state,
         greatest(floor(extract(epoch from (d.due_at - now())))::bigint, 0) as seconds_left
    from public.chit_installments i
    join public.chit_cycles c on c.id = i.cycle_id
    join public.chit_groups g on g.id = i.group_id and g.deleted_at is null
    left join public.ledger_transactions lt on lt.id = i.transaction_id
    left join lateral (
      select tm.transaction_id
        from public.transaction_meta tm
       where tm.linked_type = 'chit_installment'
         and tm.linked_id = i.id
         and tm.status = 'pending'
       order by tm.created_at desc
       limit 1
    ) pending_tm on true
    left join public.ledger_transactions pending_lt on pending_lt.id = pending_tm.transaction_id
    cross join lateral (select (((i.due_date + 1)::timestamp at time zone 'Asia/Kolkata') - interval '1 second') as due_at) d
   where i.member_id = public.current_member_id()
   order by i.due_date, g.name;
$$;

-- C. Daily job: mark overdue, send reminders (3 days, 1 day, due day, expired) -
create table if not exists public.chit_reminder_log (
  installment_id uuid not null references public.chit_installments (id) on delete cascade,
  kind text not null check (kind in ('d3','d1','d0','expired')),
  sent_at timestamptz not null default now(),
  primary key (installment_id, kind)
);
alter table public.chit_reminder_log enable row level security;
drop policy if exists staff_read_reminder_log on public.chit_reminder_log;
create policy staff_read_reminder_log on public.chit_reminder_log
  for select to authenticated using (public.current_role_name() in ('super_admin','admin'));
revoke all on public.chit_reminder_log from public, anon, authenticated;
grant select on public.chit_reminder_log to authenticated;

create or replace function public.chit_daily_job()
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_overdue integer; v_sent integer;
begin
  update public.chit_installments i set status = 'overdue', updated_at = now()
    from public.chit_groups g
   where g.id = i.group_id and i.status = 'pending'
     and now() > (((i.due_date + 1)::timestamp at time zone 'Asia/Kolkata') - interval '1 second')
                 + make_interval(days => g.grace_days);
  get diagnostics v_overdue = row_count;

  with cand as (
    select i.id, i.member_id, g.name gname, i.amount_paise, i.due_date,
           case when i.status = 'overdue' then 'expired'
                when i.due_date - (now() at time zone 'Asia/Kolkata')::date = 3 then 'd3'
                when i.due_date - (now() at time zone 'Asia/Kolkata')::date = 1 then 'd1'
                when i.due_date - (now() at time zone 'Asia/Kolkata')::date = 0 then 'd0' end kind
      from public.chit_installments i join public.chit_groups g on g.id = i.group_id
     where i.status in ('pending','overdue')
  ), fresh as (
    insert into public.chit_reminder_log (installment_id, kind)
    select id, kind from cand where kind is not null
    on conflict do nothing returning installment_id, kind
  )
  insert into public.notifications (member_id, title, body, kind)
  select c.member_id,
         case f.kind when 'expired' then 'Chit payment expired'
                     when 'd0' then 'Chit payment due today' else 'Chit payment reminder' end,
         format('%s: â‚¹%s %s (due %s).', c.gname, trim_scale(c.amount_paise / 100.0),
                case f.kind when 'expired' then 'was not paid by the due date'
                            when 'd0' then 'is due today' when 'd1' then 'is due tomorrow'
                            else 'is due in 3 days' end, to_char(c.due_date, 'DD Mon')),
         case f.kind when 'expired' then 'error' when 'd0' then 'warning' else 'info' end
    from fresh f join cand c on c.id = f.installment_id;
  get diagnostics v_sent = row_count;
  return jsonb_build_object('marked_overdue', v_overdue, 'notifications', v_sent);
end $$;
-- Schedule at 09:00 India time (03:30 UTC). Enable pg_cron in Dashboard > Database > Extensions first:
-- select cron.schedule('chit-daily', '30 3 * * *', $$select public.chit_daily_job()$$);

-- D. Draws: spin (random pool) and manual selection ---------------------------
create table if not exists public.chit_draws (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.chit_cycles (id) on delete restrict,
  method text not null check (method in ('spin','manual')),
  status text not null default 'drawn' check (status in ('drawn','confirmed','voided')),
  winner_member_id uuid not null references public.members (id),
  eligible_snapshot jsonb,
  random_hash text,
  reason text,
  was_override boolean not null default false,
  idempotency_key text unique,
  drawn_by uuid references public.profiles (id),
  confirmed_by uuid references public.profiles (id),
  confirmed_at timestamptz,
  voided_reason text,
  created_at timestamptz not null default now()
);
create unique index if not exists chit_draws_one_active_per_cycle
  on public.chit_draws (cycle_id) where status in ('drawn','confirmed');
alter table public.chit_draws enable row level security;
drop policy if exists chit_draws_read on public.chit_draws;
create policy chit_draws_read on public.chit_draws for select to authenticated using (
  public.has_permission('chit','view')
  or (status = 'confirmed' and exists (
        select 1 from public.chit_cycles c join public.chit_members cm on cm.group_id = c.group_id
         where c.id = chit_draws.cycle_id and cm.member_id = public.current_member_id())));
revoke all on public.chit_draws from public, anon, authenticated;
grant select on public.chit_draws to authenticated;

create or replace function public.chit_notify_group(p_group_id uuid, p_title text, p_body text, p_kind text default 'info')
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.notifications (member_id, title, body, kind)
  select cm.member_id, p_title, p_body, p_kind from public.chit_members cm
   where cm.group_id = p_group_id and cm.status = 'active';
$$;

create or replace function public.chit_eligible_members(p_cycle_id uuid)
returns table (member_id uuid, ticket_no integer, full_name text, eligible boolean, reason text)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
#variable_conflict use_column
begin
  perform public.assert_permission('chit','view');
  return query
  select cm.member_id, cm.ticket_no, m.full_name,
         (not cm.is_prized and (not g.require_paid_up or coalesce(u.unpaid,0) = 0)),
         case when cm.is_prized then 'Already received'
              when g.require_paid_up and coalesce(u.unpaid,0) > 0 then u.unpaid || ' installment(s) unpaid' end
    from public.chit_cycles c
    join public.chit_groups g on g.id = c.group_id
    join public.chit_members cm on cm.group_id = g.id and cm.status = 'active'
    join public.members m on m.id = cm.member_id
    left join lateral (
      select count(*) unpaid from public.chit_installments i
        join public.chit_cycles c2 on c2.id = i.cycle_id
       where i.member_id = cm.member_id and i.group_id = g.id
         and c2.cycle_no <= c.cycle_no and i.status in ('pending','overdue')) u on true
   where c.id = p_cycle_id
   order by cm.ticket_no;
end $$;

create or replace function public.chit_group_detail(p_group_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_group jsonb;
begin
  perform public.assert_permission('chit', 'view');
  select to_jsonb(g.*) into v_group from public.chit_groups g where g.id = p_group_id and g.deleted_at is null;
  if v_group is null then raise exception 'Chit group not found'; end if;

  return jsonb_build_object(
    'group', v_group,
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cm.id, 'member_id', cm.member_id, 'ticket_no', cm.ticket_no,
        'full_name', m.full_name, 'member_number', m.member_number,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no, 'status', cm.status
      ) order by cm.ticket_no)
      from public.chit_members cm
      join public.members m on m.id = cm.member_id
      where cm.group_id = p_group_id
    ), '[]'::jsonb),
    'cycles', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'cycle_no', c.cycle_no, 'due_date', c.due_date, 'status', c.status,
        'winner_member_id', c.winner_member_id,
        'winner_name', wm.full_name,
        'payout_paise', c.payout_paise, 'commission_paise', c.commission_paise,
        'closed_at', c.closed_at, 'settled_at', c.settled_at,
        'active_draw', (
          select jsonb_build_object(
            'id', d.id, 'method', d.method, 'status', d.status,
            'winner_member_id', d.winner_member_id, 'winner_name', dm.full_name,
            'eligible_snapshot', d.eligible_snapshot, 'random_hash', d.random_hash,
            'reason', d.reason, 'was_override', d.was_override, 'created_at', d.created_at
          )
          from public.chit_draws d
          join public.members dm on dm.id = d.winner_member_id
          where d.cycle_id = c.id and d.status in ('drawn', 'confirmed')
          limit 1
        ),
        'draw_history', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', dh.id, 'method', dh.method, 'status', dh.status,
            'winner_name', dhm.full_name, 'reason', dh.reason,
            'voided_reason', dh.voided_reason, 'was_override', dh.was_override,
            'random_hash', dh.random_hash, 'created_at', dh.created_at
          ) order by dh.created_at desc)
          from public.chit_draws dh
          join public.members dhm on dhm.id = dh.winner_member_id
          where dh.cycle_id = c.id
        ), '[]'::jsonb)
      ) order by c.cycle_no)
      from public.chit_cycles c
      left join public.members wm on wm.id = c.winner_member_id
      where c.group_id = p_group_id
    ), '[]'::jsonb),
    'installments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', i.id, 'cycle_id', i.cycle_id, 'cycle_no', c.cycle_no,
        'member_id', i.member_id, 'member_name', m.full_name,
        'amount_paise', i.amount_paise, 'late_fee_paise', i.late_fee_paise,
        'due_date', i.due_date, 'status', i.status, 'paid_at', i.paid_at
      ) order by c.cycle_no desc, m.full_name)
      from public.chit_installments i
      join public.chit_cycles c on c.id = i.cycle_id
      join public.members m on m.id = i.member_id
      where i.group_id = p_group_id
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.chit_spin_internal(p_cycle_id uuid, p_idem text)
returns jsonb language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare v_ids uuid[]; v_elig jsonb; v_n integer; v_lim bigint; v_r bigint; v_b bytea;
        v_idx integer; v_win uuid; v_draw uuid; v_name text; v_tk integer; v_cycle public.chit_cycles;
begin
  select * into v_cycle from public.chit_cycles where id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if v_cycle.status not in ('open','auction') then raise exception 'This cycle is not open for a draw'; end if;
  select array_agg(e.member_id order by e.ticket_no),
         jsonb_agg(jsonb_build_object('member_id', e.member_id, 'ticket_no', e.ticket_no, 'name', e.full_name) order by e.ticket_no)
    into v_ids, v_elig from public.chit_eligible_members(p_cycle_id) e where e.eligible;
  v_n := coalesce(array_length(v_ids,1),0);
  if v_n = 0 then raise exception 'No eligible members for this draw'; end if;
  v_lim := (4294967296 / v_n) * v_n;                 -- rejection sampling: no modulo bias
  loop
    v_b := gen_random_bytes(4);
    v_r := ('x' || encode(v_b,'hex'))::bit(32)::bigint;
    exit when v_r < v_lim;
  end loop;
  v_idx := (v_r % v_n)::integer + 1;
  v_win := v_ids[v_idx];
  select e->>'name', (e->>'ticket_no')::integer into v_name, v_tk
    from jsonb_array_elements(v_elig) e where (e->>'member_id')::uuid = v_win;
  insert into public.chit_draws (cycle_id, method, winner_member_id, eligible_snapshot, random_hash, idempotency_key, drawn_by)
  values (p_cycle_id, 'spin', v_win, v_elig, encode(digest(v_b,'sha256'),'hex'), p_idem, auth.uid())
  returning id into v_draw;
  perform public.write_audit('chit.spin_drawn','chit_cycle',p_cycle_id,null,
          jsonb_build_object('draw_id',v_draw,'eligible',v_n));
  return jsonb_build_object('draw_id',v_draw,'winner_member_id',v_win,'winner_name',v_name,
                            'ticket_no',v_tk,'eligible',v_elig,'status','drawn');
end $$;

create or replace function public.chit_run_spin(p_cycle_id uuid, p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_prev public.chit_draws; v_g public.chit_groups;
begin
  perform public.assert_permission('chit','draw');
  select * into v_prev from public.chit_draws where idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object('draw_id',v_prev.id,'winner_member_id',v_prev.winner_member_id,
           'eligible',v_prev.eligible_snapshot,'status',v_prev.status,'replayed',true);
  end if;
  select g.* into v_g from public.chit_cycles c join public.chit_groups g on g.id = c.group_id where c.id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if v_g.receiver_method <> 'spin' then raise exception 'This group is set to "%" selection, not spin', v_g.receiver_method; end if;
  if exists (select 1 from public.chit_draws where cycle_id = p_cycle_id and status in ('drawn','confirmed')) then
    raise exception 'A draw already exists for this cycle. Confirm it, or request a redraw.';
  end if;
  return public.chit_spin_internal(p_cycle_id, p_idempotency_key);
end $$;

create or replace function public.chit_confirm_draw(p_draw_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare d public.chit_draws; g public.chit_groups; v_comm bigint; v_res jsonb; v_name text;
begin
  perform public.assert_permission('chit','draw');
  select * into d from public.chit_draws where id = p_draw_id for update;
  if not found or d.status <> 'drawn' then raise exception 'Only a provisional draw can be confirmed'; end if;
  select g2.* into g from public.chit_cycles c join public.chit_groups g2 on g2.id = c.group_id where c.id = d.cycle_id;
  v_comm := (g.pot_paise * g.commission_bp) / 10000;
  v_res := public.chit_declare_winner(d.cycle_id, d.winner_member_id, v_comm);
  update public.chit_draws set status='confirmed', confirmed_by=auth.uid(), confirmed_at=now() where id = d.id;
  select full_name into v_name from public.members where id = d.winner_member_id;
  perform public.chit_notify_group(g.id, 'Chit receiver selected', v_name || ' is the receiver for this month in ' || g.name || '.', 'success');
  perform public.write_audit('chit.draw_confirmed','chit_cycle',d.cycle_id,null,jsonb_build_object('draw_id',d.id));
  return v_res;
end $$;

create or replace function public.chit_redraw(p_draw_id uuid, p_reason text, p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare d public.chit_draws; g public.chit_groups; v_used integer;
begin
  perform public.assert_permission('chit','redraw');
  if length(coalesce(trim(p_reason),'')) < 5 then raise exception 'Give a reason for the redraw'; end if;
  select * into d from public.chit_draws where id = p_draw_id for update;
  if not found or d.status <> 'drawn' then raise exception 'Only a provisional (unconfirmed) draw can be redrawn'; end if;
  select g2.* into g from public.chit_cycles c join public.chit_groups g2 on g2.id = c.group_id where c.id = d.cycle_id;
  select count(*) into v_used from public.chit_draws where cycle_id = d.cycle_id and status = 'voided';
  if v_used >= g.max_redraws then raise exception 'Redraw limit (%) reached', g.max_redraws; end if;
  update public.chit_draws set status='voided', voided_reason=p_reason where id = d.id;
  perform public.write_audit('chit.redraw','chit_cycle',d.cycle_id,null,jsonb_build_object('voided',d.id,'reason',p_reason));
  return public.chit_spin_internal(d.cycle_id, p_idempotency_key);
end $$;

create or replace function public.chit_select_receiver_manual(
  p_cycle_id uuid, p_member_id uuid, p_reason text, p_override boolean default false)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare g public.chit_groups; e record; v_comm bigint; v_res jsonb; v_draw uuid;
begin
  perform public.assert_permission('chit','select');
  if length(coalesce(trim(p_reason),'')) < 10 then raise exception 'Write a clear reason (at least 10 characters)'; end if;
  select g2.* into g from public.chit_cycles c join public.chit_groups g2 on g2.id = c.group_id where c.id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if exists (select 1 from public.chit_draws where cycle_id = p_cycle_id and status in ('drawn','confirmed')) then
    raise exception 'A receiver is already selected for this cycle';
  end if;
  select * into e from public.chit_eligible_members(p_cycle_id) x where x.member_id = p_member_id;
  if not found then raise exception 'That member is not in this chit group'; end if;
  if not e.eligible then
    if not p_override then raise exception 'Not eligible: %. Use override to continue.', e.reason; end if;
    perform public.assert_permission('chit','override');
  end if;
  v_comm := (g.pot_paise * g.commission_bp) / 10000;
  insert into public.chit_draws (cycle_id, method, status, winner_member_id, reason, was_override, drawn_by, confirmed_by, confirmed_at)
  values (p_cycle_id, 'manual', 'confirmed', p_member_id, p_reason, not e.eligible, auth.uid(), auth.uid(), now())
  returning id into v_draw;
  v_res := public.chit_declare_winner(p_cycle_id, p_member_id, v_comm);
  perform public.chit_notify_group(g.id, 'Chit receiver selected',
          e.full_name || ' was selected as receiver for this month in ' || g.name || '.', 'success');
  perform public.write_audit('chit.manual_receiver','chit_cycle',p_cycle_id,null,
          jsonb_build_object('draw_id',v_draw,'member',p_member_id,'override',not e.eligible,'reason',p_reason));
  return v_res || jsonb_build_object('draw_id', v_draw);
end $$;

-- E. Push notifications: devices and preferences ------------------------------
create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles (id) on delete cascade,
  endpoint text not null unique, p256dh text not null, auth_key text not null,
  user_agent text, created_at timestamptz not null default now(),
  last_success_at timestamptz, last_error text, revoked_at timestamptz
);
create index if not exists push_subscriptions_profile_idx on public.push_subscriptions (profile_id) where revoked_at is null;
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from public, anon, authenticated;

create table if not exists public.notification_prefs (
  profile_id uuid primary key references public.profiles (id) on delete cascade,
  push_enabled boolean not null default true
);
alter table public.notification_prefs enable row level security;
revoke all on public.notification_prefs from public, anon, authenticated;

create or replace function public.register_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_user_agent text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  insert into public.push_subscriptions (profile_id, endpoint, p256dh, auth_key, user_agent)
  values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_user_agent, 300))
  on conflict (endpoint) do update
    set profile_id = auth.uid(), p256dh = excluded.p256dh, auth_key = excluded.auth_key,
        user_agent = excluded.user_agent, revoked_at = null, last_error = null;
  insert into public.notification_prefs (profile_id, push_enabled) values (auth.uid(), true)
  on conflict (profile_id) do update set push_enabled = true;
end $$;

create or replace function public.unregister_push_subscription(p_endpoint text)
returns void language sql security definer set search_path = public, pg_temp as $$
  update public.push_subscriptions set revoked_at = now() where endpoint = p_endpoint and profile_id = auth.uid();
$$;

create or replace function public.set_push_enabled(p_enabled boolean)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.notification_prefs (profile_id, push_enabled) values (auth.uid(), p_enabled)
  on conflict (profile_id) do update set push_enabled = excluded.push_enabled;
$$;

create or replace function public.my_push_status()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'enabled', coalesce((select push_enabled from public.notification_prefs where profile_id = auth.uid()), true),
    'devices', (select count(*) from public.push_subscriptions where profile_id = auth.uid() and revoked_at is null));
$$;

-- F. Access (block 08 is default-deny) ----------------------------------------
revoke all on function
  public.admin_apply_template(uuid,text),
  public.chit_create_group(text,integer,integer,bigint,integer,smallint,smallint,text,boolean,smallint,date),
  public.chit_enroll_member(uuid,uuid,integer),
  public.chit_schedule_cycles(uuid),
  public.my_chit_dues(),
  public.chit_daily_job(),
  public.chit_notify_group(uuid,text,text,text),
  public.chit_eligible_members(uuid),
  public.chit_group_detail(uuid),
  public.chit_spin_internal(uuid,text),
  public.chit_run_spin(uuid,text),
  public.chit_confirm_draw(uuid),
  public.chit_redraw(uuid,text,text),
  public.chit_select_receiver_manual(uuid,uuid,text,boolean),
  public.register_push_subscription(text,text,text,text),
  public.unregister_push_subscription(text),
  public.set_push_enabled(boolean),
  public.my_push_status()
  from public, anon, authenticated;

grant execute on function
  public.admin_apply_template(uuid,text),
  public.chit_create_group(text,integer,integer,bigint,integer,smallint,smallint,text,boolean,smallint,date),
  public.chit_enroll_member(uuid,uuid,integer),
  public.chit_schedule_cycles(uuid),
  public.my_chit_dues(),
  public.chit_eligible_members(uuid),
  public.chit_group_detail(uuid),
  public.chit_run_spin(uuid,text),
  public.chit_confirm_draw(uuid),
  public.chit_redraw(uuid,text,text),
  public.chit_select_receiver_manual(uuid,uuid,text,boolean),
  public.register_push_subscription(text,text,text,text),
  public.unregister_push_subscription(text),
  public.set_push_enabled(boolean),
  public.my_push_status()
  to authenticated;


-- -----------------------------------------------------------------------------
-- SECTION FROM: 14_dashboard_reports_analytics.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 14_dashboard_reports_analytics.sql
-- Run after 01-13.
-- Covers: super_admin_overview(period), fund_balances(), analytics_overview(),
--         reports_catalog(), run_report(). Every total reconciles to the ledger.
-- =============================================================================

-- A. Ledger fund pool balances -------------------------------------------------
create or replace function public.fund_balances()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_chit       bigint := 0;
  v_emergency  bigint := 0;
  v_zythuna    bigint := 0;
  v_bank       bigint := 0;
  v_fee        bigint := 0;
  v_expense    bigint := 0;
  v_wallets    jsonb;
begin
  if public.current_role_name() not in ('super_admin', 'admin', 'reviewer') then
    raise exception 'Permission denied' using errcode = '42501';
  end if;

  select coalesce(public.account_balance(id), 0) into v_chit from public.accounts where code = 'FUND-CHIT';
  select coalesce(public.account_balance(id), 0) into v_emergency from public.accounts where code = 'FUND-EMERGENCY';
  select coalesce(public.account_balance(id), 0) into v_zythuna from public.accounts where code = 'FUND-ZYTHUNA';
  select coalesce(public.account_balance(id), 0) into v_bank from public.accounts where code = 'SYS-BANK';
  select coalesce(public.account_balance(id), 0) into v_fee from public.accounts where code = 'SYS-FEE-INCOME';
  select coalesce(public.account_balance(id), 0) into v_expense from public.accounts where code = 'SYS-EXPENSE';
  v_wallets := public.kpi_wallets();

  return jsonb_build_object(
    'chit_paise',      coalesce(v_chit, 0),
    'emergency_paise', coalesce(v_emergency, 0),
    'zythuna_paise',   coalesce(v_zythuna, 0),
    'bank_paise',      coalesce(v_bank, 0),
    'fee_income_paise',coalesce(v_fee, 0),
    'expense_paise',   coalesce(v_expense, 0),
    'wallet_available_paise', coalesce((v_wallets ->> 'available_paise')::bigint, 0),
    'wallet_pending_paise',   coalesce((v_wallets ->> 'pending_paise')::bigint, 0),
    'wallet_locked_paise',    coalesce((v_wallets ->> 'locked_paise')::bigint, 0),
    'total_pool_paise', coalesce(v_chit, 0) + coalesce(v_emergency, 0) + coalesce(v_zythuna, 0)
                        + coalesce((v_wallets ->> 'available_paise')::bigint, 0)
  );
end $$;

-- B. Super Admin Dashboard overview with real prior-period comparisons ---------
create or replace function public.super_admin_overview(p_period text default '30D')
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_days         integer := case upper(coalesce(p_period, '30D'))
                              when '7D' then 7
                              when '90D' then 90
                              when '12M' then 365
                              else 30
                            end;
  v_now          timestamptz := now();
  v_start        timestamptz;
  v_prev_start   timestamptz;
  v_members_now  bigint;
  v_members_prev bigint;
  v_pending_members bigint;
  v_coll_now     bigint;
  v_coll_prev    bigint;
  v_exp_now      bigint;
  v_exp_prev     bigint;
  v_disb_now     bigint;
  v_wallet_now   bigint;
  v_approvals    jsonb;
  v_funds        jsonb;
  v_series       jsonb;
  v_weekdays     jsonb;
  v_due_count    bigint;
  v_paid_count   bigint;
  v_efficiency   integer;
begin
  if public.current_role_name() not in ('super_admin', 'admin', 'reviewer') then
    raise exception 'Permission denied' using errcode = '42501';
  end if;

  v_start := v_now - make_interval(days => v_days);
  v_prev_start := v_start - make_interval(days => v_days);

  select count(*) into v_members_now
    from public.members where deleted_at is null and approval_status = 'approved';
  select count(*) into v_members_prev
    from public.members where deleted_at is null and approval_status = 'approved' and joined_at < v_start;
  select count(*) into v_pending_members
    from public.members where deleted_at is null and approval_status = 'pending';

  select coalesce(sum(amount_paise), 0) into v_coll_now
    from public.transaction_meta
   where status = 'completed' and direction = 'in' and created_at >= v_start;
  select coalesce(sum(amount_paise), 0) into v_coll_prev
    from public.transaction_meta
   where status = 'completed' and direction = 'in' and created_at >= v_prev_start and created_at < v_start;

  select coalesce(sum(amount_paise), 0) into v_disb_now
    from public.transaction_meta
   where status = 'completed' and direction = 'out' and created_at >= v_start;

  select coalesce(sum(amount_paise), 0) into v_exp_now
    from public.expenses
   where deleted_at is null and status = 'paid' and created_at >= v_start;
  select coalesce(sum(amount_paise), 0) into v_exp_prev
    from public.expenses
   where deleted_at is null and status = 'paid' and created_at >= v_prev_start and created_at < v_start;

  v_funds := public.fund_balances();
  v_wallet_now := coalesce((v_funds ->> 'wallet_available_paise')::bigint, 0)
                + coalesce((v_funds ->> 'wallet_pending_paise')::bigint, 0)
                + coalesce((v_funds ->> 'wallet_locked_paise')::bigint, 0);

  v_approvals := public.kpi_approvals();

  if v_days <= 30 then
    select coalesce(jsonb_agg(jsonb_build_object(
      'bucket', to_char(d::date, 'DD Mon'),
      'inflow_paise', coalesce(s.inflow_paise, 0),
      'outflow_paise', coalesce(s.outflow_paise, 0)
    ) order by d), '[]'::jsonb)
    into v_series
    from generate_series(date_trunc('day', v_start), date_trunc('day', v_now), interval '1 day') d
    left join (
      select date_trunc('day', created_at) as b,
             sum(amount_paise) filter (where direction = 'in') as inflow_paise,
             sum(amount_paise) filter (where direction = 'out') as outflow_paise
        from public.transaction_meta
       where status = 'completed' and created_at >= v_start
       group by 1
    ) s on s.b = d;
  else
    select coalesce(jsonb_agg(jsonb_build_object(
      'bucket', to_char(d::date, 'Mon YY'),
      'inflow_paise', coalesce(s.inflow_paise, 0),
      'outflow_paise', coalesce(s.outflow_paise, 0)
    ) order by d), '[]'::jsonb)
    into v_series
    from generate_series(date_trunc('month', v_start), date_trunc('month', v_now), interval '1 month') d
    left join (
      select date_trunc('month', created_at) as b,
             sum(amount_paise) filter (where direction = 'in') as inflow_paise,
             sum(amount_paise) filter (where direction = 'out') as outflow_paise
        from public.transaction_meta
       where status = 'completed' and created_at >= v_start
       group by 1
    ) s on s.b = d;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'day', w.label,
    'amount', coalesce(t.amount_rupees, 0),
    'count', coalesce(t.tx_count, 0)
  ) order by w.dow), '[]'::jsonb)
  into v_weekdays
  from (values (0,'Sun'),(1,'Mon'),(2,'Tue'),(3,'Wed'),(4,'Thu'),(5,'Fri'),(6,'Sat')) as w(dow, label)
  left join (
    select extract(dow from (created_at at time zone 'Asia/Kolkata'))::int as dow,
           round(sum(amount_paise) / 100.0)::bigint as amount_rupees,
           count(*) as tx_count
      from public.transaction_meta
     where status = 'completed' and created_at >= v_start
     group by 1
  ) t on t.dow = w.dow;

  select count(*), count(*) filter (where status = 'paid')
    into v_due_count, v_paid_count
    from public.chit_installments
   where due_date >= v_start::date;
  v_efficiency := case when v_due_count > 0 then round((v_paid_count::numeric / v_due_count) * 100)::int else 100 end;

  return jsonb_build_object(
    'period', upper(coalesce(p_period, '30D')),
    'members', jsonb_build_object('current', v_members_now, 'previous', v_members_prev, 'pending', v_pending_members),
    'collections', jsonb_build_object('current_paise', v_coll_now, 'previous_paise', v_coll_prev),
    'disbursals', jsonb_build_object('current_paise', v_disb_now),
    'expenses', jsonb_build_object('current_paise', v_exp_now, 'previous_paise', v_exp_prev),
    'wallet_custody_paise', v_wallet_now,
    'approvals', v_approvals,
    'funds', v_funds,
    'series', v_series,
    'weekdays', v_weekdays,
    'collection_efficiency_pct', v_efficiency,
    'efficiency_paid', v_paid_count,
    'efficiency_total', v_due_count
  );
end $$;

-- C. Analytics page RPC --------------------------------------------------------
create or replace function public.analytics_overview(
  p_period text default '30D',
  p_module text default null
)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_days             integer := case upper(coalesce(p_period, '30D'))
                                  when '7D' then 7 when '90D' then 90 when '12M' then 365 else 30 end;
  v_start            timestamptz := now() - make_interval(days => v_days);
  v_active_members   bigint;
  v_contributors     bigint;
  v_lapsed           bigint;
  v_inflow_paise     bigint;
  v_outflow_paise    bigint;
  v_avg_contrib      bigint;
  v_retention_pct    numeric;
  v_modules          jsonb;
  v_series           jsonb;
  v_ops              jsonb;
begin
  if public.current_role_name() not in ('super_admin', 'admin', 'reviewer') then
    raise exception 'Permission denied' using errcode = '42501';
  end if;

  select count(*) into v_active_members
    from public.members where deleted_at is null and approval_status = 'approved';

  select count(distinct member_id), coalesce(sum(amount_paise), 0)
    into v_contributors, v_inflow_paise
    from public.transaction_meta
   where status = 'completed' and direction = 'in'
     and created_at >= v_start
     and (p_module is null or module = p_module);

  select coalesce(sum(amount_paise), 0) into v_outflow_paise
    from public.transaction_meta
   where status = 'completed' and direction = 'out'
     and created_at >= v_start
     and (p_module is null or module = p_module);

  select count(*) into v_lapsed
    from public.members m
   where m.deleted_at is null and m.approval_status = 'approved'
     and not exists (
       select 1 from public.transaction_meta tm
        where tm.member_id = m.id and tm.status = 'completed' and tm.direction = 'in'
          and tm.created_at >= now() - interval '60 days'
     );

  v_avg_contrib := case when v_contributors > 0 then v_inflow_paise / v_contributors else 0 end;
  v_retention_pct := case when v_active_members > 0
    then round(((v_active_members - v_lapsed)::numeric / v_active_members) * 100, 1)
    else 100 end;

  select coalesce(jsonb_agg(jsonb_build_object(
    'module', m.mod_key,
    'label', m.label,
    'members', coalesce(x.mem_count, 0),
    'inflow_paise', coalesce(x.in_paise, 0),
    'outflow_paise', coalesce(x.out_paise, 0),
    'tx_count', coalesce(x.tx_count, 0)
  )), '[]'::jsonb)
  into v_modules
  from (values
    ('chit', 'Chit fund'),
    ('zythuna', 'Zytuna fund'),
    ('wallet', 'Wallets'),
    ('emergency', 'Emergency fund'),
    ('expenses', 'Expenses')
  ) as m(mod_key, label)
  left join (
    select tm.module,
           count(distinct tm.member_id) as mem_count,
           coalesce(sum(tm.amount_paise) filter (where tm.direction = 'in'), 0) as in_paise,
           coalesce(sum(tm.amount_paise) filter (where tm.direction = 'out'), 0) as out_paise,
           count(*) as tx_count
      from public.transaction_meta tm
     where tm.status = 'completed' and tm.created_at >= v_start
     group by tm.module
  ) x on x.module = m.mod_key;

  select coalesce(jsonb_agg(jsonb_build_object(
    'bucket', to_char(bucket, 'Mon YY'),
    'inflow_paise', inflow_paise,
    'outflow_paise', outflow_paise
  ) order by bucket), '[]'::jsonb)
  into v_series
  from public.series_inflow_outflow(p_module, case when v_days <= 30 then 'day' else 'month' end);

  select jsonb_build_object(
    'pending_approvals', (select count(*) from public.transaction_meta where status = 'pending'),
    'avg_approval_hours', coalesce((
      select round(avg(extract(epoch from (decided_at - created_at)) / 3600)::numeric, 1)
        from public.transaction_meta where decided_at is not null and created_at >= v_start
    ), 0),
    'void_count', (select count(*) from public.transaction_meta where status = 'reversed' and created_at >= v_start),
    'overdue_installments', (select count(*) from public.chit_installments where status = 'overdue')
  ) into v_ops;

  return jsonb_build_object(
    'period', upper(coalesce(p_period, '30D')),
    'active_members', v_active_members,
    'contributors', v_contributors,
    'lapsed_members', v_lapsed,
    'retention_pct', v_retention_pct,
    'inflow_paise', v_inflow_paise,
    'outflow_paise', v_outflow_paise,
    'avg_contribution_paise', v_avg_contrib,
    'modules', v_modules,
    'series', v_series,
    'operations', v_ops
  );
end $$;

-- D. Reports catalogue + ledger-reconciled report runner ----------------------
create or replace function public.reports_catalog()
returns jsonb language sql stable security definer set search_path = public, pg_temp
as $$
  select jsonb_build_array(
    jsonb_build_object('code','trial_balance','title','Ledger Trial Balance','module','transactions','description','Account-by-account debit, credit, and net balance reconciled to zero.'),
    jsonb_build_object('code','fund_summary','title','Fund Pool Summary','module','zythuna','description','Live pool balances for Chit, Emergency, Zytuna, and Wallet custody.'),
    jsonb_build_object('code','member_wallets','title','Member Wallet Register','module','wallets','description','Available, pending, locked, and withdrawn balances per member.'),
    jsonb_build_object('code','chit_cycles','title','Chit Cycle & Draw Reconciliation','module','chit','description','Pots, payouts, commissions, dividends, and overdue installments.'),
    jsonb_build_object('code','emergency_loans','title','Emergency Loan Book','module','emergency','description','Active, repaid, and overdue emergency loans and pool liquidity.'),
    jsonb_build_object('code','expense_ledger','title','Expense Budget vs Actual','module','expenses','description','Paid and approved operating expenses compared to category budgets.')
  );
$$;

create or replace function public.run_report(
  p_code   text,
  p_from   date default null,
  p_to     date default null,
  p_module text default null
)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_from   timestamptz := coalesce(p_from::timestamptz, '1970-01-01'::timestamptz);
  v_to     timestamptz := coalesce((p_to + 1)::timestamptz, now() + interval '1 day');
  v_rows   jsonb := '[]'::jsonb;
  v_cols   text[] := '{}';
  v_totals jsonb := '{}'::jsonb;
begin
  perform public.assert_permission('reports', 'view');

  if coalesce(trim(p_code), '') = '' or p_code not in (
    'trial_balance', 'fund_summary', 'member_wallets',
    'chit_cycles', 'emergency_loans', 'expense_ledger'
  ) then
    raise exception 'Unknown report code %', coalesce(p_code, '<empty>') using errcode = '22023';
  end if;

  if p_from is not null and p_to is not null then
    if p_from > p_to then
      raise exception 'Start date must be on or before end date' using errcode = '22023';
    end if;
    if (p_to - p_from) > 1827 then
      raise exception 'Date range cannot exceed 5 years (1827 days)' using errcode = '22023';
    end if;
  end if;

  case p_code
    when 'trial_balance' then
      v_cols := array['Code','Account','Kind','Normal','Debits (â‚¹)','Credits (â‚¹)','Net Balance (â‚¹)'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'code', a.code,
        'account', a.name,
        'kind', a.kind,
        'normal', a.normal_balance,
        'debits_paise', coalesce(sum(e.debit_paise), 0),
        'credits_paise', coalesce(sum(e.credit_paise), 0),
        'balance_paise', case a.normal_balance
          when 'debit' then coalesce(sum(e.debit_paise) - sum(e.credit_paise), 0)
          else coalesce(sum(e.credit_paise) - sum(e.debit_paise), 0) end
      ) order by a.code), '[]'::jsonb)
      into v_rows
      from public.accounts a
      left join public.ledger_entries e on e.account_id = a.id
        and e.created_at >= v_from and e.created_at < v_to
      where a.is_system or p_module is null or a.module = p_module
      group by a.id, a.code, a.name, a.kind, a.normal_balance;

      select jsonb_build_object(
        'debit_total_paise', coalesce(sum(debit_paise), 0),
        'credit_total_paise', coalesce(sum(credit_paise), 0),
        'balanced', coalesce(sum(debit_paise), 0) = coalesce(sum(credit_paise), 0)
      ) into v_totals from public.ledger_entries where created_at >= v_from and created_at < v_to;

    when 'fund_summary' then
      v_cols := array['Fund / Account','Code','Balance (â‚¹)','Completed Txns','Inflow (â‚¹)','Outflow (â‚¹)'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'name', a.name,
        'code', a.code,
        'balance_paise', coalesce(public.account_balance(a.id), 0),
        'tx_count', coalesce(t.cnt, 0),
        'inflow_paise', coalesce(t.in_paise, 0),
        'outflow_paise', coalesce(t.out_paise, 0)
      ) order by a.code), '[]'::jsonb)
      into v_rows
      from public.accounts a
      left join (
        select tm.module,
               count(*) as cnt,
               coalesce(sum(tm.amount_paise) filter (where tm.direction = 'in'), 0) as in_paise,
               coalesce(sum(tm.amount_paise) filter (where tm.direction = 'out'), 0) as out_paise
          from public.transaction_meta tm
         where tm.status = 'completed' and tm.created_at >= v_from and tm.created_at < v_to
         group by tm.module
      ) t on t.module = a.module
      where a.is_system;
      v_totals := public.fund_balances();

    when 'member_wallets' then
      v_cols := array['Member No','Member','Available (â‚¹)','Pending (â‚¹)','Locked (â‚¹)','Withdrawn (â‚¹)','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'member_number', m.member_number,
        'member', w.full_name,
        'available_paise', w.available_paise,
        'pending_paise', w.pending_paise,
        'locked_paise', w.locked_paise,
        'withdrawn_paise', w.withdrawn_paise,
        'status', w.wallet_status
      ) order by w.full_name), '[]'::jsonb)
      into v_rows
      from public.wallet_accounts w
      join public.members m on m.id = w.member_id;
      v_totals := public.kpi_wallets();

    when 'chit_cycles' then
      v_cols := array['Group','Cycle','Due Date','Winner','Pot (â‚¹)','Payout (â‚¹)','Commission (â‚¹)','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'group', g.name,
        'cycle_no', c.cycle_no,
        'due_date', c.due_date,
        'winner', coalesce(wm.full_name, 'â€”'),
        'pot_paise', g.pot_paise,
        'payout_paise', coalesce(c.payout_paise, 0),
        'commission_paise', coalesce(c.commission_paise, 0),
        'status', c.status
      ) order by g.name, c.cycle_no), '[]'::jsonb)
      into v_rows
      from public.chit_cycles c
      join public.chit_groups g on g.id = c.group_id and g.deleted_at is null
      left join public.members wm on wm.id = c.winner_member_id
      where c.due_date >= v_from::date and c.due_date < v_to::date;
      v_totals := public.kpi_chit();

    when 'emergency_loans' then
      v_cols := array['Member','Principal (â‚¹)','Outstanding (â‚¹)','Term (mo)','Due Date','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'member', m.full_name,
        'principal_paise', l.principal_paise,
        'outstanding_paise', l.outstanding_paise,
        'term_months', l.term_months,
        'due_date', l.due_date,
        'status', l.status
      ) order by l.created_at desc), '[]'::jsonb)
      into v_rows
      from public.emergency_loans l
      join public.members m on m.id = l.member_id;
      v_totals := public.kpi_emergency();

    when 'expense_ledger' then
      v_cols := array['Reference','Category','Vendor','Date','Amount (â‚¹)','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'reference', e.reference,
        'category', ec.name,
        'vendor', coalesce(e.vendor, 'â€”'),
        'expense_date', e.expense_date,
        'amount_paise', e.amount_paise,
        'status', e.status
      ) order by e.expense_date desc), '[]'::jsonb)
      into v_rows
      from public.expenses e
      join public.expense_categories ec on ec.id = e.category_id
      where e.deleted_at is null
        and e.expense_date >= v_from::date and e.expense_date < v_to::date;
      v_totals := public.kpi_expenses('month');

    else
      raise exception 'Unknown report code %', p_code using errcode = '22023';
  end case;

  return jsonb_build_object(
    'code', p_code,
    'columns', to_jsonb(v_cols),
    'rows', v_rows,
    'totals', v_totals,
    'generated_at', now()
  );
end $$;

-- Grants (default-deny in block 08) ---------------------------------------------
revoke all on function
  public.fund_balances(),
  public.super_admin_overview(text),
  public.analytics_overview(text, text),
  public.reports_catalog(),
  public.run_report(text, date, date, text)
  from public, anon, authenticated;

grant execute on function
  public.fund_balances(),
  public.super_admin_overview(text),
  public.analytics_overview(text, text),
  public.reports_catalog(),
  public.run_report(text, date, date, text)
  to authenticated;


-- -----------------------------------------------------------------------------
-- SECTION FROM: 15_notifications_settings_audit.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 15_notifications_settings_audit.sql
-- Run after 01-14.
-- Covers: Notifications inbox/templates/broadcast, versioned & audited settings,
--         Audit log explorer, Member detail drawer bundle, CSV import_jobs,
--         Wallet freeze/unfreeze, Expense budgets.
-- =============================================================================

-- A. Notification templates & inbox / broadcast RPCs ---------------------------
create table if not exists public.notification_templates (
  code       text primary key,
  name       text not null,
  title      text not null,
  body       text not null,
  kind       text not null default 'info' check (kind in ('info','warning','success','error')),
  channel    text not null default 'in_app_and_push',
  updated_at timestamptz not null default now()
);
alter table public.notification_templates enable row level security;
drop policy if exists ref_read_notif_templates on public.notification_templates;
create policy ref_read_notif_templates on public.notification_templates
  for select to authenticated using (true);
revoke all on public.notification_templates from public, anon, authenticated;
grant select on public.notification_templates to authenticated;

insert into public.notification_templates (code, name, title, body, kind) values
  ('chit_d3',         'Chit due in 3 days',   'Chit payment reminder',     'Your monthly chit installment is due in 3 days.', 'info'),
  ('chit_d0',         'Chit due today',       'Chit payment due today',    'Your monthly chit installment is due today before midnight IST.', 'warning'),
  ('chit_expired',    'Chit expired',         'Chit payment expired',      'Your chit installment passed the due date and is marked expired.', 'error'),
  ('payment_verified','Payment verified',     'Payment verified',          'Your payment has been verified and credited.', 'success'),
  ('member_approved', 'Membership approved',  'Membership approved',       'Your Zytuna Knowledge Club membership is now active.', 'success')
on conflict (code) do nothing;

-- Fix notifications update policy so members can mark member_id notifications as read
drop policy if exists own_notifications_update on public.notifications;
create policy own_notifications_update on public.notifications
  for update to authenticated
  using (profile_id = auth.uid() or member_id = public.current_member_id() or public.current_role_name() in ('super_admin','admin'))
  with check (profile_id = auth.uid() or member_id = public.current_member_id() or public.current_role_name() in ('super_admin','admin'));

create or replace function public.notifications_inbox(
  p_limit       integer default 50,
  p_offset      integer default 0,
  p_unread_only boolean default false
)
returns table (
  id uuid,
  title text,
  body text,
  kind text,
  read_at timestamptz,
  created_at timestamptz,
  member_id uuid,
  member_name text,
  total_count bigint,
  unread_count bigint
)
language sql stable security definer set search_path = public, pg_temp
as $$
  with scoped as (
    select n.*, m.full_name as member_name
      from public.notifications n
      left join public.members m on m.id = n.member_id
     where (
       public.current_role_name() in ('super_admin', 'admin')
       or n.profile_id = auth.uid()
       or n.member_id = public.current_member_id()
     )
  )
  select s.id, s.title, s.body, s.kind, s.read_at, s.created_at, s.member_id, s.member_name,
         count(*) over () as total_count,
         (select count(*) from scoped u where u.read_at is null) as unread_count
    from scoped s
   where (not p_unread_only or s.read_at is null)
   order by s.created_at desc
   limit greatest(1, least(coalesce(p_limit, 50), 100))
   offset greatest(coalesce(p_offset, 0), 0);
$$;

create or replace function public.notification_mark_read(p_id uuid default null)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_n integer;
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  update public.notifications
     set read_at = now()
   where read_at is null
     and (p_id is null or id = p_id)
     and (
       profile_id = auth.uid()
       or member_id = public.current_member_id()
       or public.current_role_name() in ('super_admin', 'admin')
     );
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function public.notification_broadcast(
  p_title      text,
  p_body       text,
  p_kind       text default 'info',
  p_audience   text default 'all_members',
  p_member_ids uuid[] default null
)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_n integer := 0;
begin
  perform public.assert_permission('notifications', 'view');
  if coalesce(trim(p_title), '') = '' then raise exception 'Title is required'; end if;
  if p_kind not in ('info','warning','success','error') then raise exception 'Invalid kind'; end if;

  if p_audience = 'selected' and coalesce(array_length(p_member_ids, 1), 0) > 0 then
    insert into public.notifications (member_id, title, body, kind)
    select m.id, trim(p_title), nullif(trim(p_body), ''), p_kind
      from public.members m
     where m.id = any(p_member_ids) and m.deleted_at is null;
    get diagnostics v_n = row_count;
  elsif p_audience = 'staff' then
    insert into public.notifications (profile_id, title, body, kind)
    select p.id, trim(p_title), nullif(trim(p_body), ''), p_kind
      from public.profiles p
     where p.role in ('super_admin','admin','reviewer') and p.status = 'active';
    get diagnostics v_n = row_count;
  else
    insert into public.notifications (member_id, title, body, kind)
    select m.id, trim(p_title), nullif(trim(p_body), ''), p_kind
      from public.members m
     where m.deleted_at is null and m.approval_status = 'approved' and m.status = 'active';
    get diagnostics v_n = row_count;
  end if;

  perform public.write_audit('notification.broadcast', 'notification', null, null,
    jsonb_build_object('title', trim(p_title), 'audience', p_audience, 'recipients', v_n));
  return v_n;
end $$;

-- B. Settings (versioned & audited) --------------------------------------------
create or replace function public.settings_list()
returns table (key text, value text, description text, updated_at timestamptz)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('settings', 'view');
  return query
  select s.key, s.value, s.description, s.updated_at
    from public.platform_settings s
   order by s.key;
end $$;

create or replace function public.settings_update(p_updates jsonb)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_kv     record;
  v_before jsonb;
  v_count  integer := 0;
begin
  perform public.assert_permission('settings', 'edit');
  if p_updates is null or jsonb_typeof(p_updates) <> 'object' then
    raise exception 'Updates must be a JSON object' using errcode = '22023';
  end if;

  select jsonb_object_agg(key, value) into v_before from public.platform_settings;

  for v_kv in select key, value from jsonb_each_text(p_updates) loop
    insert into public.platform_settings (key, value, updated_at)
    values (v_kv.key, v_kv.value, now())
    on conflict (key) do update set value = excluded.value, updated_at = now();
    v_count := v_count + 1;
  end loop;

  perform public.write_audit('settings.updated', 'platform_settings', null, v_before, p_updates);
  return v_count;
end $$;

-- C. Audit log explorer --------------------------------------------------------
create or replace function public.audit_log_list(
  p_action      text default null,
  p_entity_type text default null,
  p_search      text default null,
  p_from        date default null,
  p_to          date default null,
  p_limit       integer default 25,
  p_offset      integer default 0
)
returns table (
  id          uuid,
  actor_id    uuid,
  actor_name  text,
  actor_email text,
  action      text,
  entity_type text,
  entity_id   uuid,
  before      jsonb,
  after       jsonb,
  created_at  timestamptz,
  total_count bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_q text := nullif(trim(coalesce(p_search, '')), '');
begin
  perform public.assert_permission('audit', 'view');
  return query
  select a.id,
         a.actor_id,
         coalesce(p.full_name, 'System') as actor_name,
         p.email as actor_email,
         a.action,
         a.entity_type,
         a.entity_id,
         a.before,
         a.after,
         a.created_at,
         count(*) over () as total_count
    from public.audit_logs a
    left join public.profiles p on p.id = a.actor_id
   where (p_action is null or p_action = '' or a.action ilike '%' || p_action || '%')
     and (p_entity_type is null or p_entity_type = '' or a.entity_type = p_entity_type)
     and (p_from is null or a.created_at >= p_from::timestamptz)
     and (p_to is null or a.created_at < (p_to + 1)::timestamptz)
     and (
       v_q is null
       or a.action ilike '%' || v_q || '%'
       or coalesce(a.entity_type, '') ilike '%' || v_q || '%'
       or coalesce(p.full_name, '') ilike '%' || v_q || '%'
       or coalesce(p.email, '') ilike '%' || v_q || '%'
     )
   order by a.created_at desc
   limit greatest(1, least(coalesce(p_limit, 25), 100))
   offset greatest(coalesce(p_offset, 0), 0);
end $$;

-- D. Member detail drawer bundle & CSV import ----------------------------------
create or replace function public.member_detail_bundle(p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_wallet jsonb;
begin
  if p_member_id is distinct from public.current_member_id() then
    perform public.assert_permission('members', 'view');
  end if;

  select to_jsonb(w.*) into v_wallet from public.wallet_accounts w where w.member_id = p_member_id;

  return jsonb_build_object(
    'wallet', coalesce(v_wallet, jsonb_build_object('available_paise', 0, 'pending_paise', 0, 'locked_paise', 0, 'withdrawn_paise', 0, 'wallet_status', 'active')),
    'chit_groups', coalesce((
      select jsonb_agg(jsonb_build_object(
        'group_id', g.id, 'group_name', g.name, 'ticket_no', cm.ticket_no,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no, 'status', cm.status
      ))
      from public.chit_members cm join public.chit_groups g on g.id = cm.group_id
      where cm.member_id = p_member_id
    ), '[]'::jsonb),
    'emergency_loans', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', l.id, 'principal_paise', l.principal_paise, 'outstanding_paise', l.outstanding_paise,
        'status', l.status, 'due_date', l.due_date
      ) order by l.created_at desc)
      from public.emergency_loans l where l.member_id = p_member_id
    ), '[]'::jsonb),
    'zythuna_total_paise', coalesce((
      select sum(amount_paise) from public.zf_contributions where member_id = p_member_id and status = 'verified'
    ), 0),
    'transactions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'transaction_id', tm.transaction_id, 'reference', lt.reference, 'category', c.name,
        'direction', tm.direction, 'amount_paise', tm.amount_paise, 'status', tm.status,
        'created_at', tm.created_at
      ) order by tm.created_at desc)
      from public.transaction_meta tm
      join public.ledger_transactions lt on lt.id = tm.transaction_id
      join public.transaction_categories c on c.id = tm.category_id
      where tm.member_id = p_member_id
      limit 25
    ), '[]'::jsonb),
    'bank_accounts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', b.id, 'bank_name', b.bank_name, 'account_last4', b.account_last4,
        'ifsc', b.ifsc, 'is_primary', b.is_primary, 'verified', b.verified
      ) order by b.is_primary desc, b.created_at desc)
      from public.member_bank_accounts b where b.member_id = p_member_id and b.deleted_at is null
    ), '[]'::jsonb),
    'activity', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id, 'action', a.action, 'created_at', a.created_at, 'after', a.after
      ) order by a.created_at desc)
      from public.audit_logs a where a.entity_id = p_member_id
      limit 20
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.member_import_batch(p_file_name text, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_row    jsonb;
  v_ok     integer := 0;
  v_fail   integer := 0;
  v_total  integer := 0;
  v_errors jsonb := '[]'::jsonb;
  v_name   text;
  v_email  text;
  v_phone  text;
  v_job_id uuid;
begin
  perform public.assert_permission('members', 'edit');
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'Rows must be a JSON array' using errcode = '22023';
  end if;

  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_total := v_total + 1;
    v_name  := nullif(trim(coalesce(v_row ->> 'full_name', '')), '');
    v_email := nullif(lower(trim(coalesce(v_row ->> 'email', ''))), '');
    v_phone := nullif(trim(coalesce(v_row ->> 'phone', '')), '');

    if v_name is null then
      v_fail := v_fail + 1;
      v_errors := v_errors || jsonb_build_object('row', v_total, 'error', 'Missing full_name');
      continue;
    end if;

    begin
      insert into public.members (full_name, email, phone, status, approval_status, member_number, approved_by, approved_at)
      values (v_name, v_email, v_phone, 'active', 'approved', 'ZKC-' || nextval('public.member_number_seq'), auth.uid(), now());
      v_ok := v_ok + 1;
    exception when others then
      v_fail := v_fail + 1;
      v_errors := v_errors || jsonb_build_object('row', v_total, 'email', v_email, 'error', SQLERRM);
    end;
  end loop;

  insert into public.import_jobs (file_name, status, rows_total, rows_ok, rows_failed, errors, created_by)
  values (coalesce(nullif(trim(p_file_name), ''), 'members.csv'),
          case when v_ok > 0 then 'committed' else 'failed' end,
          v_total, v_ok, v_fail, v_errors, auth.uid())
  returning id into v_job_id;

  perform public.write_audit('member.csv_imported', 'import_job', v_job_id, null,
    jsonb_build_object('file', p_file_name, 'total', v_total, 'ok', v_ok, 'failed', v_fail));

  return jsonb_build_object('job_id', v_job_id, 'total', v_total, 'ok', v_ok, 'failed', v_fail, 'errors', v_errors);
end $$;

-- E. Wallet freeze/unfreeze & Expense budgets ----------------------------------
create or replace function public.wallet_toggle_freeze(
  p_member_id uuid,
  p_freeze    boolean,
  p_reason    text default null
)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_status text := case when p_freeze then 'frozen' else 'active' end;
begin
  perform public.assert_permission('wallets', 'approve');
  insert into public.wallet_status (member_id, status, reason, updated_by, updated_at)
  values (p_member_id, v_status, p_reason, auth.uid(), now())
  on conflict (member_id) do update
    set status = excluded.status, reason = excluded.reason, updated_by = auth.uid(), updated_at = now();

  perform public.write_audit(case when p_freeze then 'wallet.frozen' else 'wallet.unfrozen' end,
    'member', p_member_id, null, jsonb_build_object('reason', p_reason));
end $$;

create or replace function public.expense_budget_overview(p_month date default date_trunc('month', current_date)::date)
returns table (
  category_id   uuid,
  code          text,
  name          text,
  budget_paise  bigint,
  actual_paise  bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('expenses', 'view');
  return query
  select ec.id,
         ec.code,
         ec.name,
         coalesce(eb.budget_paise, 0) as budget_paise,
         coalesce(sum(e.amount_paise) filter (where e.status in ('approved','paid') and date_trunc('month', e.expense_date)::date = date_trunc('month', p_month)::date), 0)::bigint as actual_paise
    from public.expense_categories ec
    left join public.expense_budgets eb on eb.category_id = ec.id and eb.period_month = date_trunc('month', p_month)::date
    left join public.expenses e on e.category_id = ec.id and e.deleted_at is null
   where ec.is_active
   group by ec.id, ec.code, ec.name, eb.budget_paise
   order by ec.name;
end $$;

create or replace function public.expense_budget_upsert(
  p_category_id  uuid,
  p_period_month date,
  p_budget_paise bigint
)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('expenses', 'approve');
  insert into public.expense_budgets (category_id, period_month, budget_paise)
  values (p_category_id, date_trunc('month', p_period_month)::date, p_budget_paise)
  on conflict (category_id, period_month) do update set budget_paise = excluded.budget_paise;
end $$;

-- Grants -----------------------------------------------------------------------
revoke all on function
  public.notifications_inbox(integer, integer, boolean),
  public.notification_mark_read(uuid),
  public.notification_broadcast(text, text, text, text, uuid[]),
  public.settings_list(),
  public.settings_update(jsonb),
  public.audit_log_list(text, text, text, date, date, integer, integer),
  public.member_detail_bundle(uuid),
  public.member_import_batch(text, jsonb),
  public.wallet_toggle_freeze(uuid, boolean, text),
  public.expense_budget_overview(date),
  public.expense_budget_upsert(uuid, date, bigint)
  from public, anon, authenticated;

grant execute on function
  public.notifications_inbox(integer, integer, boolean),
  public.notification_mark_read(uuid),
  public.notification_broadcast(text, text, text, text, uuid[]),
  public.settings_list(),
  public.settings_update(jsonb),
  public.audit_log_list(text, text, text, date, date, integer, integer),
  public.member_detail_bundle(uuid),
  public.member_import_batch(text, jsonb),
  public.wallet_toggle_freeze(uuid, boolean, text),
  public.expense_budget_overview(date),
  public.expense_budget_upsert(uuid, date, bigint)
  to authenticated;


-- -----------------------------------------------------------------------------
-- SECTION FROM: 16_admin_member_scopes.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 16_admin_member_scopes.sql
-- Run after 01-15.
-- Covers: admin_dashboard(), member_dashboard(), member-scoped read & write RPCs,
--         my_nav_badges(), and member proof upload storage policies.
-- =============================================================================

-- A. Live sidebar / topbar badge counts ----------------------------------------
create or replace function public.my_nav_badges()
returns jsonb language sql stable security definer set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'approvals', case when public.current_role_name() in ('super_admin','admin','reviewer')
      then (select count(*) from public.transaction_meta where status = 'pending')
           + (select count(*) from public.members where deleted_at is null and approval_status = 'pending')
      else 0 end,
    'payments', case when public.current_role_name() in ('super_admin','admin','reviewer')
      then (select count(*) from public.transaction_meta where status = 'pending' and direction = 'in')
      else 0 end,
    'withdrawals', case when public.current_role_name() in ('super_admin','admin','reviewer')
      then (select count(*) from public.withdrawal_requests where status = 'pending')
      else 0 end,
    'notifications', (
      select count(*) from public.notifications n
       where n.read_at is null
         and (
           (public.current_role_name() in ('super_admin','admin') and (n.profile_id = auth.uid() or n.profile_id is null))
           or n.profile_id = auth.uid()
           or n.member_id = public.current_member_id()
         )
    ),
    'schedule', case when public.current_member_id() is not null
      then (select count(*) from public.chit_installments i
             where i.member_id = public.current_member_id() and i.status in ('pending','overdue'))
      else 0 end
  );
$$;

-- B. Admin Console Dashboard ---------------------------------------------------
create or replace function public.admin_dashboard(p_period text default '30D')
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_days          integer := case upper(coalesce(p_period,'30D')) when '7D' then 7 when '90D' then 90 when '12M' then 365 else 30 end;
  v_start         timestamptz := now() - make_interval(days => v_days);
  v_limit_paise   bigint := 0;
  v_used_today    bigint := 0;
begin
  if public.current_role_name() not in ('super_admin','admin','reviewer') then
    raise exception 'Staff access required' using errcode = '42501';
  end if;

  select coalesce(approval_limit_paise, 0) into v_limit_paise from public.profiles where id = auth.uid();
  select coalesce(sum(tm.amount_paise), 0) into v_used_today
    from public.transaction_meta tm
   where tm.decided_by = auth.uid()
     and tm.status = 'completed'
     and tm.decided_at >= date_trunc('day', now() at time zone 'Asia/Kolkata');

  return jsonb_build_object(
    'pending_verifications', (select count(*) from public.transaction_meta where status = 'pending' and direction = 'in'),
    'pending_withdrawals_count', (select count(*) from public.withdrawal_requests where status = 'pending'),
    'pending_withdrawals_paise', coalesce((select sum(amount_paise) from public.withdrawal_requests where status = 'pending'), 0),
    'overdue_dues', (select count(*) from public.chit_installments where status = 'overdue'),
    'pending_members', (select count(*) from public.members where deleted_at is null and approval_status = 'pending'),
    'completed_today', (select count(*) from public.transaction_meta where decided_by = auth.uid() and decided_at >= date_trunc('day', now() at time zone 'Asia/Kolkata')),
    'approval_limit_paise', v_limit_paise,
    'approval_used_today_paise', v_used_today,
    'series', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', to_char(d::date, 'DD Mon'),
        'primary', coalesce(s.in_paise, 0),
        'secondary', coalesce(s.out_paise, 0)
      ) order by d)
      from generate_series(date_trunc('day', v_start), date_trunc('day', now()), interval '1 day') d
      left join (
        select date_trunc('day', created_at) b,
               sum(amount_paise) filter (where direction = 'in') in_paise,
               sum(amount_paise) filter (where direction = 'out') out_paise
          from public.transaction_meta where status = 'completed' and created_at >= v_start group by 1
      ) s on s.b = d
    ), '[]'::jsonb),
    'queue', coalesce((
      select jsonb_agg(row_to_json(q.*))
      from (
        select tm.transaction_id as id,
               coalesce(m.full_name, 'System') as name,
               c.name || coalesce(' Â· ' || upper(tm.method), '') as detail,
               tm.amount_paise,
               tm.direction,
               tm.created_at
          from public.transaction_meta tm
          join public.transaction_categories c on c.id = tm.category_id
          left join public.members m on m.id = tm.member_id
         where tm.status = 'pending'
           and coalesce(tm.requested_by, '00000000-0000-0000-0000-000000000000'::uuid) <> auth.uid()
         order by tm.created_at asc
         limit 8
      ) q
    ), '[]'::jsonb)
  );
end $$;

-- C. Member Portal Dashboard & Scoped Reads ------------------------------------
create or replace function public.member_dashboard()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_mid          uuid := public.current_member_id();
  v_wallet       jsonb;
  v_chit_paid    bigint := 0;
  v_zf_total     bigint := 0;
  v_em_total     bigint := 0;
  v_em_out       bigint := 0;
begin
  if v_mid is null then
    raise exception 'No member profile linked to your account' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'available_paise', coalesce(w.available_paise, 0),
    'pending_paise',   coalesce(w.pending_paise, 0),
    'locked_paise',    coalesce(w.locked_paise, 0),
    'withdrawn_paise', coalesce(w.withdrawn_paise, 0),
    'wallet_status',   coalesce(w.wallet_status, 'active')
  ) into v_wallet
  from public.wallet_accounts w where w.member_id = v_mid;

  select coalesce(sum(amount_paise), 0) into v_chit_paid
    from public.chit_installments where member_id = v_mid and status = 'paid';
  select coalesce(sum(amount_paise), 0) into v_zf_total
    from public.zf_contributions where member_id = v_mid and status = 'verified';
  select coalesce(sum(tm.amount_paise), 0) into v_em_total
    from public.transaction_meta tm
    join public.transaction_categories c on c.id = tm.category_id
   where tm.member_id = v_mid and tm.status = 'completed' and c.code = 'EMERGENCY_CONTRIBUTION';
  select coalesce(sum(outstanding_paise), 0) into v_em_out
    from public.emergency_loans where member_id = v_mid and status = 'active';

  return jsonb_build_object(
    'member_id', v_mid,
    'wallet', coalesce(v_wallet, jsonb_build_object('available_paise',0,'pending_paise',0,'locked_paise',0,'withdrawn_paise',0,'wallet_status','active')),
    'funds', jsonb_build_object(
      'chit_paid_paise', v_chit_paid,
      'zythuna_total_paise', v_zf_total,
      'emergency_contributed_paise', v_em_total,
      'emergency_outstanding_paise', v_em_out
    ),
    'chit_dues', coalesce((select jsonb_agg(row_to_json(d.*)) from public.my_chit_dues() d), '[]'::jsonb),
    'recent_transactions', coalesce((
      select jsonb_agg(row_to_json(t.*)) from public.wallet_statement(v_mid, 8) t
    ), '[]'::jsonb),
    'unread_notifications', (
      select count(*) from public.notifications n
       where n.read_at is null and (n.member_id = v_mid or n.profile_id = auth.uid())
    )
  );
end $$;

create or replace function public.member_my_chit()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object(
        'group_id', g.id, 'name', g.name, 'status', g.status, 'ticket_no', cm.ticket_no,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no,
        'monthly_installment_paise', g.monthly_installment_paise, 'total_cycles', g.total_cycles,
        'pot_paise', g.pot_paise, 'due_day', g.due_day, 'receiver_method', g.receiver_method
      ) order by g.created_at desc)
      from public.chit_members cm join public.chit_groups g on g.id = cm.group_id
      where cm.member_id = v_mid and g.deleted_at is null
    ), '[]'::jsonb),
    'dues', coalesce((select jsonb_agg(row_to_json(d.*)) from public.my_chit_dues() d), '[]'::jsonb),
    'payouts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cp.id, 'group_name', g.name, 'cycle_no', c.cycle_no,
        'kind', cp.kind, 'amount_paise', cp.amount_paise, 'settled', cp.transaction_id is not null,
        'created_at', cp.created_at
      ) order by cp.created_at desc)
      from public.chit_payouts cp
      join public.chit_cycles c on c.id = cp.cycle_id
      join public.chit_groups g on g.id = c.group_id
      where cp.member_id = v_mid
    ), '[]'::jsonb),
    'recent_draws', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cd.id, 'group_name', g.name, 'cycle_no', c.cycle_no,
        'method', cd.method, 'winner_name', wm.full_name, 'confirmed_at', cd.confirmed_at
      ) order by cd.confirmed_at desc)
      from public.chit_draws cd
      join public.chit_cycles c on c.id = cd.cycle_id
      join public.chit_groups g on g.id = c.group_id
      join public.chit_members cm on cm.group_id = g.id and cm.member_id = v_mid
      join public.members wm on wm.id = cd.winner_member_id
      where cd.status = 'confirmed'
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.member_my_emergency()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'eligibility', public.check_emergency_eligibility(v_mid, 100000),
    'reasons', coalesce((select jsonb_agg(jsonb_build_object('code', code, 'name', name) order by name) from public.emergency_reasons where is_active), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'reference', r.reference, 'reason', er.name,
        'amount_requested_paise', r.amount_requested_paise, 'amount_approved_paise', r.amount_approved_paise,
        'term_months', r.term_months, 'stage', r.stage, 'decision_reason', r.decision_reason, 'created_at', r.created_at
      ) order by r.created_at desc)
      from public.emergency_requests r
      left join public.emergency_reasons er on er.code = r.reason_code
      where r.member_id = v_mid
    ), '[]'::jsonb),
    'loans', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', l.id, 'principal_paise', l.principal_paise, 'outstanding_paise', l.outstanding_paise,
        'term_months', l.term_months, 'due_date', l.due_date, 'status', l.status, 'disbursed_at', l.disbursed_at
      ) order by l.created_at desc)
      from public.emergency_loans l where l.member_id = v_mid
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.member_my_zythuna()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'total_contributed_paise', coalesce((select sum(amount_paise) from public.zf_contributions where member_id = v_mid and status = 'verified'), 0),
    'corpus_paise', coalesce((select public.account_balance(id) from public.accounts where code = 'FUND-ZYTHUNA'), 0),
    'contributions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'cycle_month', c.cycle_month, 'amount_paise', c.amount_paise,
        'status', c.status, 'reference', lt.reference, 'created_at', c.created_at
      ) order by c.cycle_month desc)
      from public.zf_contributions c
      left join public.ledger_transactions lt on lt.id = c.transaction_id
      where c.member_id = v_mid
    ), '[]'::jsonb),
    'distributions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', dl.id, 'period_month', d.period_month, 'share_paise', dl.share_paise,
        'status', d.status, 'confirmed_at', d.confirmed_at
      ) order by d.period_month desc)
      from public.zf_distribution_lines dl
      join public.zf_distributions d on d.id = dl.distribution_id
      where dl.member_id = v_mid
    ), '[]'::jsonb)
  );
end $$;

-- D. Member Self-Service Writes (always pending approval, scoped to caller) ---
create or replace function public.member_post_pending_event(
  p_category_code   text,
  p_amount_paise    bigint,
  p_method          text,
  p_external_ref    text,
  p_note            text,
  p_idempotency_key uuid,
  p_linked_type     text default null,
  p_linked_id       uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_mid      uuid := public.current_member_id();
  v_cat      public.transaction_categories;
  v_route    public.category_routing;
  v_txn      uuid;
  v_existing uuid;
  v_ref      text;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  if not exists (
    select 1 from public.members
     where id = v_mid and deleted_at is null and status = 'active' and approval_status = 'approved'
  ) then
    raise exception 'Your membership must be approved and active before submitting financial requests' using errcode = '42501';
  end if;
  if exists (select 1 from public.wallet_status where member_id = v_mid and status = 'frozen') then
    raise exception 'Your wallet is currently frozen' using errcode = '42501';
  end if;
  if p_amount_paise is null or p_amount_paise <= 0 then
    raise exception 'Amount must be greater than zero' using errcode = '22023';
  end if;

  if p_idempotency_key is not null then
    select transaction_id into v_existing from public.transaction_meta where idempotency_key = p_idempotency_key;
    if v_existing is not null then return v_existing; end if;
  end if;

  select * into v_cat from public.transaction_categories where code = p_category_code and is_active;
  if not found then raise exception 'Unknown category %', p_category_code; end if;
  select * into v_route from public.category_routing where category_id = v_cat.id;

  if p_external_ref is not null and trim(p_external_ref) <> ''
     and coalesce(public.setting('duplicate_utr','block'),'block') = 'block' then
    if exists (select 1 from public.transaction_meta where external_ref = trim(p_external_ref) and method = p_method) then
      raise exception 'This UTR / reference has already been submitted' using errcode = '23505';
    end if;
  end if;

  v_ref := public.next_reference('ZF');

  insert into public.ledger_transactions (reference, occurred_at, description, created_by)
  values (v_ref, now(), coalesce(nullif(trim(p_note),''), v_cat.name), auth.uid())
  returning id into v_txn;

  insert into public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction, method,
    external_ref, status, note, linked_type, linked_id, idempotency_key, requested_by
  ) values (
    v_txn, v_cat.id, v_cat.module, v_mid, p_amount_paise, v_cat.direction, p_method,
    nullif(trim(p_external_ref),''), 'pending', nullif(trim(p_note),''), p_linked_type, p_linked_id, p_idempotency_key, auth.uid()
  );

  perform public.post_routed_legs(v_txn, v_route, v_mid, p_amount_paise, 'intake');

  if v_cat.code = 'WALLET_WITHDRAWAL' then
    insert into public.withdrawal_requests (transaction_id, member_id, amount_paise, requested_by)
    values (v_txn, v_mid, p_amount_paise, auth.uid()) on conflict (transaction_id) do nothing;
  else
    insert into public.payment_requests (
      transaction_id, category_id, member_id, amount_paise, method, external_ref,
      note, domain_type, domain_id, requested_by
    ) values (
      v_txn, v_cat.id, v_mid, p_amount_paise, p_method, nullif(trim(p_external_ref),''),
      nullif(trim(p_note),''), p_linked_type, p_linked_id, auth.uid()
    ) on conflict (transaction_id) do nothing;
  end if;

  insert into public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
  values ('transaction', v_txn, 'pending', auth.uid(), public.required_approvals_for(p_amount_paise))
  on conflict do nothing;

  perform public.write_audit('member.money_submitted', 'transaction', v_txn, null,
    jsonb_build_object('category', v_cat.code, 'amount_paise', p_amount_paise));
  return v_txn;
end $$;

create or replace function public.member_submit_topup(
  p_amount_paise    bigint,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_note            text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
begin
  return public.member_post_pending_event('WALLET_TOPUP', p_amount_paise, p_method, p_external_ref, p_note, p_idempotency_key, 'wallet', public.current_member_id());
end $$;

create or replace function public.member_withdraw(
  p_amount_paise    bigint,
  p_method          text default 'bank',
  p_note            text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id(); v_avail bigint;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  v_avail := public.account_balance(public.wallet_account(v_mid, 'available'));
  if v_avail < p_amount_paise then
    raise exception 'Available balance (â‚¹%) is less than requested withdrawal', trim_scale(v_avail / 100.0) using errcode = '22023';
  end if;
  return public.member_post_pending_event('WALLET_WITHDRAWAL', p_amount_paise, p_method, null, p_note, p_idempotency_key, 'withdrawal', v_mid);
end $$;

create or replace function public.member_pay_chit_installment(
  p_installment_id  uuid,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_inst public.chit_installments;
begin
  select * into v_inst from public.chit_installments
   where id = p_installment_id and member_id = public.current_member_id();
  if not found then raise exception 'Installment not found for your account' using errcode = '42501'; end if;
  if v_inst.status in ('paid','waived') then raise exception 'Installment is already %', v_inst.status; end if;
  return public.member_post_pending_event(
    'CHIT_INSTALLMENT', v_inst.amount_paise + v_inst.late_fee_paise, p_method, p_external_ref,
    format('Chit installment due %s', v_inst.due_date), p_idempotency_key, 'chit_installment', v_inst.id
  );
end $$;

create or replace function public.member_submit_zythuna(
  p_cycle_month     date,
  p_amount_paise    bigint,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_mid   uuid := public.current_member_id();
  v_month date := date_trunc('month', coalesce(p_cycle_month, current_date))::date;
  v_txn   uuid;
begin
  v_txn := public.member_post_pending_event(
    'ZYTHUNA_CONTRIBUTION', p_amount_paise, p_method, p_external_ref,
    'Zytuna contribution ' || to_char(v_month, 'Mon YYYY'), p_idempotency_key, 'zf_contribution', v_mid
  );
  insert into public.zf_contributions (member_id, cycle_month, amount_paise, transaction_id, status)
  values (v_mid, v_month, p_amount_paise, v_txn, 'pending')
  on conflict (member_id, cycle_month) do update
    set amount_paise = excluded.amount_paise, transaction_id = excluded.transaction_id, status = 'pending';
  return v_txn;
end $$;

create or replace function public.member_submit_emergency(
  p_reason_code  text,
  p_amount_paise bigint,
  p_term_months  integer default 12,
  p_note         text default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_mid  uuid := public.current_member_id();
  v_elig jsonb;
  v_id   uuid;
  v_ref  text;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  if p_amount_paise is null or p_amount_paise <= 0 then raise exception 'Amount must be positive'; end if;
  v_elig := public.check_emergency_eligibility(v_mid, p_amount_paise);
  v_ref := public.next_reference('ER');

  insert into public.emergency_requests (
    reference, member_id, reason_code, amount_requested_paise, term_months, stage, eligibility, note, requested_by
  ) values (
    v_ref, v_mid, p_reason_code, p_amount_paise, greatest(1, least(coalesce(p_term_months, 12), 60)),
    'submitted', v_elig, p_note, auth.uid()
  ) returning id into v_id;

  perform public.write_audit('emergency.member_submitted', 'emergency_request', v_id, null,
    jsonb_build_object('amount_paise', p_amount_paise, 'reason_code', p_reason_code));
  return v_id;
end $$;

create or replace function public.member_repay_emergency(
  p_loan_id         uuid,
  p_amount_paise    bigint,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_loan public.emergency_loans;
begin
  select * into v_loan from public.emergency_loans
   where id = p_loan_id and member_id = public.current_member_id() and status = 'active';
  if not found then raise exception 'Active loan not found for your account' using errcode = '42501'; end if;
  return public.member_post_pending_event(
    'EMERGENCY_REPAYMENT', least(p_amount_paise, v_loan.outstanding_paise), p_method, p_external_ref,
    'Emergency loan repayment', p_idempotency_key, 'emergency_loan', v_loan.id
  );
end $$;

-- E. Member Profile & Bank Accounts --------------------------------------------
create or replace function public.member_bank_account_upsert(
  p_id            uuid default null,
  p_bank_name     text default null,
  p_account_last4 text default null,
  p_ifsc          text default null,
  p_is_primary    boolean default false
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id(); v_id uuid;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  if coalesce(trim(p_bank_name),'') = '' then raise exception 'Bank name is required'; end if;
  if coalesce(p_account_last4,'') !~ '^[0-9]{4}$' then raise exception 'Enter last 4 digits of account number'; end if;

  if p_is_primary then
    update public.member_bank_accounts set is_primary = false where member_id = v_mid and deleted_at is null;
  end if;

  if p_id is not null then
    update public.member_bank_accounts
       set bank_name = trim(p_bank_name), account_last4 = p_account_last4,
           ifsc = nullif(upper(trim(p_ifsc)),''), is_primary = p_is_primary
     where id = p_id and member_id = v_mid and deleted_at is null
     returning id into v_id;
  end if;

  if v_id is null then
    insert into public.member_bank_accounts (member_id, bank_name, account_last4, ifsc, is_primary)
    values (v_mid, trim(p_bank_name), p_account_last4, nullif(upper(trim(p_ifsc)),''), p_is_primary)
    returning id into v_id;
  end if;

  return v_id;
end $$;

create or replace function public.member_bank_account_remove(p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.member_bank_accounts
     set deleted_at = now()
   where id = p_id and member_id = public.current_member_id();
end $$;

create or replace function public.member_update_profile(p_full_name text, p_phone text)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  update public.profiles
     set full_name = coalesce(nullif(trim(p_full_name),''), full_name),
         phone = nullif(trim(p_phone),''),
         updated_at = now()
   where id = auth.uid();

  if v_mid is not null then
    update public.members
       set full_name = coalesce(nullif(trim(p_full_name),''), full_name),
           phone = nullif(trim(p_phone),''),
           updated_at = now()
     where id = v_mid;
  end if;
end $$;

-- Member proof upload policies in Storage (scoped to auth.uid() folder)
drop policy if exists member_upload_own_proofs on storage.objects;
create policy member_upload_own_proofs on storage.objects
  for insert to authenticated
  with check (
    bucket_id in ('payment-proofs', 'emergency-docs')
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists member_read_own_proofs on storage.objects;
create policy member_read_own_proofs on storage.objects
  for select to authenticated
  using (
    bucket_id in ('payment-proofs', 'emergency-docs')
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- Grants -----------------------------------------------------------------------
revoke all on function
  public.my_nav_badges(),
  public.admin_dashboard(text),
  public.member_dashboard(),
  public.member_my_chit(),
  public.member_my_emergency(),
  public.member_my_zythuna(),
  public.member_post_pending_event(text, bigint, text, text, text, uuid, text, uuid),
  public.member_submit_topup(bigint, text, text, text, uuid),
  public.member_withdraw(bigint, text, text, uuid),
  public.member_pay_chit_installment(uuid, text, text, uuid),
  public.member_submit_zythuna(date, bigint, text, text, uuid),
  public.member_submit_emergency(text, bigint, integer, text),
  public.member_repay_emergency(uuid, bigint, text, text, uuid),
  public.member_bank_account_upsert(uuid, text, text, text, boolean),
  public.member_bank_account_remove(uuid),
  public.member_update_profile(text, text)
  from public, anon, authenticated;

grant execute on function
  public.my_nav_badges(),
  public.admin_dashboard(text),
  public.member_dashboard(),
  public.member_my_chit(),
  public.member_my_emergency(),
  public.member_my_zythuna(),
  public.member_submit_topup(bigint, text, text, text, uuid),
  public.member_withdraw(bigint, text, text, uuid),
  public.member_pay_chit_installment(uuid, text, text, uuid),
  public.member_submit_zythuna(date, bigint, text, text, uuid),
  public.member_submit_emergency(text, bigint, integer, text),
  public.member_repay_emergency(uuid, bigint, text, text, uuid),
  public.member_bank_account_upsert(uuid, text, text, text, boolean),
  public.member_bank_account_remove(uuid),
  public.member_update_profile(text, text)
  to authenticated;


-- -----------------------------------------------------------------------------
-- SECTION FROM: 17_roles_overview.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 17_roles_overview.sql
-- Run after 01-16.
-- Provides roles_overview() for the Roles & Permissions page.
-- =============================================================================

create or replace function public.roles_overview()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_counts          jsonb;
  v_catalog         jsonb;
  v_role_perms      jsonb;
  v_custom_override bigint;
  v_history         jsonb;
begin
  perform public.assert_permission('roles', 'view');

  select jsonb_build_object(
    'super_admin', count(*) filter (where role = 'super_admin'),
    'admin',       count(*) filter (where role = 'admin'),
    'reviewer',    count(*) filter (where role = 'reviewer'),
    'member',      count(*) filter (where role = 'member')
  ) into v_counts from public.profiles;

  select coalesce(jsonb_agg(jsonb_build_object(
    'module', module, 'action', action, 'label', label, 'sort_order', sort_order
  ) order by sort_order, module, action), '[]'::jsonb)
  into v_catalog from public.permission_catalog;

  select jsonb_build_object(
    'super_admin', (select coalesce(jsonb_agg(module || '.' || action order by sort_order), '[]'::jsonb) from public.permission_catalog),
    'admin',       coalesce((select jsonb_agg(module || '.' || action order by module, action) from public.role_permissions where role = 'admin' and allowed), '[]'::jsonb),
    'reviewer',    coalesce((select jsonb_agg(module || '.' || action order by module, action) from public.role_permissions where role = 'reviewer' and allowed), '[]'::jsonb),
    'member',      coalesce((select jsonb_agg(module || '.' || action order by module, action) from public.role_permissions where role = 'member' and allowed), '[]'::jsonb)
  ) into v_role_perms;

  select count(distinct p.id) into v_custom_override
    from public.profiles p
   where p.role = 'admin';

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', a.id,
    'actor_name', coalesce(pr.full_name, 'Super Admin'),
    'action', a.action,
    'created_at', a.created_at,
    'summary', a.after ->> 'role'
  ) order by a.created_at desc), '[]'::jsonb)
  into v_history
  from (
    select * from public.audit_logs
     where action like 'role.%' or action like 'admin.permissions%' or action like 'admin.template%'
     order by created_at desc
     limit 12
  ) a
  left join public.profiles pr on pr.id = a.actor_id;

  return jsonb_build_object(
    'roles', jsonb_build_array(
      jsonb_build_object('role', 'super_admin', 'title', 'Super Admin', 'description', 'Full implicit access across every module and governance control.', 'userCount', coalesce((v_counts ->> 'super_admin')::int, 0), 'locked', true),
      jsonb_build_object('role', 'admin',       'title', 'Admin',       'description', 'Admin permissions are assigned per person on the Admins page (or via templates like Financial Manager).', 'userCount', coalesce((v_counts ->> 'admin')::int, 0), 'locked', true),
      jsonb_build_object('role', 'reviewer',    'title', 'Reviewer',    'description', 'Operational reviewer access for approval queues and payment checks.', 'userCount', coalesce((v_counts ->> 'reviewer')::int, 0)),
      jsonb_build_object('role', 'member',      'title', 'Member',      'description', 'Self-service balances, chit dues, emergency requests, and statements.', 'userCount', coalesce((v_counts ->> 'member')::int, 0))
    ),
    'catalog', v_catalog,
    'role_permissions', v_role_perms,
    'custom_override_count', v_custom_override,
    'history', v_history
  );
end $$;

revoke all on function public.roles_overview() from public, anon, authenticated;
grant execute on function public.roles_overview() to authenticated;


-- -----------------------------------------------------------------------------
-- SECTION FROM: 18_upgrade_foundation.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 18_upgrade_foundation.sql
-- Run after 01-17.
-- Foundation upgrade:
--   1. Custom Finance category metadata columns (custom_finance, description).
--   2. Chit group description/archive metadata + cycle scheduled_draw_at.
--   3. Zero-commission & slot/cycle guard on new chit groups (preserving legacy groups).
--   4. Update chit_create_group default commission to 0 bp immediately so guard is consistent.
--   5. Staged custom Finance category creation (zytuna_create_finance_category) and
--      internal bulk deactivation helper (granted after lock integration in 20).
-- =============================================================================


-- 1. Schema additions ---------------------------------------------------------
ALTER TABLE public.transaction_categories
  ADD COLUMN IF NOT EXISTS custom_finance boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS description text;

ALTER TABLE public.chit_groups
  ADD COLUMN IF NOT EXISTS description text,
  ADD COLUMN IF NOT EXISTS archived_at timestamptz;

ALTER TABLE public.chit_cycles
  ADD COLUMN IF NOT EXISTS scheduled_draw_at timestamptz;

-- 2. Zero-commission & slot-cycle parity guard for new chit groups ------------
CREATE OR REPLACE FUNCTION public.zytuna_guard_new_chit_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.commission_bp IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'New chit groups must have zero commission' USING ERRCODE = '23514';
    END IF;
    IF NEW.total_cycles IS DISTINCT FROM NEW.member_slots THEN
      RAISE EXCEPTION 'New chit groups require one cycle per slot' USING ERRCODE = '23514';
    END IF;
    IF NEW.receiver_method NOT IN ('spin', 'manual', 'hybrid') THEN
      RAISE EXCEPTION 'New chit groups require spin, manual, or hybrid selection' USING ERRCODE = '23514';
    END IF;
  ELSE
    IF NEW.commission_bp IS DISTINCT FROM OLD.commission_bp THEN
      RAISE EXCEPTION 'Commission change requires reviewed migration' USING ERRCODE = '23514';
    END IF;
    IF OLD.commission_bp = 0 AND OLD.total_cycles = OLD.member_slots
       AND NEW.total_cycles IS DISTINCT FROM NEW.member_slots THEN
      RAISE EXCEPTION 'Cycles must equal member slots' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END
$$;

-- Expand receiver_method constraint to permit 'hybrid' alongside legacy 'auction','spin','manual'
DO $$
DECLARE
  v_cname text;
BEGIN
  SELECT conname INTO v_cname
    FROM pg_constraint
   WHERE conrelid = 'public.chit_groups'::regclass
     AND contype = 'c'
     AND pg_get_constraintdef(oid) LIKE '%receiver_method%';
  IF v_cname IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.chit_groups DROP CONSTRAINT %I', v_cname);
  END IF;
  ALTER TABLE public.chit_groups
    ADD CONSTRAINT chit_groups_receiver_method_check
    CHECK (receiver_method IN ('auction', 'spin', 'manual', 'hybrid'));
END
$$;

-- Align chit_create_group default to 0 bp before activating the trigger
CREATE OR REPLACE FUNCTION public.chit_create_group(
  p_name                      text,
  p_total_cycles              integer,
  p_member_slots              integer,
  p_monthly_installment_paise bigint,
  p_commission_bp             integer DEFAULT 0,
  p_due_day                   smallint DEFAULT 24,
  p_grace_days                smallint DEFAULT 0,
  p_receiver_method           text DEFAULT 'hybrid',
  p_require_paid_up           boolean DEFAULT true,
  p_max_redraws               smallint DEFAULT 1,
  p_start_date                date DEFAULT current_date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_method text := lower(btrim(coalesce(p_receiver_method, 'hybrid')));
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  IF coalesce(btrim(p_name), '') = '' THEN
    RAISE EXCEPTION 'Group name is required' USING ERRCODE = '22023';
  END IF;
  IF coalesce(p_commission_bp, 0) <> 0 THEN
    RAISE EXCEPTION 'New chit groups must have zero commission' USING ERRCODE = '23514';
  END IF;
  IF p_total_cycles IS DISTINCT FROM p_member_slots THEN
    RAISE EXCEPTION 'Total cycles must equal member slots' USING ERRCODE = '23514';
  END IF;
  IF v_method NOT IN ('spin', 'manual', 'hybrid') THEN
    RAISE EXCEPTION 'Receiver method must be spin, manual, or hybrid' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.chit_groups (
    name, status, total_cycles, member_slots, monthly_installment_paise,
    commission_bp, auction_method, due_day, grace_days, receiver_method,
    require_paid_up, max_redraws, start_date, created_by
  ) VALUES (
    btrim(p_name),
    'enrolling',
    p_total_cycles,
    p_member_slots,
    p_monthly_installment_paise,
    0,
    'lottery',
    p_due_day,
    p_grace_days,
    v_method,
    p_require_paid_up,
    p_max_redraws,
    p_start_date,
    auth.uid()
  )
  RETURNING id INTO v_id;

  IF p_start_date IS NOT NULL THEN
    PERFORM public.chit_schedule_cycles(v_id);
  END IF;

  PERFORM public.write_audit('chit.group_created', 'chit_group', v_id, NULL,
    jsonb_build_object('name', btrim(p_name), 'receiver_method', v_method, 'due_day', p_due_day, 'commission_bp', 0));
  RETURN v_id;
END
$$;

DROP TRIGGER IF EXISTS zytuna_guard_new_chit_commission ON public.chit_groups;
CREATE TRIGGER zytuna_guard_new_chit_commission
  BEFORE INSERT OR UPDATE OF commission_bp, total_cycles, member_slots, receiver_method
  ON public.chit_groups
  FOR EACH ROW
  EXECUTE FUNCTION public.zytuna_guard_new_chit_commission();

REVOKE ALL ON FUNCTION public.zytuna_guard_new_chit_commission() FROM PUBLIC, anon, authenticated;

-- 3. Staged custom Finance category creation ----------------------------------
CREATE OR REPLACE FUNCTION public.zytuna_create_finance_category(
  p_code        text,
  p_name        text,
  p_direction   text,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id     uuid;
  v_code   text;
  v_name   text;
  v_module text;
BEGIN
  PERFORM public.assert_super_admin();
  v_code := upper(btrim(coalesce(p_code, '')));
  v_name := btrim(coalesce(p_name, ''));
  IF v_code !~ '^FIN_[A-Z0-9_]{3,48}$'
     OR length(v_name) NOT BETWEEN 2 AND 100
     OR p_direction IS NULL OR p_direction NOT IN ('in', 'out')
     OR length(coalesce(p_description, '')) > 1000 THEN
    RAISE EXCEPTION 'Invalid Finance category fields' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  IF EXISTS (SELECT 1 FROM public.transaction_categories WHERE code = v_code) THEN
    RAISE EXCEPTION 'Category code already exists' USING ERRCODE = '23505';
  END IF;
  IF EXISTS (SELECT 1 FROM public.transaction_categories WHERE lower(name) = lower(v_name)) THEN
    RAISE EXCEPTION 'Category name already exists' USING ERRCODE = '23505';
  END IF;

  v_module := CASE WHEN p_direction = 'in' THEN 'system' ELSE 'expenses' END;
  INSERT INTO public.transaction_categories (
    code, name, direction, module, requires_approval, is_active, custom_finance, description
  ) VALUES (
    v_code, v_name, p_direction, v_module, true, false, true, nullif(btrim(p_description), '')
  )
  RETURNING id INTO v_id;

  INSERT INTO public.category_routing (
    category_id, final_debit_kind, final_credit_kind, target_fund_module, auto_post
  ) VALUES (
    v_id,
    CASE WHEN p_direction = 'in' THEN 'bank' ELSE 'expense' END,
    CASE WHEN p_direction = 'in' THEN 'fee_income' ELSE 'bank' END,
    v_module,
    false
  );

  PERFORM public.write_audit('finance_category.staged', 'transaction_category', v_id, NULL,
    jsonb_build_object('code', v_code, 'name', v_name, 'direction', p_direction, 'active', false));
  RETURN v_id;
END
$$;

REVOKE ALL ON FUNCTION public.zytuna_create_finance_category(text, text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.zytuna_create_finance_category(text, text, text, text) TO authenticated;

-- Internal bulk deactivation helper (exposed after money-engine shared lock integration in 20)
CREATE OR REPLACE FUNCTION public.zytuna_bulk_deactivate_finance_categories(
  p_ids    uuid[],
  p_reason text
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  r       public.transaction_categories%ROWTYPE;
  v_count integer := 0;
BEGIN
  PERFORM public.assert_super_admin();
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100
     OR array_position(p_ids, NULL::uuid) IS NOT NULL
     OR (SELECT count(DISTINCT x) FROM unnest(p_ids) AS t(x)) <> cardinality(p_ids)
     OR length(btrim(coalesce(p_reason, ''))) NOT BETWEEN 5 AND 1000 THEN
    RAISE EXCEPTION 'Invalid selection or reason' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  FOR r IN
    SELECT * FROM public.transaction_categories WHERE id = ANY(p_ids) ORDER BY id FOR UPDATE
  LOOP
    IF NOT r.custom_finance OR NOT r.is_active THEN
      RAISE EXCEPTION 'Only active custom Finance categories can be deactivated' USING ERRCODE = '23514';
    END IF;
    IF EXISTS (SELECT 1 FROM public.transaction_meta WHERE category_id = r.id AND status = 'pending') THEN
      RAISE EXCEPTION 'Category has pending financial records' USING ERRCODE = '23514';
    END IF;
    UPDATE public.transaction_categories SET is_active = false, updated_at = now() WHERE id = r.id;
    PERFORM public.write_audit('finance_category.deactivated', 'transaction_category', r.id,
      jsonb_build_object('active', true), jsonb_build_object('active', false, 'reason', btrim(p_reason)));
    v_count := v_count + 1;
  END LOOP;

  IF v_count <> cardinality(p_ids) THEN
    RAISE EXCEPTION 'Unknown category in selection' USING ERRCODE = '22023';
  END IF;
  RETURN v_count;
END
$$;

REVOKE ALL ON FUNCTION public.zytuna_bulk_deactivate_finance_categories(uuid[], text) FROM PUBLIC, anon, authenticated;



-- -----------------------------------------------------------------------------
-- SECTION FROM: 19_people_roles_bulk.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 19_people_roles_bulk.sql
-- Run after 01-18.
-- Covers:
--   1. Expanded permission_catalog across all 16 Super Admin modules.
--   2. Idempotent bulk operation batch log (bulk_operation_batches).
--   3. Custom role templates CRUD, clone, archive, bulk archive, assignment with diff.
--   4. Member lifecycle: create, edit non-financial profile, archive (obligation-checked),
--      restore, hard-delete unused only, bulk preflight & atomic bulk execute (max 100).
--   5. Admin lifecycle: edit non-privileged fields, reset temp password, revoke sessions,
--      concurrent-safe last active super_admin guard, bulk preflight & execute.
-- =============================================================================


-- 1. Expand permission_catalog across all 16 modules -------------------------
INSERT INTO public.permission_catalog (module, action, label, sort_order) VALUES
  ('members',       'create', 'Add member records',            82),
  ('members',       'delete', 'Archive or remove members',     83),
  ('members',       'export', 'Export member register',        84),
  ('admins',        'create', 'Create admin accounts',        112),
  ('admins',        'delete', 'Remove admin access',          113),
  ('roles',         'edit',   'Manage role templates',        121),
  ('chit',          'edit',   'Edit chit groups',              47),
  ('chit',          'delete', 'Archive chit groups',           48),
  ('chit',          'export', 'Export chit data',              49),
  ('emergency',     'edit',   'Edit emergency drafts',         53),
  ('emergency',     'delete', 'Cancel emergency requests',     54),
  ('emergency',     'export', 'Export emergency records',      55),
  ('zythuna',       'edit',   'Edit Zytuna drafts',            62),
  ('zythuna',       'approve','Run Zytuna distributions',      63),
  ('zythuna',       'delete', 'Cancel Zytuna drafts',          64),
  ('zythuna',       'export', 'Export Zytuna records',         65),
  ('expenses',      'edit',   'Edit expense drafts',           73),
  ('expenses',      'delete', 'Cancel or delete expense drafts',74),
  ('expenses',      'export', 'Export expense records',        75),
  ('wallets',       'edit',   'Freeze or unfreeze wallets',    23),
  ('wallets',       'export', 'Export wallet balances',        24),
  ('approvals',     'export', 'Export approval queue',         32),
  ('analytics',     'view',   'View analytics',                92),
  ('analytics',     'export', 'Export analytics',              93),
  ('audit',         'export', 'Export audit logs',            101),
  ('notifications', 'create', 'Compose notifications',        141),
  ('notifications', 'edit',   'Edit notification drafts',     142),
  ('notifications', 'delete', 'Delete drafts or cancel send', 143),
  ('notifications', 'export', 'Export notifications',         144),
  ('settings',      'export', 'Export settings',              132)
ON CONFLICT (module, action) DO UPDATE SET label = excluded.label, sort_order = excluded.sort_order;

-- 2. Bulk operation idempotency & batch audit log ----------------------------
CREATE TABLE IF NOT EXISTS public.bulk_operation_batches (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id      text NOT NULL,
  module          text NOT NULL,
  operation       text NOT NULL,
  actor_id        uuid NOT NULL REFERENCES public.profiles (id),
  payload_hash    text NOT NULL,
  reason          text NOT NULL,
  total_count     integer NOT NULL,
  succeeded_count integer NOT NULL DEFAULT 0,
  failed_count    integer NOT NULL DEFAULT 0,
  unchanged_count integer NOT NULL DEFAULT 0,
  results         jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (actor_id, module, operation, request_id)
);

ALTER TABLE public.bulk_operation_batches ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS staff_read_bulk_batches ON public.bulk_operation_batches;
CREATE POLICY staff_read_bulk_batches ON public.bulk_operation_batches
  FOR SELECT TO authenticated
  USING (public.current_role_name() = 'super_admin' OR actor_id = auth.uid());

REVOKE ALL ON public.bulk_operation_batches FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.bulk_operation_batches TO authenticated;

-- 3. Profile lifecycle & touch trigger ---------------------------------------
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS applied_template_code text,
  ADD COLUMN IF NOT EXISTS session_revoked_at    timestamptz;

DROP TRIGGER IF EXISTS profiles_touch ON public.profiles;
CREATE TRIGGER profiles_touch
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Harden last-active-super-admin protection against concurrent demotion/suspension/deletion
CREATE OR REPLACE FUNCTION public.protect_last_super_admin()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_remaining integer;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-super-admin-guard', 0));

  IF TG_OP = 'DELETE' AND OLD.role = 'super_admin' THEN
    SELECT count(*) INTO v_remaining
      FROM public.profiles
     WHERE role = 'super_admin' AND status = 'active' AND id <> OLD.id;
    IF v_remaining = 0 THEN
      RAISE EXCEPTION 'The last active Super Admin cannot be removed' USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
  END IF;

  IF TG_OP = 'UPDATE' AND OLD.role = 'super_admin'
     AND (NEW.role <> 'super_admin' OR NEW.status <> 'active') THEN
    SELECT count(*) INTO v_remaining
      FROM public.profiles
     WHERE role = 'super_admin' AND status = 'active' AND id <> OLD.id;
    IF v_remaining = 0 THEN
      RAISE EXCEPTION 'The last active Super Admin cannot be demoted or suspended' USING ERRCODE = '23514';
    END IF;
  END IF;

  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS protect_last_super_admin ON public.profiles;
CREATE TRIGGER protect_last_super_admin
  BEFORE UPDATE OF role, status OR DELETE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.protect_last_super_admin();

-- 4. Custom Role Templates CRUD ----------------------------------------------
ALTER TABLE public.admin_role_templates
  ADD COLUMN IF NOT EXISTS description text,
  ADD COLUMN IF NOT EXISTS is_system   boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS is_active   boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS archived_at timestamptz,
  ADD COLUMN IF NOT EXISTS created_by  uuid REFERENCES public.profiles (id),
  ADD COLUMN IF NOT EXISTS created_at  timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS updated_at  timestamptz NOT NULL DEFAULT now();

UPDATE public.admin_role_templates
   SET is_system = true,
       description = coalesce(description, 'Built-in preset for chit draws, approvals, wallets, and expenses.')
 WHERE code = 'financial_manager';

DROP TRIGGER IF EXISTS admin_role_templates_touch ON public.admin_role_templates;
CREATE TRIGGER admin_role_templates_touch
  BEFORE UPDATE ON public.admin_role_templates
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE OR REPLACE FUNCTION public.role_template_upsert(
  p_code        text,
  p_name        text,
  p_description text DEFAULT NULL,
  p_permissions text[] DEFAULT '{}'::text[],
  p_is_edit     boolean DEFAULT false
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_code text := lower(btrim(coalesce(p_code, '')));
  v_name text := btrim(coalesce(p_name, ''));
  v_prev public.admin_role_templates;
BEGIN
  PERFORM public.assert_super_admin();
  IF v_code !~ '^[a-z0-9][a-z0-9_-]{1,48}$' THEN
    RAISE EXCEPTION 'Template code must be lowercase alphanumeric/underscore/hyphen (2-49 chars)' USING ERRCODE = '22023';
  END IF;
  IF length(v_name) NOT BETWEEN 2 AND 80 THEN
    RAISE EXCEPTION 'Template name must be 2-80 characters' USING ERRCODE = '22023';
  END IF;
  PERFORM public.assert_permission_keys(coalesce(p_permissions, '{}'::text[]));

  SELECT * INTO v_prev FROM public.admin_role_templates WHERE code = v_code FOR UPDATE;
  IF FOUND THEN
    IF NOT p_is_edit THEN
      RAISE EXCEPTION 'Template code % already exists', v_code USING ERRCODE = '23505';
    END IF;
    IF v_prev.is_system THEN
      RAISE EXCEPTION 'Built-in system templates cannot be overwritten' USING ERRCODE = '42501';
    END IF;
    UPDATE public.admin_role_templates
       SET name = v_name,
           description = nullif(btrim(p_description), ''),
           permissions = coalesce(p_permissions, '{}'::text[]),
           updated_at = now()
     WHERE code = v_code;

    PERFORM public.write_audit('role_template.updated', 'admin_role_template', NULL,
      jsonb_build_object('code', v_code, 'name', v_prev.name, 'permissions', v_prev.permissions),
      jsonb_build_object('code', v_code, 'name', v_name, 'permissions', p_permissions));
  ELSE
    INSERT INTO public.admin_role_templates (code, name, description, permissions, is_system, is_active, created_by)
    VALUES (v_code, v_name, nullif(btrim(p_description), ''), coalesce(p_permissions, '{}'::text[]), false, true, auth.uid());

    PERFORM public.write_audit('role_template.created', 'admin_role_template', NULL, NULL,
      jsonb_build_object('code', v_code, 'name', v_name, 'permissions', p_permissions));
  END IF;

  RETURN v_code;
END
$$;

CREATE OR REPLACE FUNCTION public.role_template_clone(
  p_source_code text,
  p_new_code    text,
  p_new_name    text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_src public.admin_role_templates;
BEGIN
  PERFORM public.assert_super_admin();
  SELECT * INTO v_src FROM public.admin_role_templates WHERE code = p_source_code;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Source template % not found', p_source_code USING ERRCODE = 'P0002';
  END IF;
  RETURN public.role_template_upsert(
    p_new_code,
    p_new_name,
    coalesce(v_src.description, 'Cloned from ' || v_src.name),
    v_src.permissions,
    false
  );
END
$$;

CREATE OR REPLACE FUNCTION public.role_template_set_archived(
  p_code     text,
  p_archived boolean,
  p_reason   text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_tpl   public.admin_role_templates;
  v_in_use integer;
BEGIN
  PERFORM public.assert_super_admin();
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Reason is required' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_tpl FROM public.admin_role_templates WHERE code = p_code FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Template not found' USING ERRCODE = 'P0002'; END IF;
  IF v_tpl.is_system THEN RAISE EXCEPTION 'Built-in templates cannot be archived' USING ERRCODE = '42501'; END IF;

  IF p_archived THEN
    SELECT count(*) INTO v_in_use
      FROM public.profiles
     WHERE applied_template_code = p_code AND role = 'admin' AND status = 'active';
    IF v_in_use > 0 THEN
      RAISE EXCEPTION 'Template is assigned to % active admin(s). Reassign them first.', v_in_use USING ERRCODE = '23514';
    END IF;
  END IF;

  UPDATE public.admin_role_templates
     SET is_active = NOT p_archived,
         archived_at = CASE WHEN p_archived THEN now() ELSE NULL END,
         updated_at = now()
   WHERE code = p_code;

  PERFORM public.write_audit(
    CASE WHEN p_archived THEN 'role_template.archived' ELSE 'role_template.restored' END,
    'admin_role_template', NULL,
    jsonb_build_object('code', p_code, 'is_active', v_tpl.is_active),
    jsonb_build_object('code', p_code, 'is_active', NOT p_archived, 'reason', btrim(p_reason))
  );
END
$$;

CREATE OR REPLACE FUNCTION public.role_template_bulk_archive(
  p_codes      text[],
  p_archived   boolean,
  p_reason     text,
  p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_code     text;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_fail     integer := 0;
  v_batch_id uuid;
  v_op       text := CASE WHEN p_archived THEN 'archive' ELSE 'restore' END;
  v_hash     text;
BEGIN
  PERFORM public.assert_super_admin();
  IF coalesce(cardinality(p_codes), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Select between 1 and 100 templates' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Reason is required' USING ERRCODE = '22023';
  END IF;
  v_hash := md5(p_codes::text || p_archived::text);

  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'roles' AND operation = v_op AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN
      RAISE EXCEPTION 'Idempotency key conflict with different payload' USING ERRCODE = '23505';
    END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_code IN ARRAY (SELECT array_agg(DISTINCT x ORDER BY x) FROM unnest(p_codes) x) LOOP
    BEGIN
      PERFORM public.role_template_set_archived(v_code, p_archived, p_reason);
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_code, 'status', 'succeeded', 'message', CASE WHEN p_archived THEN 'Archived' ELSE 'Restored' END);
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_code, 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'roles', v_op, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- Upgrade admin_apply_template to track applied_template_code and optionally replace permissions
CREATE OR REPLACE FUNCTION public.admin_apply_template(
  p_user uuid,
  p_code text,
  p_mode text DEFAULT 'merge'
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_perms text[];
  v_n     integer;
BEGIN
  PERFORM public.assert_super_admin();
  IF p_user = auth.uid() THEN
    RAISE EXCEPTION 'You cannot modify your own permissions' USING ERRCODE = '42501';
  END IF;
  IF (SELECT role FROM public.profiles WHERE id = p_user) IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'Template can only be applied to an Admin account' USING ERRCODE = '22023';
  END IF;
  SELECT permissions INTO v_perms FROM public.admin_role_templates WHERE code = p_code AND is_active;
  IF v_perms IS NULL THEN
    RAISE EXCEPTION 'Unknown or inactive template %', p_code USING ERRCODE = '22023';
  END IF;

  IF p_mode = 'replace' THEN
    DELETE FROM public.admin_permissions WHERE user_id = p_user;
  END IF;

  INSERT INTO public.admin_permissions (user_id, module, action, granted_by)
  SELECT p_user, split_part(k, '.', 1), split_part(k, '.', 2), auth.uid()
    FROM unnest(v_perms) k
   WHERE EXISTS (
     SELECT 1 FROM public.permission_catalog c
      WHERE c.module = split_part(k, '.', 1) AND c.action = split_part(k, '.', 2)
   )
  ON CONFLICT (user_id, module, action) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  UPDATE public.profiles SET applied_template_code = p_code WHERE id = p_user;

  PERFORM public.write_audit('admin.template_applied', 'profile', p_user, NULL,
    jsonb_build_object('template', p_code, 'mode', p_mode, 'added', v_n));
  RETURN v_n;
END
$$;

-- Update roles_overview() to include custom templates & usage counts
CREATE OR REPLACE FUNCTION public.roles_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_counts          jsonb;
  v_catalog         jsonb;
  v_role_perms      jsonb;
  v_custom_override bigint;
  v_history         jsonb;
  v_templates       jsonb;
BEGIN
  PERFORM public.assert_permission('roles', 'view');

  SELECT jsonb_build_object(
    'super_admin', count(*) FILTER (WHERE role = 'super_admin'),
    'admin',       count(*) FILTER (WHERE role = 'admin'),
    'reviewer',    count(*) FILTER (WHERE role = 'reviewer'),
    'member',      count(*) FILTER (WHERE role = 'member')
  ) INTO v_counts FROM public.profiles;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'module', module, 'action', action, 'label', label, 'sort_order', sort_order
  ) ORDER BY sort_order, module, action), '[]'::jsonb)
  INTO v_catalog FROM public.permission_catalog;

  SELECT jsonb_build_object(
    'super_admin', (SELECT coalesce(jsonb_agg(module || '.' || action ORDER BY sort_order), '[]'::jsonb) FROM public.permission_catalog),
    'admin',       coalesce((SELECT jsonb_agg(module || '.' || action ORDER BY module, action) FROM public.role_permissions WHERE role = 'admin' AND allowed), '[]'::jsonb),
    'reviewer',    coalesce((SELECT jsonb_agg(module || '.' || action ORDER BY module, action) FROM public.role_permissions WHERE role = 'reviewer' AND allowed), '[]'::jsonb),
    'member',      coalesce((SELECT jsonb_agg(module || '.' || action ORDER BY module, action) FROM public.role_permissions WHERE role = 'member' AND allowed), '[]'::jsonb)
  ) INTO v_role_perms;

  SELECT count(DISTINCT p.id) INTO v_custom_override
    FROM public.profiles p
   WHERE p.role = 'admin';

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'code', t.code,
    'name', t.name,
    'description', t.description,
    'permissions', t.permissions,
    'is_system', t.is_system,
    'is_active', t.is_active,
    'archived_at', t.archived_at,
    'usage_count', (SELECT count(*) FROM public.profiles p WHERE p.applied_template_code = t.code AND p.role = 'admin'),
    'updated_at', t.updated_at
  ) ORDER BY t.is_system DESC, t.is_active DESC, t.name), '[]'::jsonb)
  INTO v_templates
  FROM public.admin_role_templates t;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', a.id,
    'actor_name', coalesce(pr.full_name, 'Super Admin'),
    'action', a.action,
    'created_at', a.created_at,
    'summary', coalesce(a.after ->> 'role', a.after ->> 'code')
  ) ORDER BY a.created_at DESC), '[]'::jsonb)
  INTO v_history
  FROM (
    SELECT * FROM public.audit_logs
     WHERE action LIKE 'role.%'
        OR action LIKE 'role_template.%'
        OR action LIKE 'admin.permissions%'
        OR action LIKE 'admin.template%'
     ORDER BY created_at DESC
     LIMIT 20
  ) a
  LEFT JOIN public.profiles pr ON pr.id = a.actor_id;

  RETURN jsonb_build_object(
    'roles', jsonb_build_array(
      jsonb_build_object('role', 'super_admin', 'title', 'Super Admin', 'description', 'Full implicit access across every module and governance control.', 'userCount', coalesce((v_counts ->> 'super_admin')::int, 0), 'locked', true),
      jsonb_build_object('role', 'admin',       'title', 'Admin',       'description', 'Admin permissions are assigned per person on the Admins page (or via templates).', 'userCount', coalesce((v_counts ->> 'admin')::int, 0), 'locked', true),
      jsonb_build_object('role', 'reviewer',    'title', 'Reviewer',    'description', 'Operational reviewer access for approval queues and payment checks.', 'userCount', coalesce((v_counts ->> 'reviewer')::int, 0)),
      jsonb_build_object('role', 'member',      'title', 'Member',      'description', 'Self-service balances, chit dues, emergency requests, and statements.', 'userCount', coalesce((v_counts ->> 'member')::int, 0))
    ),
    'catalog', v_catalog,
    'role_permissions', v_role_perms,
    'templates', v_templates,
    'custom_override_count', v_custom_override,
    'history', v_history
  );
END
$$;

-- 5. Members Single & Bulk Lifecycle -----------------------------------------
ALTER TABLE public.members
  ADD COLUMN IF NOT EXISTS archived_at     timestamptz,
  ADD COLUMN IF NOT EXISTS archived_reason text;

DROP TRIGGER IF EXISTS members_touch ON public.members;
CREATE TRIGGER members_touch
  BEFORE UPDATE ON public.members
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE OR REPLACE FUNCTION public.member_create(
  p_full_name    text,
  p_email        text DEFAULT NULL,
  p_phone        text DEFAULT NULL,
  p_notes        text DEFAULT NULL,
  p_auto_approve boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_name   text := btrim(coalesce(p_full_name, ''));
  v_email  text := nullif(lower(btrim(coalesce(p_email, ''))), '');
  v_phone  text := nullif(btrim(coalesce(p_phone, '')), '');
  v_id     uuid;
  v_num    text;
BEGIN
  IF NOT (public.has_permission('members', 'create') OR public.has_permission('members', 'edit')) THEN
    RAISE EXCEPTION 'Permission denied: members / create' USING ERRCODE = '42501';
  END IF;
  IF length(v_name) NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Full name must be 2-120 characters' USING ERRCODE = '22023';
  END IF;
  IF v_email IS NOT NULL AND v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
    RAISE EXCEPTION 'Invalid email address' USING ERRCODE = '22023';
  END IF;

  IF p_auto_approve THEN
    v_num := 'ZKC-' || nextval('public.member_number_seq');
  END IF;

  INSERT INTO public.members (
    full_name, email, phone, status, approval_status, member_number, notes, approved_by, approved_at
  ) VALUES (
    v_name, v_email, v_phone, 'active',
    CASE WHEN p_auto_approve THEN 'approved' ELSE 'pending' END,
    v_num, nullif(btrim(p_notes), ''),
    CASE WHEN p_auto_approve THEN auth.uid() ELSE NULL END,
    CASE WHEN p_auto_approve THEN now() ELSE NULL END
  )
  RETURNING id INTO v_id;

  IF p_auto_approve THEN
    PERFORM public.ensure_member_wallet(v_id);
  END IF;

  PERFORM public.write_audit('member.created', 'member', v_id, NULL,
    jsonb_build_object('full_name', v_name, 'email', v_email, 'member_number', v_num, 'approved', p_auto_approve));
  RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION public.member_update_profile_admin(
  p_member_id           uuid,
  p_full_name           text DEFAULT NULL,
  p_email               text DEFAULT NULL,
  p_phone               text DEFAULT NULL,
  p_kyc_status          text DEFAULT NULL,
  p_notes               text DEFAULT NULL,
  p_expected_updated_at timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_m public.members;
BEGIN
  PERFORM public.assert_permission('members', 'edit');
  SELECT * INTO v_m FROM public.members WHERE id = p_member_id FOR UPDATE;
  IF NOT FOUND OR v_m.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Member not found or archived' USING ERRCODE = 'P0002';
  END IF;
  IF p_expected_updated_at IS NOT NULL AND date_trunc('milliseconds', v_m.updated_at) <> date_trunc('milliseconds', p_expected_updated_at) THEN
    RAISE EXCEPTION 'Member record changed concurrently; refresh and retry' USING ERRCODE = '40001';
  END IF;
  IF p_kyc_status IS NOT NULL AND p_kyc_status NOT IN ('pending', 'verified', 'rejected') THEN
    RAISE EXCEPTION 'Invalid KYC status %', p_kyc_status USING ERRCODE = '22023';
  END IF;

  UPDATE public.members
     SET full_name  = coalesce(nullif(btrim(p_full_name), ''), full_name),
         email      = CASE WHEN p_email IS NULL THEN email ELSE nullif(lower(btrim(p_email)), '') END,
         phone      = CASE WHEN p_phone IS NULL THEN phone ELSE nullif(btrim(p_phone), '') END,
         kyc_status = coalesce(p_kyc_status, kyc_status),
         notes      = CASE WHEN p_notes IS NULL THEN notes ELSE nullif(btrim(p_notes), '') END,
         updated_at = now()
   WHERE id = p_member_id;

  PERFORM public.write_audit('member.updated', 'member', p_member_id,
    jsonb_build_object('full_name', v_m.full_name, 'email', v_m.email, 'phone', v_m.phone, 'kyc_status', v_m.kyc_status),
    jsonb_build_object('full_name', coalesce(nullif(btrim(p_full_name), ''), v_m.full_name),
                       'email', CASE WHEN p_email IS NULL THEN v_m.email ELSE nullif(lower(btrim(p_email)), '') END,
                       'phone', CASE WHEN p_phone IS NULL THEN v_m.phone ELSE nullif(btrim(p_phone), '') END,
                       'kyc_status', coalesce(p_kyc_status, v_m.kyc_status)));
END
$$;

CREATE OR REPLACE FUNCTION public.member_archive_blockers(p_member_id uuid)
RETURNS text[]
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_blockers text[] := '{}';
  v_avail    bigint := 0;
  v_pend     bigint := 0;
  v_lock     bigint := 0;
BEGIN
  SELECT coalesce(available_paise, 0), coalesce(pending_paise, 0), coalesce(locked_paise, 0)
    INTO v_avail, v_pend, v_lock
    FROM public.wallet_accounts WHERE member_id = p_member_id;

  IF v_avail <> 0 OR v_pend <> 0 OR v_lock <> 0 THEN
    v_blockers := v_blockers || 'Non-zero wallet balance (settle/withdraw before archiving)';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.transaction_meta
     WHERE member_id = p_member_id AND status = 'pending'
  ) THEN
    v_blockers := v_blockers || 'Pending financial transactions exist';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.chit_installments
     WHERE member_id = p_member_id AND status IN ('pending', 'overdue')
  ) THEN
    v_blockers := v_blockers || 'Unpaid or overdue chit installments exist';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.chit_members cm
      JOIN public.chit_groups g ON g.id = cm.group_id
     WHERE cm.member_id = p_member_id AND cm.status = 'active'
       AND g.deleted_at IS NULL AND g.status IN ('enrolling', 'active')
  ) THEN
    v_blockers := v_blockers || 'Active chit group participation exists';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.emergency_loans WHERE member_id = p_member_id AND status = 'active'
  ) OR EXISTS (
    SELECT 1 FROM public.emergency_requests WHERE member_id = p_member_id AND stage IN ('submitted', 'review', 'approved', 'disbursed', 'repaying')
  ) THEN
    v_blockers := v_blockers || 'Open emergency loan or assistance request exists';
  END IF;

  RETURN v_blockers;
END
$$;

CREATE OR REPLACE FUNCTION public.member_archive(p_member_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_m        public.members;
  v_blockers text[];
BEGIN
  IF NOT (public.has_permission('members', 'delete') OR public.has_permission('members', 'edit')) THEN
    RAISE EXCEPTION 'Permission denied: members / delete' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Archive reason is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_m FROM public.members WHERE id = p_member_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Member not found' USING ERRCODE = 'P0002'; END IF;
  IF v_m.deleted_at IS NOT NULL THEN RAISE EXCEPTION 'Member is already archived' USING ERRCODE = '23514'; END IF;

  -- Protect linked staff profiles from silent disable via member archive
  IF EXISTS (SELECT 1 FROM public.profiles WHERE member_id = p_member_id AND role <> 'member') THEN
    RAISE EXCEPTION 'Member is linked to a staff/admin profile; remove staff role first' USING ERRCODE = '23514';
  END IF;

  v_blockers := public.member_archive_blockers(p_member_id);
  IF cardinality(v_blockers) > 0 THEN
    RAISE EXCEPTION 'Cannot archive member: %', array_to_string(v_blockers, '; ') USING ERRCODE = '23514';
  END IF;

  UPDATE public.members
     SET deleted_at = now(),
         archived_at = now(),
         archived_reason = btrim(p_reason),
         status = 'inactive',
         updated_at = now()
   WHERE id = p_member_id;

  -- Disable linked member portal login immediately
  UPDATE public.profiles
     SET status = 'suspended',
         suspended_at = now(),
         suspended_reason = 'Archived: ' || btrim(p_reason),
         session_revoked_at = now()
   WHERE member_id = p_member_id AND role = 'member';

  PERFORM public.write_audit('member.archived', 'member', p_member_id,
    jsonb_build_object('status', v_m.status, 'approval_status', v_m.approval_status),
    jsonb_build_object('deleted_at', now(), 'reason', btrim(p_reason)));
END
$$;

CREATE OR REPLACE FUNCTION public.member_restore(p_member_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_m public.members;
BEGIN
  IF NOT (public.has_permission('members', 'delete') OR public.has_permission('members', 'edit')) THEN
    RAISE EXCEPTION 'Permission denied: members / restore' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Restore reason is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_m FROM public.members WHERE id = p_member_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Member not found' USING ERRCODE = 'P0002'; END IF;
  IF v_m.deleted_at IS NULL THEN RAISE EXCEPTION 'Member is not archived' USING ERRCODE = '23514'; END IF;

  UPDATE public.members
     SET deleted_at = NULL,
         archived_at = NULL,
         archived_reason = NULL,
         status = 'active',
         updated_at = now()
   WHERE id = p_member_id;

  UPDATE public.profiles
     SET status = 'active',
         suspended_at = NULL,
         suspended_reason = NULL
   WHERE member_id = p_member_id AND role = 'member' AND suspended_reason LIKE 'Archived:%';

  PERFORM public.write_audit('member.restored', 'member', p_member_id,
    jsonb_build_object('deleted_at', v_m.deleted_at),
    jsonb_build_object('deleted_at', NULL, 'reason', btrim(p_reason)));
END
$$;

CREATE OR REPLACE FUNCTION public.member_hard_delete_unused(
  p_member_id    uuid,
  p_reason       text,
  p_confirm_text text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_m public.members;
BEGIN
  PERFORM public.assert_super_admin();
  IF btrim(coalesce(p_confirm_text, '')) <> 'DELETE' THEN
    RAISE EXCEPTION 'Type DELETE to confirm permanent removal of unused member' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 5 THEN
    RAISE EXCEPTION 'Mandatory reason (min 5 chars) is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_m FROM public.members WHERE id = p_member_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Member not found' USING ERRCODE = 'P0002'; END IF;

  IF EXISTS (SELECT 1 FROM public.profiles WHERE member_id = p_member_id AND role <> 'member') THEN
    RAISE EXCEPTION 'Cannot delete member linked to staff account' USING ERRCODE = '23514';
  END IF;

  IF EXISTS (SELECT 1 FROM public.transaction_meta WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.accounts WHERE owner_member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.chit_members WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.chit_installments WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.chit_draws WHERE winner_member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.chit_payouts WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.emergency_requests WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.emergency_loans WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.zf_contributions WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.zf_distribution_lines WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.expenses WHERE requester_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.wallet_adjustments WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.payment_requests WHERE member_id = p_member_id)
     OR EXISTS (SELECT 1 FROM public.withdrawal_requests WHERE member_id = p_member_id) THEN
    RAISE EXCEPTION 'Member has historical financial or domain records; archive instead' USING ERRCODE = '23514';
  END IF;

  UPDATE public.profiles SET member_id = NULL WHERE member_id = p_member_id AND role = 'member';
  DELETE FROM public.wallet_status WHERE member_id = p_member_id;
  DELETE FROM public.member_bank_accounts WHERE member_id = p_member_id;
  DELETE FROM public.members WHERE id = p_member_id;

  PERFORM public.write_audit('member.hard_deleted', 'member', p_member_id,
    jsonb_build_object('full_name', v_m.full_name, 'email', v_m.email, 'member_number', v_m.member_number),
    jsonb_build_object('deleted', true, 'reason', btrim(p_reason)));
END
$$;

-- Drop old 4-arg member_list before creating expanded version (avoid signature ambiguity)
DROP FUNCTION IF EXISTS public.member_list(text, text, integer, integer);
CREATE OR REPLACE FUNCTION public.member_list(
  p_search           text DEFAULT NULL,
  p_status           text DEFAULT NULL,
  p_limit            integer DEFAULT 25,
  p_offset           integer DEFAULT 0,
  p_include_archived boolean DEFAULT false
)
RETURNS TABLE (
  id               uuid,
  user_id          uuid,
  member_number    text,
  full_name        text,
  email            text,
  phone            text,
  status           text,
  kyc_status       text,
  joined_at        timestamptz,
  last_sign_in_at  timestamptz,
  notes            text,
  rejection_reason text,
  deleted_at       timestamptz,
  updated_at       timestamptz,
  total_count      bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_q text := nullif(btrim(coalesce(p_search, '')), '');
BEGIN
  PERFORM public.assert_permission('members', 'view');
  RETURN QUERY
  SELECT m.id,
         p.id AS user_id,
         m.member_number,
         m.full_name,
         m.email,
         m.phone,
         CASE
           WHEN m.deleted_at IS NOT NULL THEN 'archived'
           WHEN m.status = 'inactive' THEN 'inactive'
           ELSE m.approval_status
         END AS status,
         m.kyc_status,
         m.joined_at,
         u.last_sign_in_at,
         m.notes,
         m.rejection_reason,
         m.deleted_at,
         m.updated_at,
         count(*) OVER () AS total_count
    FROM public.members m
    LEFT JOIN public.profiles p ON p.member_id = m.id
    LEFT JOIN auth.users u ON u.id = p.id
   WHERE ((p_include_archived AND m.deleted_at IS NOT NULL) OR (NOT p_include_archived AND m.deleted_at IS NULL) OR p_status = 'archived')
     AND (
       p_status IS NULL OR p_status = ''
       OR (p_status = 'archived' AND m.deleted_at IS NOT NULL)
       OR (p_status = 'inactive' AND m.deleted_at IS NULL AND m.status = 'inactive')
       OR (p_status NOT IN ('archived', 'inactive') AND m.deleted_at IS NULL AND m.approval_status = p_status)
     )
     AND (
       v_q IS NULL
       OR m.full_name ILIKE '%' || v_q || '%'
       OR coalesce(m.email, '') ILIKE '%' || v_q || '%'
       OR coalesce(m.phone, '') ILIKE '%' || v_q || '%'
       OR coalesce(m.member_number, '') ILIKE '%' || v_q || '%'
     )
   ORDER BY (m.approval_status = 'pending' AND m.deleted_at IS NULL) DESC, m.joined_at DESC
   LIMIT greatest(1, least(coalesce(p_limit, 25), 100))
   OFFSET greatest(coalesce(p_offset, 0), 0);
END
$$;

-- Bulk members preflight (read-only) & execute (atomic batch, max 100)
CREATE OR REPLACE FUNCTION public.bulk_members_preflight(
  p_ids       uuid[],
  p_operation text,
  p_patch     jsonb DEFAULT '{}'::jsonb
)
RETURNS TABLE (
  id       uuid,
  label    text,
  eligible boolean,
  reason   text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id       uuid;
  v_m        public.members;
  v_blockers text[];
BEGIN
  PERFORM public.assert_permission('members', 'view');
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Select between 1 and 100 members' USING ERRCODE = '22023';
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    SELECT * INTO v_m FROM public.members m WHERE m.id = v_id;
    IF NOT FOUND THEN
      id := v_id; label := v_id::text; eligible := false; reason := 'Unknown member ID'; RETURN NEXT;
      CONTINUE;
    END IF;

    id := v_m.id;
    label := v_m.full_name;
    eligible := true;
    reason := 'Eligible';

    IF p_operation = 'archive' THEN
      IF v_m.deleted_at IS NOT NULL THEN
        eligible := false; reason := 'Already archived';
      ELSIF EXISTS (SELECT 1 FROM public.profiles pr WHERE pr.member_id = v_m.id AND pr.role <> 'member') THEN
        eligible := false; reason := 'Linked to staff/admin account';
      ELSE
        v_blockers := public.member_archive_blockers(v_m.id);
        IF cardinality(v_blockers) > 0 THEN
          eligible := false; reason := array_to_string(v_blockers, '; ');
        END IF;
      END IF;
    ELSIF p_operation = 'restore' THEN
      IF v_m.deleted_at IS NULL THEN eligible := false; reason := 'Not archived'; END IF;
    ELSIF p_operation = 'approve' THEN
      IF v_m.deleted_at IS NOT NULL OR v_m.approval_status = 'approved' THEN
        eligible := false; reason := CASE WHEN v_m.deleted_at IS NOT NULL THEN 'Archived' ELSE 'Already approved' END;
      END IF;
    ELSIF p_operation IN ('activate', 'inactivate', 'suspend', 'edit_kyc', 'edit_notes', 'remind') THEN
      IF v_m.deleted_at IS NOT NULL THEN eligible := false; reason := 'Archived'; END IF;
    ELSE
      eligible := false; reason := 'Unsupported operation';
    END IF;

    RETURN NEXT;
  END LOOP;
END
$$;

CREATE OR REPLACE FUNCTION public.bulk_members_execute(
  p_ids               uuid[],
  p_operation         text,
  p_patch             jsonb DEFAULT '{}'::jsonb,
  p_expected_versions jsonb DEFAULT '{}'::jsonb,
  p_reason            text DEFAULT '',
  p_request_id        text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_sorted   uuid[];
  v_id       uuid;
  v_m        public.members;
  v_exp      text;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_batch_id uuid;
  v_hash     text;
BEGIN
  IF p_operation IN ('archive', 'restore') THEN
    IF NOT (public.has_permission('members', 'delete') OR public.has_permission('members', 'edit')) THEN
      RAISE EXCEPTION 'Permission denied: members / delete' USING ERRCODE = '42501';
    END IF;
  ELSE
    PERFORM public.assert_permission('members', 'edit');
  END IF;

  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100
     OR array_position(p_ids, NULL::uuid) IS NOT NULL
     OR (SELECT count(DISTINCT x) FROM unnest(p_ids) x) <> cardinality(p_ids) THEN
    RAISE EXCEPTION 'Provide 1-100 unique non-null member IDs' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Mandatory reason (min 3 chars) is required' USING ERRCODE = '22023';
  END IF;
  IF coalesce(btrim(p_request_id), '') = '' THEN
    RAISE EXCEPTION 'requestId is required' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('approve', 'activate', 'inactivate', 'suspend', 'archive', 'restore', 'edit_kyc', 'edit_notes', 'remind') THEN
    RAISE EXCEPTION 'Unsupported member bulk operation %', p_operation USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation || coalesce(p_patch, '{}'::jsonb)::text);
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'members' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN
      RAISE EXCEPTION 'Idempotency conflict: requestId reused with different payload' USING ERRCODE = '23505';
    END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  SELECT array_agg(x ORDER BY x) INTO v_sorted FROM unnest(p_ids) x;

  -- Deterministic lock order & atomic execution: any failure rolls back whole batch
  FOR v_m IN
    SELECT * FROM public.members WHERE id = ANY(v_sorted) ORDER BY id FOR UPDATE
  LOOP
    v_exp := p_expected_versions ->> v_m.id::text;
    IF v_exp IS NOT NULL AND date_trunc('milliseconds', v_m.updated_at) <> date_trunc('milliseconds', v_exp::timestamptz) THEN
      RAISE EXCEPTION 'Stale version for member %', v_m.full_name USING ERRCODE = '40001';
    END IF;

    IF p_operation = 'approve' THEN
      PERFORM public.approve_member(v_m.id);
    ELSIF p_operation = 'activate' THEN
      PERFORM public.member_set_status(v_m.id, 'approved', btrim(p_reason));
    ELSIF p_operation = 'inactivate' THEN
      PERFORM public.member_set_status(v_m.id, 'inactive', btrim(p_reason));
    ELSIF p_operation = 'suspend' THEN
      PERFORM public.member_set_status(v_m.id, 'suspended', btrim(p_reason));
    ELSIF p_operation = 'archive' THEN
      PERFORM public.member_archive(v_m.id, btrim(p_reason));
    ELSIF p_operation = 'restore' THEN
      PERFORM public.member_restore(v_m.id, btrim(p_reason));
    ELSIF p_operation = 'edit_kyc' THEN
      PERFORM public.member_update_profile_admin(v_m.id, NULL, NULL, NULL, p_patch ->> 'kyc_status', NULL, NULL);
    ELSIF p_operation = 'edit_notes' THEN
      PERFORM public.member_update_notes(v_m.id, coalesce(p_patch ->> 'notes', ''));
    ELSIF p_operation = 'remind' THEN
      INSERT INTO public.notifications (member_id, title, body, kind)
      VALUES (
        v_m.id,
        coalesce(nullif(btrim(p_patch ->> 'title'), ''), 'Club Reminder'),
        coalesce(nullif(btrim(p_patch ->> 'body'), ''), btrim(p_reason)),
        'info'
      );
    END IF;

    v_ok := v_ok + 1;
    v_results := v_results || jsonb_build_object('id', v_m.id, 'label', v_m.full_name, 'status', 'succeeded', 'message', p_operation || ' applied');
  END LOOP;

  IF v_ok <> cardinality(v_sorted) THEN
    RAISE EXCEPTION 'One or more member IDs were not found' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'members', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok, v_ok, 0, v_results)
  RETURNING id INTO v_batch_id;

  PERFORM public.write_audit('members.bulk_' || p_operation, 'bulk_operation_batch', v_batch_id, NULL,
    jsonb_build_object('count', v_ok, 'reason', btrim(p_reason)));

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- 6. Admins Single & Bulk Lifecycle ------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_update_profile(
  p_user_id             uuid,
  p_full_name           text DEFAULT NULL,
  p_phone               text DEFAULT NULL,
  p_approval_limit_paise bigint DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_p public.profiles;
BEGIN
  PERFORM public.assert_super_admin();
  SELECT * INTO v_p FROM public.profiles WHERE id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'P0002'; END IF;
  IF v_p.role = 'super_admin' AND p_user_id <> auth.uid() THEN
    RAISE EXCEPTION 'Cannot edit another Super Admin profile here' USING ERRCODE = '42501';
  END IF;
  IF p_approval_limit_paise IS NOT NULL AND p_approval_limit_paise < 0 THEN
    RAISE EXCEPTION 'Approval limit cannot be negative' USING ERRCODE = '22023';
  END IF;

  UPDATE public.profiles
     SET full_name = coalesce(nullif(btrim(p_full_name), ''), full_name),
         phone     = CASE WHEN p_phone IS NULL THEN phone ELSE nullif(btrim(p_phone), '') END,
         approval_limit_paise = coalesce(p_approval_limit_paise, approval_limit_paise),
         updated_at = now()
   WHERE id = p_user_id;

  PERFORM public.write_audit('admin.profile_updated', 'profile', p_user_id,
    jsonb_build_object('full_name', v_p.full_name, 'phone', v_p.phone, 'approval_limit_paise', v_p.approval_limit_paise),
    jsonb_build_object('full_name', coalesce(nullif(btrim(p_full_name), ''), v_p.full_name),
                       'phone', CASE WHEN p_phone IS NULL THEN v_p.phone ELSE nullif(btrim(p_phone), '') END,
                       'approval_limit_paise', coalesce(p_approval_limit_paise, v_p.approval_limit_paise)));
END
$$;

CREATE OR REPLACE FUNCTION public.admin_revoke_sessions(
  p_user_id uuid,
  p_reason  text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_p public.profiles;
BEGIN
  PERFORM public.assert_super_admin();
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Use sign out to end your own session' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Reason is required' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_p FROM public.profiles WHERE id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'P0002'; END IF;

  UPDATE public.profiles SET session_revoked_at = now(), updated_at = now() WHERE id = p_user_id;

  BEGIN
    DELETE FROM auth.refresh_tokens WHERE user_id::text = p_user_id::text;
    DELETE FROM auth.sessions WHERE user_id = p_user_id;
  EXCEPTION WHEN insufficient_privilege OR undefined_table THEN
    NULL;
  END;

  PERFORM public.write_audit('admin.sessions_revoked', 'profile', p_user_id, NULL,
    jsonb_build_object('reason', btrim(p_reason)));
END
$$;

CREATE OR REPLACE FUNCTION public.admin_reset_temp_password(
  p_user_id       uuid,
  p_temp_password text,
  p_reason        text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions, pg_temp
AS $$
DECLARE
  v_p public.profiles;
BEGIN
  PERFORM public.assert_super_admin();
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Change your own password via account settings' USING ERRCODE = '42501';
  END IF;
  IF length(coalesce(p_temp_password, '')) < 10 THEN
    RAISE EXCEPTION 'Temporary password must be at least 10 characters' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Reason is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_p FROM public.profiles WHERE id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found' USING ERRCODE = 'P0002'; END IF;
  IF v_p.role = 'super_admin' THEN
    RAISE EXCEPTION 'Cannot reset another Super Admin password here' USING ERRCODE = '42501';
  END IF;

  UPDATE auth.users
     SET encrypted_password = crypt(p_temp_password, gen_salt('bf', 10)),
         updated_at = now()
   WHERE id = p_user_id;

  PERFORM public.admin_revoke_sessions(p_user_id, 'Password reset: ' || btrim(p_reason));
  PERFORM public.write_audit('admin.password_reset', 'profile', p_user_id, NULL,
    jsonb_build_object('reason', btrim(p_reason)));
END
$$;

CREATE OR REPLACE FUNCTION public.bulk_admins_preflight(
  p_ids       uuid[],
  p_operation text,
  p_patch     jsonb DEFAULT '{}'::jsonb
)
RETURNS TABLE (
  id       uuid,
  label    text,
  eligible boolean,
  reason   text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_p  public.profiles;
BEGIN
  PERFORM public.assert_super_admin();
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Select between 1 and 100 admins' USING ERRCODE = '22023';
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    SELECT * INTO v_p FROM public.profiles WHERE id = v_id;
    IF NOT FOUND THEN
      id := v_id; label := v_id::text; eligible := false; reason := 'Unknown profile'; RETURN NEXT;
      CONTINUE;
    END IF;
    id := v_p.id;
    label := coalesce(v_p.full_name, v_p.email, v_p.id::text);
    eligible := true;
    reason := 'Eligible';

    IF v_p.id = auth.uid() THEN
      eligible := false; reason := 'Self-action blocked';
    ELSIF v_p.role = 'super_admin' THEN
      eligible := false; reason := 'Super Admin account protected';
    ELSIF v_p.role NOT IN ('admin', 'reviewer') THEN
      eligible := false; reason := 'Not an admin account';
    ELSIF p_operation = 'suspend' AND v_p.status = 'suspended' THEN
      eligible := false; reason := 'Already suspended';
    ELSIF p_operation = 'reactivate' AND v_p.status = 'active' THEN
      eligible := false; reason := 'Already active';
    ELSIF p_operation = 'apply_template' AND v_p.role <> 'admin' THEN
      eligible := false; reason := 'Templates apply to admin role only';
    END IF;

    RETURN NEXT;
  END LOOP;
END
$$;

CREATE OR REPLACE FUNCTION public.bulk_admins_execute(
  p_ids        uuid[],
  p_operation  text,
  p_patch      jsonb DEFAULT '{}'::jsonb,
  p_reason     text DEFAULT '',
  p_request_id text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_sorted   uuid[];
  v_p        public.profiles;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_batch_id uuid;
  v_hash     text;
  v_tpl      text;
BEGIN
  PERFORM public.assert_super_admin();
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100
     OR array_position(p_ids, NULL::uuid) IS NOT NULL
     OR (SELECT count(DISTINCT x) FROM unnest(p_ids) x) <> cardinality(p_ids) THEN
    RAISE EXCEPTION 'Provide 1-100 unique admin IDs' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Reason is required' USING ERRCODE = '22023';
  END IF;
  IF coalesce(btrim(p_request_id), '') = '' THEN
    RAISE EXCEPTION 'requestId is required' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('suspend', 'reactivate', 'remove', 'apply_template', 'revoke_sessions') THEN
    RAISE EXCEPTION 'Unsupported admin bulk operation %', p_operation USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation || coalesce(p_patch, '{}'::jsonb)::text);
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'admins' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN
      RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505';
    END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  SELECT array_agg(x ORDER BY x) INTO v_sorted FROM unnest(p_ids) x;

  FOR v_p IN
    SELECT * FROM public.profiles WHERE id = ANY(v_sorted) ORDER BY id FOR UPDATE
  LOOP
    IF v_p.id = auth.uid() THEN
      RAISE EXCEPTION 'Self-modification is forbidden in bulk operations' USING ERRCODE = '42501';
    END IF;
    IF v_p.role = 'super_admin' THEN
      RAISE EXCEPTION 'Super Admin accounts cannot be modified in bulk' USING ERRCODE = '42501';
    END IF;

    IF p_operation = 'suspend' THEN
      PERFORM public.admin_set_status(v_p.id, 'suspended', btrim(p_reason));
    ELSIF p_operation = 'reactivate' THEN
      PERFORM public.admin_set_status(v_p.id, 'active', btrim(p_reason));
    ELSIF p_operation = 'remove' THEN
      PERFORM public.admin_remove(v_p.id, btrim(p_reason));
    ELSIF p_operation = 'revoke_sessions' THEN
      PERFORM public.admin_revoke_sessions(v_p.id, btrim(p_reason));
    ELSIF p_operation = 'apply_template' THEN
      v_tpl := p_patch ->> 'template_code';
      PERFORM public.admin_apply_template(v_p.id, v_tpl, coalesce(p_patch ->> 'mode', 'merge'));
    END IF;

    v_ok := v_ok + 1;
    v_results := v_results || jsonb_build_object(
      'id', v_p.id,
      'label', coalesce(v_p.full_name, v_p.email),
      'status', 'succeeded',
      'message', p_operation || ' applied'
    );
  END LOOP;

  IF v_ok <> cardinality(v_sorted) THEN
    RAISE EXCEPTION 'Unknown admin ID in selection' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'admins', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok, v_ok, 0, v_results)
  RETURNING id INTO v_batch_id;

  PERFORM public.write_audit('admins.bulk_' || p_operation, 'bulk_operation_batch', v_batch_id, NULL,
    jsonb_build_object('count', v_ok, 'reason', btrim(p_reason)));

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- 7. Grants (default-deny) ----------------------------------------------------
REVOKE ALL ON FUNCTION
  public.role_template_upsert(text, text, text, text[], boolean),
  public.role_template_clone(text, text, text),
  public.role_template_set_archived(text, boolean, text),
  public.role_template_bulk_archive(text[], boolean, text, text),
  public.admin_apply_template(uuid, text, text),
  public.roles_overview(),
  public.member_create(text, text, text, text, boolean),
  public.member_update_profile_admin(uuid, text, text, text, text, text, timestamptz),
  public.member_archive_blockers(uuid),
  public.member_archive(uuid, text),
  public.member_restore(uuid, text),
  public.member_hard_delete_unused(uuid, text, text),
  public.member_list(text, text, integer, integer, boolean),
  public.bulk_members_preflight(uuid[], text, jsonb),
  public.bulk_members_execute(uuid[], text, jsonb, jsonb, text, text),
  public.admin_update_profile(uuid, text, text, bigint),
  public.admin_revoke_sessions(uuid, text),
  public.admin_reset_temp_password(uuid, text, text),
  public.bulk_admins_preflight(uuid[], text, jsonb),
  public.bulk_admins_execute(uuid[], text, jsonb, text, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.role_template_upsert(text, text, text, text[], boolean),
  public.role_template_clone(text, text, text),
  public.role_template_set_archived(text, boolean, text),
  public.role_template_bulk_archive(text[], boolean, text, text),
  public.admin_apply_template(uuid, text, text),
  public.roles_overview(),
  public.member_create(text, text, text, text, boolean),
  public.member_update_profile_admin(uuid, text, text, text, text, text, timestamptz),
  public.member_archive(uuid, text),
  public.member_restore(uuid, text),
  public.member_hard_delete_unused(uuid, text, text),
  public.member_list(text, text, integer, integer, boolean),
  public.bulk_members_preflight(uuid[], text, jsonb),
  public.bulk_members_execute(uuid[], text, jsonb, jsonb, text, text),
  public.admin_update_profile(uuid, text, text, bigint),
  public.admin_revoke_sessions(uuid, text),
  public.admin_reset_temp_password(uuid, text, text),
  public.bulk_admins_preflight(uuid[], text, jsonb),
  public.bulk_admins_execute(uuid[], text, jsonb, text, text)
  TO authenticated;



-- -----------------------------------------------------------------------------
-- SECTION FROM: 20_finance_categories_transactions.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 20_finance_categories_transactions.sql
-- Run after 01-19.
-- Covers:
--   1. Shared category lock discipline in record_money_event, approve_money_event,
--      reject_money_event, and reverse_transaction (eliminating category deactivation races).
--   2. Member requirement check for member-routed categories in record_money_event.
--   3. Custom Finance category list (with usage/pending counts), update, activate/deactivate,
--      and bulk management (protecting seeded codes, routing, and pending transactions).
--   4. transaction_detail(), cancel_pending_transaction(), and idempotent bulk_transaction_action()
--      (tag, note, reject, cancel_pending; bulk approve/void disabled unless explicitly enabled).
-- =============================================================================


INSERT INTO public.platform_settings (key, value, description) VALUES
  ('enable_bulk_financial_approve', 'false', 'Allow bulk financial posting/approval/reversal (default false for safety)')
ON CONFLICT (key) DO NOTHING;

-- 1. Money Engine: shared category lock + member-route validation ------------
CREATE OR REPLACE FUNCTION public.record_money_event(
  p_category_code   text,
  p_member_id       uuid,
  p_amount_paise    bigint,
  p_method          text DEFAULT 'upi',
  p_external_ref    text DEFAULT NULL,
  p_note            text DEFAULT NULL,
  p_idempotency_key uuid DEFAULT NULL,
  p_linked_type     text DEFAULT NULL,
  p_linked_id       uuid DEFAULT NULL,
  p_occurred_at     timestamptz DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cat       public.transaction_categories;
  v_route     public.category_routing;
  v_txn       uuid;
  v_existing  uuid;
  v_status    text;
  v_reference text;
  v_required  integer;
BEGIN
  -- Coordinate with category activation/deactivation
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('zytuna-finance-categories', 0));

  SELECT * INTO v_cat FROM public.transaction_categories WHERE code = p_category_code;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Unknown category %', p_category_code USING ERRCODE = '22023';
  END IF;
  IF NOT v_cat.is_active THEN
    RAISE EXCEPTION 'Category % is inactive', p_category_code USING ERRCODE = '22023';
  END IF;

  PERFORM public.assert_permission(v_cat.module, 'create');

  IF p_amount_paise IS NULL OR p_amount_paise <= 0 THEN
    RAISE EXCEPTION 'Amount must be greater than zero' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_route FROM public.category_routing WHERE category_id = v_cat.id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No routing configured for %', v_cat.code USING ERRCODE = '22023';
  END IF;

  IF (coalesce(v_route.intake_debit_kind, '') LIKE 'member_%'
      OR coalesce(v_route.intake_credit_kind, '') LIKE 'member_%'
      OR coalesce(v_route.final_debit_kind, '') LIKE 'member_%'
      OR coalesce(v_route.final_credit_kind, '') LIKE 'member_%')
     AND p_member_id IS NULL THEN
    RAISE EXCEPTION 'A member must be selected for category %', v_cat.name USING ERRCODE = '22023';
  END IF;

  IF p_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.members
       WHERE id = p_member_id AND status = 'active' AND deleted_at IS NULL
    ) THEN
      RAISE EXCEPTION 'Member is not active' USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.wallet_status ws
       WHERE ws.member_id = p_member_id AND ws.status = 'frozen'
    ) THEN
      RAISE EXCEPTION 'Wallet is frozen for this member' USING ERRCODE = '22023';
    END IF;
  END IF;

  IF p_method IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.payment_methods WHERE code = p_method AND is_active
  ) THEN
    RAISE EXCEPTION 'Unknown or inactive payment method %', p_method USING ERRCODE = '22023';
  END IF;

  IF p_idempotency_key IS NOT NULL THEN
    SELECT transaction_id INTO v_existing
      FROM public.transaction_meta WHERE idempotency_key = p_idempotency_key;
    IF v_existing IS NOT NULL THEN
      RETURN v_existing;
    END IF;
  END IF;

  IF p_external_ref IS NOT NULL AND btrim(p_external_ref) <> ''
     AND coalesce(public.setting('duplicate_utr', 'block'), 'block') = 'block' THEN
    IF EXISTS (
      SELECT 1 FROM public.transaction_meta
       WHERE external_ref = btrim(p_external_ref) AND method = p_method
    ) THEN
      RAISE EXCEPTION 'Duplicate reference % for %', p_external_ref, p_method USING ERRCODE = '23505';
    END IF;
  END IF;

  IF v_cat.code IN ('ADJUSTMENT', 'REVERSAL') THEN
    RAISE EXCEPTION 'Use adjust_wallet_balance() / void_transaction() for %', v_cat.code;
  END IF;

  v_status := CASE WHEN v_route.auto_post THEN 'completed' ELSE 'pending' END;
  v_reference := public.next_reference('ZF');

  INSERT INTO public.ledger_transactions (reference, occurred_at, description, created_by)
  VALUES (v_reference, coalesce(p_occurred_at, now()), coalesce(nullif(btrim(p_note), ''), v_cat.name), auth.uid())
  RETURNING id INTO v_txn;

  INSERT INTO public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction, method,
    external_ref, status, note, linked_type, linked_id, idempotency_key, requested_by
  ) VALUES (
    v_txn, v_cat.id, v_cat.module, p_member_id, p_amount_paise, v_cat.direction, p_method,
    nullif(btrim(p_external_ref), ''), v_status, nullif(btrim(p_note), ''), p_linked_type, p_linked_id, p_idempotency_key, auth.uid()
  );

  PERFORM public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'intake');

  IF v_route.auto_post THEN
    PERFORM public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'final');
    PERFORM public.assert_balanced(v_txn);
  END IF;

  IF NOT v_route.auto_post AND NOT v_cat.requires_approval THEN
    UPDATE public.transaction_meta SET status = 'completed', decided_at = now(), decided_by = auth.uid()
     WHERE transaction_id = v_txn;
    v_status := 'completed';
    PERFORM public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'final');
    PERFORM public.assert_balanced(v_txn);
  END IF;

  v_required := public.required_approvals_for(p_amount_paise);

  IF v_status = 'pending' THEN
    IF v_cat.code = 'WALLET_WITHDRAWAL' THEN
      INSERT INTO public.withdrawal_requests (transaction_id, member_id, amount_paise, requested_by)
      VALUES (v_txn, p_member_id, p_amount_paise, auth.uid())
      ON CONFLICT (transaction_id) DO NOTHING;
    ELSE
      INSERT INTO public.payment_requests (
        transaction_id, category_id, member_id, amount_paise, method, external_ref,
        note, domain_type, domain_id, requested_by
      ) VALUES (
        v_txn, v_cat.id, p_member_id, p_amount_paise, p_method, nullif(btrim(p_external_ref), ''),
        nullif(btrim(p_note), ''), p_linked_type, p_linked_id, auth.uid()
      )
      ON CONFLICT (transaction_id) DO NOTHING;
    END IF;

    INSERT INTO public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
    VALUES ('transaction', v_txn, 'pending', auth.uid(), v_required)
    ON CONFLICT DO NOTHING;
  END IF;

  PERFORM public.write_audit('transaction.recorded', 'transaction', v_txn, NULL,
    jsonb_build_object('category', v_cat.code, 'amount_paise', p_amount_paise, 'status', v_status));

  RETURN v_txn;
END
$$;

-- Also wrap approve_money_event & reverse_transaction with shared category lock
CREATE OR REPLACE FUNCTION public.approve_money_event(
  p_transaction_id uuid,
  p_note           text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta       public.transaction_meta;
  v_cat        public.transaction_categories;
  v_route      public.category_routing;
  v_approval   public.approvals;
  v_required   integer;
  v_count      integer;
  v_final_legs integer;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('zytuna-finance-categories', 0));

  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction % not found', p_transaction_id; END IF;
  IF v_meta.status <> 'pending' THEN
    RAISE EXCEPTION 'Transaction % is %, not pending', p_transaction_id, v_meta.status;
  END IF;

  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = v_meta.category_id;
  PERFORM public.assert_permission(v_cat.module, 'approve');

  IF v_meta.member_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.wallet_status WHERE member_id = v_meta.member_id AND status = 'frozen'
  ) THEN
    RAISE EXCEPTION 'Wallet is frozen for this member';
  END IF;

  SELECT * INTO v_approval
    FROM public.approvals
   WHERE entity_type = 'transaction' AND entity_id = p_transaction_id
   ORDER BY created_at
   LIMIT 1
   FOR UPDATE;

  IF v_approval.id IS NULL THEN
    INSERT INTO public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
    VALUES ('transaction', p_transaction_id, 'pending', v_meta.requested_by,
            public.required_approvals_for(v_meta.amount_paise))
    RETURNING * INTO v_approval;
  END IF;

  IF v_approval.required_approvals > 1 THEN
    IF EXISTS (
      SELECT 1 FROM public.approval_steps
       WHERE approval_id = v_approval.id AND approver_id = auth.uid()
    ) THEN
      RAISE EXCEPTION 'A distinct second approver is required for this amount' USING ERRCODE = '42501';
    END IF;
  END IF;

  INSERT INTO public.approval_steps (approval_id, approver_id, decision, note)
  VALUES (v_approval.id, auth.uid(), 'approved', p_note)
  ON CONFLICT (approval_id, approver_id) DO NOTHING;

  v_required := v_approval.required_approvals;
  SELECT count(*) INTO v_count FROM public.approval_steps
   WHERE approval_id = v_approval.id AND decision = 'approved';

  IF v_count < v_required THEN
    PERFORM public.write_audit('transaction.approval_cast', 'transaction', p_transaction_id, NULL,
      jsonb_build_object('approvals', v_count, 'required', v_required));
    RETURN 'awaiting_second_approver';
  END IF;

  SELECT count(*) INTO v_final_legs
    FROM public.ledger_entries
   WHERE transaction_id = p_transaction_id
     AND memo = 'final';

  SELECT * INTO v_route FROM public.category_routing WHERE category_id = v_cat.id;

  IF v_final_legs = 0 THEN
    PERFORM public.post_routed_legs(p_transaction_id, v_route, v_meta.member_id, v_meta.amount_paise, 'final');
    PERFORM public.assert_balanced(p_transaction_id);
  END IF;

  UPDATE public.transaction_meta
     SET status = 'completed', decided_by = auth.uid(), decided_at = now()
   WHERE transaction_id = p_transaction_id;

  UPDATE public.approvals SET status = 'approved' WHERE id = v_approval.id;

  PERFORM public.apply_domain_approval(p_transaction_id);

  PERFORM public.write_audit('transaction.approved', 'transaction', p_transaction_id,
    jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'completed'));

  INSERT INTO public.notifications (member_id, title, body, kind)
  SELECT v_meta.member_id, 'Payment completed', c.name || ' Â· ' || (v_meta.amount_paise / 100)::text || ' INR', 'success'
    FROM public.transaction_categories c
   WHERE c.id = v_meta.category_id AND v_meta.member_id IS NOT NULL;

  RETURN 'completed';
END
$$;

-- 2. Custom Finance Category Management RPCs ---------------------------------
CREATE OR REPLACE FUNCTION public.finance_categories_list(p_include_inactive boolean DEFAULT true)
RETURNS TABLE (
  id                 uuid,
  code               text,
  name               text,
  direction          text,
  module             text,
  requires_approval  boolean,
  is_active          boolean,
  custom_finance     boolean,
  description        text,
  final_debit_kind   text,
  final_credit_kind  text,
  target_fund_module text,
  auto_post          boolean,
  usage_count        bigint,
  pending_count      bigint,
  updated_at         timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF public.current_role_name() NOT IN ('super_admin', 'admin', 'reviewer') THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT tc.id,
         tc.code,
         tc.name,
         tc.direction,
         tc.module,
         tc.requires_approval,
         tc.is_active,
         tc.custom_finance,
         tc.description,
         cr.final_debit_kind,
         cr.final_credit_kind,
         cr.target_fund_module,
         cr.auto_post,
         coalesce((SELECT count(*) FROM public.transaction_meta tm WHERE tm.category_id = tc.id), 0) AS usage_count,
         coalesce((SELECT count(*) FROM public.transaction_meta tm WHERE tm.category_id = tc.id AND tm.status = 'pending'), 0) AS pending_count,
         tc.updated_at
    FROM public.transaction_categories tc
    LEFT JOIN public.category_routing cr ON cr.category_id = tc.id
   WHERE p_include_inactive OR tc.is_active
   ORDER BY tc.custom_finance ASC, tc.is_active DESC, tc.name ASC;
END
$$;

CREATE OR REPLACE FUNCTION public.zytuna_update_finance_category(
  p_id                  uuid,
  p_name                text,
  p_description         text DEFAULT NULL,
  p_expected_updated_at timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cat  public.transaction_categories;
  v_name text := btrim(coalesce(p_name, ''));
BEGIN
  PERFORM public.assert_super_admin();
  IF length(v_name) NOT BETWEEN 2 AND 100 OR length(coalesce(p_description, '')) > 1000 THEN
    RAISE EXCEPTION 'Invalid category name or description' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Category not found' USING ERRCODE = 'P0002'; END IF;
  IF NOT v_cat.custom_finance THEN
    RAISE EXCEPTION 'Seeded categories are protected and cannot be renamed' USING ERRCODE = '42501';
  END IF;
  IF p_expected_updated_at IS NOT NULL
     AND date_trunc('milliseconds', v_cat.updated_at) <> date_trunc('milliseconds', p_expected_updated_at) THEN
    RAISE EXCEPTION 'Category was modified concurrently; refresh and retry' USING ERRCODE = '40001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.transaction_categories WHERE lower(name) = lower(v_name) AND id <> p_id) THEN
    RAISE EXCEPTION 'Category name already exists' USING ERRCODE = '23505';
  END IF;

  UPDATE public.transaction_categories
     SET name = v_name,
         description = nullif(btrim(p_description), ''),
         updated_at = now()
   WHERE id = p_id;

  PERFORM public.write_audit('finance_category.updated', 'transaction_category', p_id,
    jsonb_build_object('name', v_cat.name, 'description', v_cat.description),
    jsonb_build_object('name', v_name, 'description', nullif(btrim(p_description), '')));
END
$$;

CREATE OR REPLACE FUNCTION public.zytuna_set_finance_category_active(
  p_id     uuid,
  p_active boolean,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cat   public.transaction_categories;
  v_route public.category_routing;
BEGIN
  PERFORM public.assert_super_admin();
  IF length(btrim(coalesce(p_reason, ''))) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'Reason (min 3 characters) is required' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Category not found' USING ERRCODE = 'P0002'; END IF;
  IF NOT v_cat.custom_finance THEN
    RAISE EXCEPTION 'Built-in seeded categories cannot be deactivated here' USING ERRCODE = '42501';
  END IF;

  IF p_active THEN
    SELECT * INTO v_route FROM public.category_routing WHERE category_id = p_id;
    IF NOT FOUND OR v_route.final_debit_kind IS NULL OR v_route.final_credit_kind IS NULL THEN
      RAISE EXCEPTION 'Cannot activate category without verified ledger routing' USING ERRCODE = '23514';
    END IF;
    IF NOT v_cat.requires_approval THEN
      RAISE EXCEPTION 'Custom Finance categories require mandatory approval routing' USING ERRCODE = '23514';
    END IF;
  ELSE
    IF EXISTS (SELECT 1 FROM public.transaction_meta WHERE category_id = p_id AND status = 'pending') THEN
      RAISE EXCEPTION 'Category has pending financial records; approve or cancel them first' USING ERRCODE = '23514';
    END IF;
  END IF;

  UPDATE public.transaction_categories SET is_active = p_active, updated_at = now() WHERE id = p_id;

  PERFORM public.write_audit(
    CASE WHEN p_active THEN 'finance_category.activated' ELSE 'finance_category.deactivated' END,
    'transaction_category', p_id,
    jsonb_build_object('active', v_cat.is_active),
    jsonb_build_object('active', p_active, 'reason', btrim(p_reason))
  );
END
$$;

CREATE OR REPLACE FUNCTION public.zytuna_bulk_finance_categories(
  p_ids        uuid[],
  p_operation  text,
  p_patch      jsonb DEFAULT '{}'::jsonb,
  p_reason     text DEFAULT '',
  p_request_id text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_sorted   uuid[];
  r          public.transaction_categories%ROWTYPE;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_batch_id uuid;
  v_hash     text;
  v_prefix   text;
BEGIN
  PERFORM public.assert_super_admin();
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100
     OR array_position(p_ids, NULL::uuid) IS NOT NULL
     OR (SELECT count(DISTINCT x) FROM unnest(p_ids) x) <> cardinality(p_ids) THEN
    RAISE EXCEPTION 'Provide 1-100 unique category IDs' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 OR coalesce(btrim(p_request_id), '') = '' THEN
    RAISE EXCEPTION 'Reason and requestId are required' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('activate', 'deactivate', 'rename_prefix') THEN
    RAISE EXCEPTION 'Unsupported operation %', p_operation USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation || coalesce(p_patch, '{}'::jsonb)::text);
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'finance_categories' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  SELECT array_agg(x ORDER BY x) INTO v_sorted FROM unnest(p_ids) x;

  FOR r IN SELECT * FROM public.transaction_categories WHERE id = ANY(v_sorted) ORDER BY id FOR UPDATE LOOP
    IF NOT r.custom_finance THEN
      RAISE EXCEPTION 'Seeded category % is protected', r.code USING ERRCODE = '42501';
    END IF;
    IF p_operation = 'activate' THEN
      PERFORM public.zytuna_set_finance_category_active(r.id, true, p_reason);
    ELSIF p_operation = 'deactivate' THEN
      PERFORM public.zytuna_set_finance_category_active(r.id, false, p_reason);
    ELSIF p_operation = 'rename_prefix' THEN
      v_prefix := btrim(coalesce(p_patch ->> 'prefix', ''));
      IF length(v_prefix) = 0 THEN RAISE EXCEPTION 'Prefix is required' USING ERRCODE = '22023'; END IF;
      PERFORM public.zytuna_update_finance_category(r.id, v_prefix || ' ' || r.name, r.description, r.updated_at);
    END IF;

    v_ok := v_ok + 1;
    v_results := v_results || jsonb_build_object('id', r.id, 'label', r.name, 'status', 'succeeded', 'message', p_operation || ' applied');
  END LOOP;

  IF v_ok <> cardinality(v_sorted) THEN
    RAISE EXCEPTION 'Unknown category ID in selection' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'finance_categories', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok, v_ok, 0, v_results)
  RETURNING id INTO v_batch_id;

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- 3. Transaction Detail, Cancel Pending & Upgraded Bulk Actions --------------
CREATE OR REPLACE FUNCTION public.transaction_detail(p_transaction_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta public.transaction_meta;
  v_lt   public.ledger_transactions;
  v_cat  public.transaction_categories;
  v_mem  public.members;
BEGIN
  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction not found' USING ERRCODE = 'P0002'; END IF;

  IF v_meta.member_id IS DISTINCT FROM public.current_member_id() THEN
    PERFORM public.assert_permission('transactions', 'view');
  END IF;

  SELECT * INTO v_lt FROM public.ledger_transactions WHERE id = p_transaction_id;
  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = v_meta.category_id;
  IF v_meta.member_id IS NOT NULL THEN
    SELECT * INTO v_mem FROM public.members WHERE id = v_meta.member_id;
  END IF;

  RETURN jsonb_build_object(
    'transaction_id', v_meta.transaction_id,
    'reference', v_lt.reference,
    'occurred_at', v_lt.occurred_at,
    'description', v_lt.description,
    'reversal_of', v_lt.reversal_of,
    'category_code', v_cat.code,
    'category_name', v_cat.name,
    'module', v_meta.module,
    'direction', v_meta.direction,
    'amount_paise', v_meta.amount_paise,
    'method', v_meta.method,
    'external_ref', v_meta.external_ref,
    'status', v_meta.status,
    'note', v_meta.note,
    'tags', v_meta.tags,
    'member_id', v_meta.member_id,
    'member_name', v_mem.full_name,
    'member_number', v_mem.member_number,
    'rejection_reason', v_meta.rejection_reason,
    'created_at', v_meta.created_at,
    'decided_at', v_meta.decided_at,
    'legs', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', le.id,
        'account_code', a.code,
        'account_name', a.name,
        'debit_paise', le.debit_paise,
        'credit_paise', le.credit_paise,
        'memo', le.memo
      ) ORDER BY le.created_at, le.id)
      FROM public.ledger_entries le
      JOIN public.accounts a ON a.id = le.account_id
      WHERE le.transaction_id = p_transaction_id
    ), '[]'::jsonb),
    'approval_steps', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'approver_name', coalesce(pr.full_name, pr.email, 'Staff'),
        'decision', s.decision,
        'note', s.note,
        'decided_at', s.decided_at
      ) ORDER BY s.decided_at)
      FROM public.approvals ap
      JOIN public.approval_steps s ON s.approval_id = ap.id
      LEFT JOIN public.profiles pr ON pr.id = s.approver_id
      WHERE ap.entity_type = 'transaction' AND ap.entity_id = p_transaction_id
    ), '[]'::jsonb),
    'attachments', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', att.id,
        'file_name', att.file_name,
        'mime_type', att.mime_type,
        'storage_path', att.storage_path,
        'created_at', att.created_at
      ) ORDER BY att.created_at)
      FROM public.attachments att
      WHERE att.entity_type = 'transaction' AND att.entity_id = p_transaction_id
    ), '[]'::jsonb)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.cancel_pending_transaction(
  p_transaction_id uuid,
  p_reason         text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta public.transaction_meta;
  v_rev  uuid;
BEGIN
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Cancellation reason (min 3 chars) is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction not found' USING ERRCODE = 'P0002'; END IF;
  IF v_meta.status <> 'pending' THEN
    RAISE EXCEPTION 'Only pending transactions can be cancelled (current: %)', v_meta.status USING ERRCODE = '23514';
  END IF;

  PERFORM public.assert_permission(v_meta.module, 'approve');

  v_rev := public.reverse_transaction(p_transaction_id, 'Cancelled: ' || btrim(p_reason), 'rejected');

  UPDATE public.payment_requests
     SET status = 'cancelled', decided_by = auth.uid(), decided_at = now(), decision_reason = btrim(p_reason)
   WHERE transaction_id = p_transaction_id AND status = 'pending';

  UPDATE public.withdrawal_requests
     SET status = 'cancelled', decided_by = auth.uid(), decided_at = now(), decision_reason = btrim(p_reason)
   WHERE transaction_id = p_transaction_id AND status = 'pending';

  PERFORM public.write_audit('transaction.cancelled', 'transaction', p_transaction_id,
    jsonb_build_object('status', 'pending'),
    jsonb_build_object('status', 'rejected', 'reversal_id', v_rev, 'reason', btrim(p_reason)));

  RETURN v_rev;
END
$$;

DROP FUNCTION IF EXISTS public.bulk_transaction_action(uuid[], text, text);
CREATE OR REPLACE FUNCTION public.bulk_transaction_action(
  p_transaction_ids uuid[],
  p_action          text,
  p_reason          text DEFAULT NULL,
  p_request_id      text DEFAULT NULL
)
RETURNS TABLE (transaction_id uuid, ok boolean, message text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id          uuid;
  v_allow_fin   boolean := lower(coalesce(public.setting('enable_bulk_financial_approve', 'false'), 'false')) = 'true';
  v_meta        public.transaction_meta;
  v_existing    public.bulk_operation_batches;
  v_results     jsonb := '[]'::jsonb;
  v_ok          integer := 0;
  v_fail        integer := 0;
  v_hash        text;
BEGIN
  IF p_action NOT IN ('approve', 'reject', 'cancel_pending', 'void', 'tag', 'note') THEN
    RAISE EXCEPTION 'Unsupported bulk action %', p_action USING ERRCODE = '22023';
  END IF;
  IF coalesce(cardinality(p_transaction_ids), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Select between 1 and 100 transactions' USING ERRCODE = '22023';
  END IF;
  IF p_action IN ('approve', 'void') AND NOT v_allow_fin THEN
    RAISE EXCEPTION 'Bulk financial posting/reversal is disabled by policy; review items individually' USING ERRCODE = '42501';
  END IF;
  IF p_action IN ('reject', 'cancel_pending', 'void', 'note') AND length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'A reason or note (min 3 characters) is required' USING ERRCODE = '22023';
  END IF;

  PERFORM public.assert_permission(
    'transactions',
    CASE p_action
      WHEN 'approve'        THEN 'approve'
      WHEN 'reject'         THEN 'approve'
      WHEN 'cancel_pending' THEN 'approve'
      WHEN 'void'           THEN 'reverse'
      ELSE 'edit'
    END
  );

  v_hash := md5(p_transaction_ids::text || p_action || coalesce(p_reason, ''));
  IF coalesce(btrim(p_request_id), '') <> '' THEN
    SELECT * INTO v_existing
      FROM public.bulk_operation_batches
     WHERE actor_id = auth.uid() AND module = 'transactions' AND operation = p_action AND request_id = p_request_id;
    IF FOUND THEN
      IF v_existing.payload_hash <> v_hash THEN
        RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505';
      END IF;
      RETURN QUERY
      SELECT (r ->> 'id')::uuid, (r ->> 'status') = 'succeeded', r ->> 'message'
        FROM jsonb_array_elements(v_existing.results) r;
      RETURN;
    END IF;
  END IF;

  FOR v_id IN SELECT unnest(p_transaction_ids) ORDER BY 1 LOOP
    BEGIN
      SELECT * INTO v_meta FROM public.transaction_meta tm WHERE tm.transaction_id = v_id FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Transaction not found';
      END IF;

      IF p_action = 'approve' THEN
        PERFORM public.approve_money_event(v_id, p_reason);
        transaction_id := v_id; ok := true; message := 'approved';
      ELSIF p_action = 'reject' THEN
        PERFORM public.reject_money_event(v_id, btrim(p_reason));
        transaction_id := v_id; ok := true; message := 'rejected';
      ELSIF p_action = 'cancel_pending' THEN
        PERFORM public.cancel_pending_transaction(v_id, btrim(p_reason));
        transaction_id := v_id; ok := true; message := 'cancelled';
      ELSIF p_action = 'void' THEN
        PERFORM public.void_transaction(v_id, btrim(p_reason));
        transaction_id := v_id; ok := true; message := 'voided';
      ELSIF p_action = 'tag' THEN
        UPDATE public.transaction_meta
           SET tags = array(SELECT DISTINCT unnest(tags || btrim(coalesce(p_reason, 'tagged'))))
         WHERE transaction_meta.transaction_id = v_id;
        PERFORM public.write_audit('transaction.tagged', 'transaction', v_id, NULL, jsonb_build_object('tag', btrim(coalesce(p_reason, ''))));
        transaction_id := v_id; ok := true; message := 'tagged';
      ELSE
        UPDATE public.transaction_meta
           SET note = CASE WHEN note IS NULL OR note = '' THEN btrim(p_reason) ELSE note || ' | ' || btrim(p_reason) END
         WHERE transaction_meta.transaction_id = v_id;
        PERFORM public.write_audit('transaction.note_appended', 'transaction', v_id, NULL, jsonb_build_object('note', btrim(p_reason)));
        transaction_id := v_id; ok := true; message := 'note appended';
      END IF;

      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'succeeded', 'message', message);
      RETURN NEXT;
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      transaction_id := v_id; ok := false; message := SQLERRM;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'failed', 'message', SQLERRM);
      RETURN NEXT;
    END;
  END LOOP;

  IF coalesce(btrim(p_request_id), '') <> '' THEN
    INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
    VALUES (p_request_id, 'transactions', p_action, auth.uid(), v_hash, coalesce(btrim(p_reason), p_action), v_ok + v_fail, v_ok, v_fail, v_results);
  END IF;
END
$$;

-- 4. Grants ------------------------------------------------------------------
REVOKE ALL ON FUNCTION
  public.finance_categories_list(boolean),
  public.zytuna_update_finance_category(uuid, text, text, timestamptz),
  public.zytuna_set_finance_category_active(uuid, boolean, text),
  public.zytuna_bulk_deactivate_finance_categories(uuid[], text),
  public.zytuna_bulk_finance_categories(uuid[], text, jsonb, text, text),
  public.transaction_detail(uuid),
  public.cancel_pending_transaction(uuid, text),
  public.bulk_transaction_action(uuid[], text, text, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.finance_categories_list(boolean),
  public.zytuna_update_finance_category(uuid, text, text, timestamptz),
  public.zytuna_set_finance_category_active(uuid, boolean, text),
  public.zytuna_bulk_deactivate_finance_categories(uuid[], text),
  public.zytuna_bulk_finance_categories(uuid[], text, jsonb, text, text),
  public.transaction_detail(uuid),
  public.cancel_pending_transaction(uuid, text),
  public.bulk_transaction_action(uuid[], text, text, text)
  TO authenticated;



-- -----------------------------------------------------------------------------
-- SECTION FROM: 21_chit_upgrade_draws.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 21_chit_upgrade_draws.sql
-- Run after 01-20.
-- Covers:
--   1. Zero-commission chit group schema (description, rules, archived_at) &
--      shareable revocable draw links table (chit_draw_links, SHA-256 token hash).
--   2. Group lifecycle: chit_create_group (0 bp, hybrid/spin/manual, scheduled_draw_at),
--      chit_edit_group, chit_activate_group, chit_remove_member, chit_archive_group,
--      chit_bulk_enroll_members, chit_bulk_group_action.
--   3. Fixed eligibility & draw state machine:
--      - chit_eligible_members: detects missing cycle dues & pending verifications
--      - chit_run_spin: supports 'spin' & 'hybrid', cycle/actor-scoped idempotency
--      - chit_select_receiver_manual: creates PROVISIONAL 'drawn' row; hard-blocks
--        repeat winners & non-members from override
--      - chit_redraw: atomic void + respin preserving prior draw on error
--      - chit_confirm_draw: consistent locking, revalidates eligibility, creates at
--        most one chit_payouts row without marking cycle settled
--      - chit_settle_cycle: verifies full cycle collection & FUND-CHIT balance, posts
--        pending CHIT_PRIZE_PAYOUT; cycle marks 'settled' ONLY when approved/completed
--        inside apply_domain_approval()
--   4. Shareable dated draw viewer: chit_create_draw_link, chit_revoke_draw_link,
--      chit_public_draw_view (sanitized projection, zero PII).
-- =============================================================================


-- 1. Schema enhancements -----------------------------------------------------
ALTER TABLE public.chit_groups
  ADD COLUMN IF NOT EXISTS exclude_prior_receivers boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS all_continue_paying     boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS first_draw_at           timestamptz;

CREATE UNIQUE INDEX IF NOT EXISTS chit_payouts_one_prize_per_cycle
  ON public.chit_payouts (cycle_id)
  WHERE kind = 'prize';

CREATE TABLE IF NOT EXISTS public.chit_draw_links (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  group_id     uuid NOT NULL REFERENCES public.chit_groups (id) ON DELETE CASCADE,
  cycle_id     uuid NOT NULL REFERENCES public.chit_cycles (id) ON DELETE CASCADE,
  token_hash   text NOT NULL UNIQUE,
  label        text,
  require_auth boolean NOT NULL DEFAULT true,
  expires_at   timestamptz NOT NULL,
  revoked_at   timestamptz,
  created_by   uuid REFERENCES public.profiles (id),
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS chit_draw_links_cycle_idx
  ON public.chit_draw_links (cycle_id, revoked_at, expires_at);

ALTER TABLE public.chit_draw_links ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS staff_read_chit_draw_links ON public.chit_draw_links;
CREATE POLICY staff_read_chit_draw_links ON public.chit_draw_links
  FOR SELECT TO authenticated
  USING (public.has_permission('chit', 'view'));

REVOKE ALL ON public.chit_draw_links FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.chit_draw_links TO authenticated;

-- 2. Group creation, editing, activation, enrollment & archive ---------------
DROP FUNCTION IF EXISTS public.chit_create_group(text, integer, integer, bigint, integer, smallint, smallint, text, boolean, smallint, date);
CREATE OR REPLACE FUNCTION public.chit_create_group(
  p_name                      text,
  p_total_cycles              integer,
  p_member_slots              integer,
  p_monthly_installment_paise bigint,
  p_commission_bp             integer DEFAULT 0,
  p_due_day                   smallint DEFAULT 24,
  p_grace_days                smallint DEFAULT 0,
  p_receiver_method           text DEFAULT 'hybrid',
  p_require_paid_up           boolean DEFAULT true,
  p_max_redraws               smallint DEFAULT 1,
  p_start_date                date DEFAULT current_date,
  p_description               text DEFAULT NULL,
  p_first_draw_at             timestamptz DEFAULT NULL,
  p_exclude_prior_receivers   boolean DEFAULT true,
  p_all_continue_paying       boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id     uuid;
  v_method text := lower(btrim(coalesce(p_receiver_method, 'hybrid')));
BEGIN
  PERFORM public.assert_permission('chit', 'create');

  IF coalesce(btrim(p_name), '') = '' THEN
    RAISE EXCEPTION 'Group name is required' USING ERRCODE = '22023';
  END IF;
  IF p_member_slots IS NULL OR p_member_slots NOT BETWEEN 2 AND 120 THEN
    RAISE EXCEPTION 'Member slots must be between 2 and 120' USING ERRCODE = '22023';
  END IF;
  IF p_total_cycles IS DISTINCT FROM p_member_slots THEN
    RAISE EXCEPTION 'Total cycles must equal member slots (1 slot = 1 cycle)' USING ERRCODE = '23514';
  END IF;
  IF p_monthly_installment_paise IS NULL OR p_monthly_installment_paise <= 0 THEN
    RAISE EXCEPTION 'Monthly installment must be positive' USING ERRCODE = '22023';
  END IF;
  IF coalesce(p_commission_bp, 0) <> 0 THEN
    RAISE EXCEPTION 'New chit groups must have zero commission' USING ERRCODE = '23514';
  END IF;
  IF v_method NOT IN ('spin', 'manual', 'hybrid') THEN
    RAISE EXCEPTION 'Receiver method must be spin, manual, or hybrid' USING ERRCODE = '22023';
  END IF;
  IF p_due_day NOT BETWEEN 1 AND 28 THEN
    RAISE EXCEPTION 'Due day must be between 1 and 28' USING ERRCODE = '22023';
  END IF;
  IF p_grace_days NOT BETWEEN 0 AND 10 THEN
    RAISE EXCEPTION 'Grace days must be between 0 and 10' USING ERRCODE = '22023';
  END IF;
  IF p_max_redraws NOT BETWEEN 0 AND 5 THEN
    RAISE EXCEPTION 'Max redraws must be between 0 and 5' USING ERRCODE = '22023';
  END IF;
  IF p_start_date IS NULL THEN
    RAISE EXCEPTION 'Group start date is required' USING ERRCODE = '22023';
  END IF;
  IF p_first_draw_at IS NOT NULL AND (p_first_draw_at AT TIME ZONE 'Asia/Kolkata')::date < p_start_date THEN
    RAISE EXCEPTION 'First scheduled draw time cannot precede group start date' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.chit_groups (
    name, description, status, total_cycles, member_slots, monthly_installment_paise,
    commission_bp, auction_method, due_day, grace_days, receiver_method,
    require_paid_up, max_redraws, start_date, first_draw_at,
    exclude_prior_receivers, all_continue_paying, created_by
  ) VALUES (
    btrim(p_name),
    nullif(btrim(p_description), ''),
    'enrolling',
    p_total_cycles,
    p_member_slots,
    p_monthly_installment_paise,
    0,
    'lottery',
    p_due_day,
    p_grace_days,
    v_method,
    coalesce(p_require_paid_up, true),
    p_max_redraws,
    p_start_date,
    p_first_draw_at,
    coalesce(p_exclude_prior_receivers, true),
    coalesce(p_all_continue_paying, true),
    auth.uid()
  )
  RETURNING id INTO v_id;

  IF p_start_date IS NOT NULL THEN
    PERFORM public.chit_schedule_cycles(v_id);
  END IF;

  PERFORM public.write_audit('chit.group_created', 'chit_group', v_id, NULL,
    jsonb_build_object('name', btrim(p_name), 'slots', p_member_slots, 'installment_paise', p_monthly_installment_paise,
                       'receiver_method', v_method, 'commission_bp', 0));
  RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION public.chit_schedule_cycles(p_group_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  g               public.chit_groups;
  v_n             integer;
  v_month_offset  integer;
  v_draw_time_ist time;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  SELECT * INTO g FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF g.start_date IS NULL THEN RAISE EXCEPTION 'Set the group start date first' USING ERRCODE = '22023'; END IF;

  -- DEF-03: If group start day > due_day (e.g. starts 26 Dec, due 24th), Cycle 1 starts next month (24 Jan)
  v_month_offset := CASE
    WHEN extract(day FROM g.start_date)::integer > g.due_day THEN 1
    ELSE 0
  END;

  -- Preserve configured Asia/Kolkata time-of-day across all recurring cycle draws (default 18:00 IST)
  v_draw_time_ist := CASE
    WHEN g.first_draw_at IS NOT NULL THEN (g.first_draw_at AT TIME ZONE 'Asia/Kolkata')::time
    ELSE time '18:00:00'
  END;

  INSERT INTO public.chit_cycles (group_id, cycle_no, due_date, scheduled_draw_at)
  SELECT g.id,
         n,
         (date_trunc('month', g.start_date) + make_interval(months => (n - 1) + v_month_offset) + make_interval(days => g.due_day - 1))::date AS due_dt,
         CASE
           WHEN n = 1 AND g.first_draw_at IS NOT NULL THEN g.first_draw_at
           ELSE (((date_trunc('month', g.start_date) + make_interval(months => (n - 1) + v_month_offset) + make_interval(days => g.due_day - 1))::date + v_draw_time_ist) AT TIME ZONE 'Asia/Kolkata')
         END
    FROM generate_series(1, g.total_cycles) n
  ON CONFLICT (group_id, cycle_no) DO UPDATE
    SET due_date = CASE
          WHEN chit_cycles.status = 'open' AND NOT EXISTS (SELECT 1 FROM public.chit_draws cd WHERE cd.cycle_id = chit_cycles.id)
          THEN excluded.due_date
          ELSE chit_cycles.due_date
        END,
        scheduled_draw_at = coalesce(chit_cycles.scheduled_draw_at, excluded.scheduled_draw_at);

  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END
$$;

CREATE OR REPLACE FUNCTION public.chit_edit_group(
  p_group_id        uuid,
  p_name            text DEFAULT NULL,
  p_description     text DEFAULT NULL,
  p_due_day         smallint DEFAULT NULL,
  p_grace_days      smallint DEFAULT NULL,
  p_receiver_method text DEFAULT NULL,
  p_max_redraws     smallint DEFAULT NULL,
  p_require_paid_up boolean DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  g public.chit_groups;
  v_method text;
BEGIN
  IF NOT (public.has_permission('chit', 'edit') OR public.has_permission('chit', 'create')) THEN
    RAISE EXCEPTION 'Permission denied: chit / edit' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO g FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF g.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Completed or cancelled groups cannot be edited' USING ERRCODE = '23514';
  END IF;

  v_method := coalesce(lower(btrim(p_receiver_method)), g.receiver_method);
  IF v_method NOT IN ('spin', 'manual', 'hybrid', 'auction') THEN
    RAISE EXCEPTION 'Invalid receiver method' USING ERRCODE = '22023';
  END IF;
  IF g.status = 'active' AND p_due_day IS NOT NULL AND p_due_day <> g.due_day THEN
    RAISE EXCEPTION 'Due day cannot be changed after activation' USING ERRCODE = '23514';
  END IF;

  UPDATE public.chit_groups
     SET name            = coalesce(nullif(btrim(p_name), ''), name),
         description     = CASE WHEN p_description IS NULL THEN description ELSE nullif(btrim(p_description), '') END,
         due_day         = coalesce(p_due_day, due_day),
         grace_days      = coalesce(p_grace_days, grace_days),
         receiver_method = v_method,
         max_redraws     = coalesce(p_max_redraws, max_redraws),
         require_paid_up = coalesce(p_require_paid_up, require_paid_up),
         updated_at      = now()
   WHERE id = p_group_id;

  PERFORM public.write_audit('chit.group_updated', 'chit_group', p_group_id,
    jsonb_build_object('name', g.name, 'receiver_method', g.receiver_method),
    jsonb_build_object('name', coalesce(nullif(btrim(p_name), ''), g.name), 'receiver_method', v_method));
END
$$;

-- Enroll only before activation; do not silently bypass explicit activation checks
CREATE OR REPLACE FUNCTION public.chit_enroll_member(
  p_group_id  uuid,
  p_member_id uuid,
  p_ticket_no integer DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group  public.chit_groups;
  v_ticket integer;
  v_count  integer;
  v_id     uuid;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  SELECT * INTO v_group FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF v_group.status NOT IN ('draft', 'enrolling') THEN
    RAISE EXCEPTION 'Members can only be enrolled while group is draft or enrolling' USING ERRCODE = '23514';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.members
     WHERE id = p_member_id AND deleted_at IS NULL AND status = 'active' AND approval_status = 'approved'
  ) THEN
    RAISE EXCEPTION 'Only active, approved members can join a chit group' USING ERRCODE = '22023';
  END IF;

  SELECT count(*) INTO v_count FROM public.chit_members WHERE group_id = p_group_id AND status = 'active';
  IF v_count >= v_group.member_slots THEN
    RAISE EXCEPTION 'All % slots in this chit group are filled', v_group.member_slots USING ERRCODE = '23514';
  END IF;

  v_ticket := coalesce(p_ticket_no, (SELECT coalesce(max(ticket_no), 0) + 1 FROM public.chit_members WHERE group_id = p_group_id));

  INSERT INTO public.chit_members (group_id, member_id, ticket_no, status)
  VALUES (p_group_id, p_member_id, v_ticket, 'active')
  ON CONFLICT (group_id, member_id) DO UPDATE
    SET status = 'active', ticket_no = excluded.ticket_no
  WHERE chit_members.status = 'removed'
  RETURNING id INTO v_id;

  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Member is already enrolled in this chit group' USING ERRCODE = '23505';
  END IF;

  PERFORM public.write_audit('chit.member_enrolled', 'chit_group', p_group_id, NULL,
    jsonb_build_object('member_id', p_member_id, 'ticket_no', v_ticket));
  RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION public.chit_remove_member(
  p_group_id  uuid,
  p_member_id uuid,
  p_reason    text DEFAULT 'Removed before activation'
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group public.chit_groups;
  v_cm    public.chit_members;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  SELECT * INTO v_group FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF v_group.status NOT IN ('draft', 'enrolling') THEN
    RAISE EXCEPTION 'Active participants cannot be removed after group activation' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_cm FROM public.chit_members WHERE group_id = p_group_id AND member_id = p_member_id AND status = 'active' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active slot not found for member' USING ERRCODE = 'P0002'; END IF;
  IF v_cm.is_prized THEN RAISE EXCEPTION 'Prized participant cannot be removed' USING ERRCODE = '23514'; END IF;
  IF EXISTS (SELECT 1 FROM public.chit_installments WHERE group_id = p_group_id AND member_id = p_member_id AND status = 'paid') THEN
    RAISE EXCEPTION 'Participant has paid installments and cannot be removed' USING ERRCODE = '23514';
  END IF;

  UPDATE public.chit_members SET status = 'removed' WHERE id = v_cm.id;
  PERFORM public.write_audit('chit.member_removed', 'chit_group', p_group_id,
    jsonb_build_object('member_id', p_member_id), jsonb_build_object('reason', btrim(coalesce(p_reason, ''))));
END
$$;

CREATE OR REPLACE FUNCTION public.chit_activate_group(p_group_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group   public.chit_groups;
  v_filled  integer;
  v_c1      uuid;
  v_dues    integer := 0;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  SELECT * INTO v_group FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF v_group.status NOT IN ('draft', 'enrolling') THEN
    RAISE EXCEPTION 'Group is already %', v_group.status USING ERRCODE = '23514';
  END IF;
  IF v_group.start_date IS NULL THEN
    RAISE EXCEPTION 'Schedule start date is required before activation' USING ERRCODE = '22023';
  END IF;

  SELECT count(DISTINCT member_id) INTO v_filled
    FROM public.chit_members WHERE group_id = p_group_id AND status = 'active';
  IF v_filled <> v_group.member_slots THEN
    RAISE EXCEPTION 'All % distinct member slots must be filled before activation (currently %)',
      v_group.member_slots, v_filled USING ERRCODE = '23514';
  END IF;

  PERFORM public.chit_schedule_cycles(p_group_id);

  UPDATE public.chit_groups SET status = 'active', updated_at = now() WHERE id = p_group_id;

  SELECT id INTO v_c1 FROM public.chit_cycles WHERE group_id = p_group_id AND cycle_no = 1;
  IF v_c1 IS NOT NULL THEN
    v_dues := public.chit_generate_cycle_dues(p_group_id, v_c1);
  END IF;

  PERFORM public.write_audit('chit.group_activated', 'chit_group', p_group_id,
    jsonb_build_object('status', v_group.status),
    jsonb_build_object('status', 'active', 'cycle1_dues_generated', v_dues));

  RETURN jsonb_build_object('status', 'active', 'cycle1_dues_generated', v_dues);
END
$$;

CREATE OR REPLACE FUNCTION public.chit_archive_group(p_group_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group public.chit_groups;
BEGIN
  IF NOT (public.has_permission('chit', 'delete') OR public.has_permission('chit', 'approve')) THEN
    RAISE EXCEPTION 'Permission denied: chit / delete' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Archive reason (min 3 chars) is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_group FROM public.chit_groups WHERE id = p_group_id FOR UPDATE;
  IF NOT FOUND OR v_group.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Chit group not found or already archived' USING ERRCODE = 'P0002';
  END IF;
  IF v_group.status = 'active' THEN
    RAISE EXCEPTION 'Active chit groups cannot be archived; settle or cancel first' USING ERRCODE = '23514';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.chit_installments WHERE group_id = p_group_id AND status = 'paid'
  ) AND v_group.status <> 'completed' THEN
    RAISE EXCEPTION 'Groups with paid installments cannot be archived before completion' USING ERRCODE = '23514';
  END IF;

  UPDATE public.chit_groups
     SET deleted_at = now(),
         archived_at = now(),
         updated_at = now()
   WHERE id = p_group_id;

  PERFORM public.write_audit('chit.group_archived', 'chit_group', p_group_id,
    jsonb_build_object('status', v_group.status),
    jsonb_build_object('archived', true, 'reason', btrim(p_reason)));
END
$$;

-- 3. Fixed Eligibility, Spin, Redraw, Provisional Manual & Confirmation ------
DROP FUNCTION IF EXISTS public.chit_eligible_members(uuid);
CREATE OR REPLACE FUNCTION public.chit_eligible_members(p_cycle_id uuid)
RETURNS TABLE (
  member_id       uuid,
  ticket_no       integer,
  full_name       text,
  eligible        boolean,
  reason          text,
  is_prized       boolean,
  paid_cycles     integer,
  unpaid_cycles   integer,
  pending_verify  integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
  PERFORM public.assert_permission('chit', 'view');

  RETURN QUERY
  SELECT cm.member_id,
         cm.ticket_no,
         m.full_name,
         (
           NOT cm.is_prized
           AND (
             NOT g.require_paid_up
             OR (
               coalesce(u.unpaid_cnt, 0) = 0
               AND coalesce(u.paid_cnt, 0) >= c.cycle_no
             )
           )
         ) AS eligible,
         CASE
           WHEN cm.is_prized THEN 'Already received (Cycle ' || coalesce(cm.prize_cycle_no::text, '?') || ')'
           WHEN g.require_paid_up AND coalesce(u.pending_ver_cnt, 0) > 0 THEN 'Payment pending verification'
           WHEN g.require_paid_up AND coalesce(u.unpaid_cnt, 0) > 0 THEN u.unpaid_cnt || ' installment(s) unpaid'
           WHEN g.require_paid_up AND coalesce(u.paid_cnt, 0) < c.cycle_no THEN 'Cycle dues not generated/paid'
           ELSE NULL
         END AS reason,
         cm.is_prized,
         coalesce(u.paid_cnt, 0)::integer AS paid_cycles,
         coalesce(u.unpaid_cnt, 0)::integer AS unpaid_cycles,
         coalesce(u.pending_ver_cnt, 0)::integer AS pending_verify
    FROM public.chit_cycles c
    JOIN public.chit_groups g ON g.id = c.group_id
    JOIN public.chit_members cm ON cm.group_id = g.id AND cm.status = 'active'
    JOIN public.members m ON m.id = cm.member_id
    LEFT JOIN LATERAL (
      SELECT count(*) FILTER (WHERE i.status = 'paid') AS paid_cnt,
             count(*) FILTER (WHERE i.status IN ('pending', 'overdue')) AS unpaid_cnt,
             count(*) FILTER (
               WHERE i.status IN ('pending', 'overdue')
                 AND EXISTS (
                   SELECT 1 FROM public.transaction_meta tm
                    WHERE tm.linked_type = 'chit_installment' AND tm.linked_id = i.id AND tm.status = 'pending'
                 )
             ) AS pending_ver_cnt
        FROM public.chit_installments i
        JOIN public.chit_cycles c2 ON c2.id = i.cycle_id
       WHERE i.member_id = cm.member_id AND i.group_id = g.id AND c2.cycle_no <= c.cycle_no
    ) u ON true
   WHERE c.id = p_cycle_id
   ORDER BY cm.ticket_no;
END
$$;

CREATE OR REPLACE FUNCTION public.chit_spin_internal(p_cycle_id uuid, p_idem text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions, pg_temp
AS $$
DECLARE
  v_ids   uuid[];
  v_elig  jsonb;
  v_n     integer;
  v_lim   bigint;
  v_r     bigint;
  v_b     bytea;
  v_idx   integer;
  v_win   uuid;
  v_draw  uuid;
  v_name  text;
  v_tk    integer;
  v_cycle public.chit_cycles;
  v_group public.chit_groups;
BEGIN
  SELECT * INTO v_cycle FROM public.chit_cycles WHERE id = p_cycle_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cycle not found' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO v_group FROM public.chit_groups WHERE id = v_cycle.group_id;
  IF v_group.status <> 'active' THEN
    RAISE EXCEPTION 'Chit group must be active before drawing' USING ERRCODE = '23514';
  END IF;
  IF v_cycle.status NOT IN ('open', 'auction') THEN
    RAISE EXCEPTION 'This cycle is not open for a draw' USING ERRCODE = '23514';
  END IF;

  SELECT array_agg(e.member_id ORDER BY e.ticket_no),
         jsonb_agg(jsonb_build_object('member_id', e.member_id, 'ticket_no', e.ticket_no, 'name', e.full_name) ORDER BY e.ticket_no)
    INTO v_ids, v_elig
    FROM public.chit_eligible_members(p_cycle_id) e
   WHERE e.eligible;

  v_n := coalesce(array_length(v_ids, 1), 0);
  IF v_n = 0 THEN
    RAISE EXCEPTION 'No eligible members for this draw. Generate cycle dues and verify installment payments first.' USING ERRCODE = '23514';
  END IF;

  IF v_n = 1 THEN
    v_win := v_ids[1];
    v_b := gen_random_bytes(4);
  ELSE
    v_lim := (4294967296 / v_n) * v_n;
    LOOP
      v_b := gen_random_bytes(4);
      v_r := ('x' || encode(v_b, 'hex'))::bit(32)::bigint;
      EXIT WHEN v_r < v_lim;
    END LOOP;
    v_idx := (v_r % v_n)::integer + 1;
    v_win := v_ids[v_idx];
  END IF;

  SELECT e ->> 'name', (e ->> 'ticket_no')::integer
    INTO v_name, v_tk
    FROM jsonb_array_elements(v_elig) e
   WHERE (e ->> 'member_id')::uuid = v_win;

  INSERT INTO public.chit_draws (cycle_id, method, winner_member_id, eligible_snapshot, random_hash, idempotency_key, drawn_by)
  VALUES (p_cycle_id, 'spin', v_win, v_elig, encode(digest(v_b, 'sha256'), 'hex'), p_idem, auth.uid())
  RETURNING id INTO v_draw;

  PERFORM public.write_audit('chit.spin_drawn', 'chit_cycle', p_cycle_id, NULL,
    jsonb_build_object('draw_id', v_draw, 'eligible', v_n, 'deterministic_final', v_n = 1));

  RETURN jsonb_build_object(
    'draw_id', v_draw,
    'winner_member_id', v_win,
    'winner_name', v_name,
    'ticket_no', v_tk,
    'eligible', v_elig,
    'status', 'drawn'
  );
END
$$;

CREATE OR REPLACE FUNCTION public.chit_run_spin(p_cycle_id uuid, p_idempotency_key text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_prev public.chit_draws;
  v_g    public.chit_groups;
  v_c    public.chit_cycles;
  v_name text;
  v_tk   integer;
BEGIN
  PERFORM public.assert_permission('chit', 'draw');

  SELECT * INTO v_c FROM public.chit_cycles WHERE id = p_cycle_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cycle not found' USING ERRCODE = 'P0002'; END IF;

  SELECT * INTO v_g FROM public.chit_groups WHERE id = v_c.group_id FOR UPDATE;
  IF v_g.status <> 'active' THEN
    RAISE EXCEPTION 'Chit group must be active before running spin' USING ERRCODE = '23514';
  END IF;
  IF v_g.receiver_method NOT IN ('spin', 'hybrid') THEN
    RAISE EXCEPTION 'This group is set to "%" selection, not spin or hybrid', v_g.receiver_method USING ERRCODE = '23514';
  END IF;

  -- Scoped idempotency lookup: bound to cycle, actor, and active non-voided draw
  SELECT * INTO v_prev
    FROM public.chit_draws
   WHERE cycle_id = p_cycle_id
     AND drawn_by = auth.uid()
     AND idempotency_key = p_idempotency_key
     AND status IN ('drawn', 'confirmed');
  IF FOUND THEN
    SELECT m.full_name, cm.ticket_no INTO v_name, v_tk
      FROM public.members m
      LEFT JOIN public.chit_members cm ON cm.group_id = v_g.id AND cm.member_id = m.id
     WHERE m.id = v_prev.winner_member_id;
    RETURN jsonb_build_object(
      'draw_id', v_prev.id,
      'winner_member_id', v_prev.winner_member_id,
      'winner_name', v_name,
      'ticket_no', v_tk,
      'eligible', v_prev.eligible_snapshot,
      'status', v_prev.status,
      'replayed', true
    );
  END IF;

  IF EXISTS (SELECT 1 FROM public.chit_draws WHERE cycle_id = p_cycle_id AND status IN ('drawn', 'confirmed')) THEN
    RAISE EXCEPTION 'A draw already exists for this cycle. Confirm it or request a redraw.' USING ERRCODE = '23505';
  END IF;

  RETURN public.chit_spin_internal(p_cycle_id, p_idempotency_key);
END
$$;

CREATE OR REPLACE FUNCTION public.chit_redraw(
  p_draw_id         uuid,
  p_reason          text,
  p_idempotency_key text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  d      public.chit_draws;
  g      public.chit_groups;
  v_used integer;
BEGIN
  PERFORM public.assert_permission('chit', 'redraw');
  IF length(btrim(coalesce(p_reason, ''))) < 5 THEN
    RAISE EXCEPTION 'Give a reason for the redraw (min 5 chars)' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO d FROM public.chit_draws WHERE id = p_draw_id FOR UPDATE;
  IF NOT FOUND OR d.status <> 'drawn' THEN
    RAISE EXCEPTION 'Only a provisional (unconfirmed) draw can be redrawn' USING ERRCODE = '23514';
  END IF;

  SELECT g2.* INTO g
    FROM public.chit_cycles c
    JOIN public.chit_groups g2 ON g2.id = c.group_id
   WHERE c.id = d.cycle_id
   FOR UPDATE OF g2;

  IF g.receiver_method NOT IN ('spin', 'hybrid') THEN
    RAISE EXCEPTION 'Redraw is only permitted for spin or hybrid groups' USING ERRCODE = '23514';
  END IF;

  SELECT count(*) INTO v_used FROM public.chit_draws WHERE cycle_id = d.cycle_id AND status = 'voided';
  IF v_used >= g.max_redraws THEN
    RAISE EXCEPTION 'Redraw limit (%) reached for this cycle', g.max_redraws USING ERRCODE = '23514';
  END IF;

  UPDATE public.chit_draws SET status = 'voided', voided_reason = btrim(p_reason) WHERE id = d.id;
  PERFORM public.write_audit('chit.redraw', 'chit_cycle', d.cycle_id,
    jsonb_build_object('voided_draw', d.id), jsonb_build_object('reason', btrim(p_reason)));

  -- Atomic: if spin fails, the whole transaction rolls back so prior draw remains untouched
  RETURN public.chit_spin_internal(d.cycle_id, p_idempotency_key);
END
$$;

-- Manual selection now creates a PROVISIONAL 'drawn' row using shared confirmation!
CREATE OR REPLACE FUNCTION public.chit_select_receiver_manual(
  p_cycle_id  uuid,
  p_member_id uuid,
  p_reason    text,
  p_override  boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  g      public.chit_groups;
  c      public.chit_cycles;
  cm     public.chit_members;
  e      record;
  v_draw uuid;
  v_elig jsonb;
BEGIN
  PERFORM public.assert_permission('chit', 'select');
  IF length(btrim(coalesce(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Write a clear reason (at least 10 characters)' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO c FROM public.chit_cycles WHERE id = p_cycle_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cycle not found' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO g FROM public.chit_groups WHERE id = c.group_id FOR UPDATE;
  IF g.status <> 'active' THEN RAISE EXCEPTION 'Chit group is not active' USING ERRCODE = '23514'; END IF;
  IF c.status NOT IN ('open', 'auction') THEN RAISE EXCEPTION 'Cycle is closed for selection' USING ERRCODE = '23514'; END IF;
  IF g.receiver_method NOT IN ('manual', 'hybrid') THEN
    RAISE EXCEPTION 'Group receiver method is "%", manual selection is not enabled', g.receiver_method USING ERRCODE = '23514';
  END IF;

  IF EXISTS (SELECT 1 FROM public.chit_draws WHERE cycle_id = p_cycle_id AND status IN ('drawn', 'confirmed')) THEN
    RAISE EXCEPTION 'A draw or provisional receiver already exists for this cycle' USING ERRCODE = '23505';
  END IF;

  SELECT * INTO cm FROM public.chit_members WHERE group_id = g.id AND member_id = p_member_id AND status = 'active';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'That member is not an active participant in this chit group' USING ERRCODE = '22023';
  END IF;

  -- Hard protection: repeat recipients can NEVER be overridden
  IF cm.is_prized OR EXISTS (
    SELECT 1 FROM public.chit_draws cd
      JOIN public.chit_cycles cc ON cc.id = cd.cycle_id
     WHERE cc.group_id = g.id AND cd.winner_member_id = p_member_id AND cd.status = 'confirmed'
  ) THEN
    RAISE EXCEPTION 'Repeat recipients are prohibited: this member has already received a payout' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO e FROM public.chit_eligible_members(p_cycle_id) x WHERE x.member_id = p_member_id;
  IF NOT e.eligible THEN
    IF NOT coalesce(p_override, false) THEN
      RAISE EXCEPTION 'Not eligible: %. Paid-up override is off by default.', e.reason USING ERRCODE = '23514';
    END IF;
    PERFORM public.assert_permission('chit', 'override');
  END IF;

  SELECT jsonb_agg(jsonb_build_object('member_id', x.member_id, 'ticket_no', x.ticket_no, 'name', x.full_name) ORDER BY x.ticket_no)
    INTO v_elig
    FROM public.chit_eligible_members(p_cycle_id) x WHERE x.eligible;

  INSERT INTO public.chit_draws (cycle_id, method, status, winner_member_id, eligible_snapshot, reason, was_override, drawn_by)
  VALUES (p_cycle_id, 'manual', 'drawn', p_member_id, v_elig, btrim(p_reason), NOT e.eligible, auth.uid())
  RETURNING id INTO v_draw;

  PERFORM public.write_audit('chit.manual_provisional', 'chit_cycle', p_cycle_id, NULL,
    jsonb_build_object('draw_id', v_draw, 'member', p_member_id, 'override', NOT e.eligible, 'reason', btrim(p_reason)));

  RETURN jsonb_build_object(
    'draw_id', v_draw,
    'winner_member_id', p_member_id,
    'winner_name', e.full_name,
    'ticket_no', cm.ticket_no,
    'status', 'drawn'
  );
END
$$;

CREATE OR REPLACE FUNCTION public.chit_confirm_draw(p_draw_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  d      public.chit_draws;
  c      public.chit_cycles;
  g      public.chit_groups;
  cm     public.chit_members;
  e      record;
  v_comm bigint;
  v_pay  bigint;
  v_name text;
BEGIN
  IF NOT (
    public.has_permission('chit', 'draw')
    OR public.has_permission('chit', 'select')
    OR public.has_permission('chit', 'approve')
  ) THEN
    RAISE EXCEPTION 'Permission denied: chit draw confirmation' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO d FROM public.chit_draws WHERE id = p_draw_id FOR UPDATE;
  IF NOT FOUND OR d.status <> 'drawn' THEN
    RAISE EXCEPTION 'Only a provisional draw can be confirmed' USING ERRCODE = '23514';
  END IF;

  -- Lock group first, then cycle (consistent locking order)
  SELECT g2.* INTO g
    FROM public.chit_cycles c2
    JOIN public.chit_groups g2 ON g2.id = c2.group_id
   WHERE c2.id = d.cycle_id
   FOR UPDATE OF g2;
  SELECT * INTO c FROM public.chit_cycles WHERE id = d.cycle_id FOR UPDATE;

  IF g.status <> 'active' OR c.status NOT IN ('open', 'auction') THEN
    RAISE EXCEPTION 'Group or cycle is not open for confirmation' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO cm FROM public.chit_members WHERE group_id = g.id AND member_id = d.winner_member_id AND status = 'active' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Selected receiver is no longer an active group member' USING ERRCODE = '23514';
  END IF;
  IF cm.is_prized THEN
    RAISE EXCEPTION 'Selected receiver has already won a payout in another cycle' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO e FROM public.chit_eligible_members(c.id) x WHERE x.member_id = d.winner_member_id;
  IF NOT e.eligible AND NOT d.was_override THEN
    RAISE EXCEPTION 'Receiver is no longer eligible (%). Void & redraw or settle dues first.', e.reason USING ERRCODE = '23514';
  END IF;

  v_comm := (g.pot_paise * g.commission_bp) / 10000;
  v_pay  := g.pot_paise - v_comm;

  UPDATE public.chit_draws
     SET status = 'confirmed', confirmed_by = auth.uid(), confirmed_at = now()
   WHERE id = d.id;

  UPDATE public.chit_cycles
     SET status = 'closed',
         winner_member_id = d.winner_member_id,
         bid_discount_paise = v_comm,
         payout_paise = v_pay,
         commission_paise = v_comm,
         dividend_total_paise = 0,
         closed_at = now()
   WHERE id = c.id;

  UPDATE public.chit_members
     SET is_prized = true, prize_cycle_no = c.cycle_no
   WHERE id = cm.id;

  INSERT INTO public.chit_payouts (cycle_id, member_id, kind, amount_paise)
  VALUES (c.id, d.winner_member_id, 'prize', v_pay)
  ON CONFLICT (cycle_id) WHERE kind = 'prize' DO NOTHING;

  SELECT full_name INTO v_name FROM public.members WHERE id = d.winner_member_id;
  PERFORM public.chit_notify_group(g.id, 'Chit receiver confirmed',
    v_name || ' is confirmed as receiver for Cycle ' || c.cycle_no || ' in ' || g.name || '.', 'success');

  PERFORM public.write_audit('chit.draw_confirmed', 'chit_cycle', c.id, NULL,
    jsonb_build_object('draw_id', d.id, 'winner_member_id', d.winner_member_id, 'payout_paise', v_pay, 'commission_paise', v_comm));

  RETURN jsonb_build_object(
    'draw_id', d.id,
    'cycle_id', c.id,
    'winner_member_id', d.winner_member_id,
    'payout_paise', v_pay,
    'commission_paise', v_comm
  );
END
$$;

-- Payout request separated from final ledger settlement!
CREATE OR REPLACE FUNCTION public.chit_settle_cycle(
  p_cycle_id uuid,
  p_method   text DEFAULT 'wallet'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cycle      public.chit_cycles;
  v_group      public.chit_groups;
  v_payout     public.chit_payouts;
  v_txn        uuid;
  v_unpaid     integer;
  v_paid_sum   bigint;
  v_pool       bigint;
  v_prize      bigint := 0;
  v_lines      integer := 0;
  v_pending    integer := 0;
BEGIN
  PERFORM public.assert_permission('chit', 'approve');

  SELECT * INTO v_cycle FROM public.chit_cycles WHERE id = p_cycle_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cycle % not found', p_cycle_id USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO v_group FROM public.chit_groups WHERE id = v_cycle.group_id FOR UPDATE;

  IF v_cycle.status <> 'closed' OR v_cycle.winner_member_id IS NULL THEN
    RAISE EXCEPTION 'Confirm a receiver before requesting payout for cycle %', v_cycle.cycle_no USING ERRCODE = '23514';
  END IF;

  -- Check collection completeness & FUND-CHIT balance
  SELECT count(*) FILTER (WHERE status <> 'paid' AND status <> 'waived'),
         coalesce(sum(amount_paise) FILTER (WHERE status = 'paid'), 0)
    INTO v_unpaid, v_paid_sum
    FROM public.chit_installments
   WHERE cycle_id = p_cycle_id;

  IF v_unpaid > 0 OR v_paid_sum < coalesce(v_cycle.payout_paise, 0) THEN
    RAISE EXCEPTION 'Full cycle collection is required before payout (% unpaid installment(s), collected % of % paise)',
      v_unpaid, v_paid_sum, coalesce(v_cycle.payout_paise, 0) USING ERRCODE = '23514';
  END IF;

  v_pool := public.account_balance((SELECT id FROM public.accounts WHERE code = 'FUND-CHIT'));
  IF v_pool < coalesce(v_cycle.payout_paise, 0) THEN
    RAISE EXCEPTION 'Chit fund pool balance (% paise) is below required payout (% paise)',
      v_pool, coalesce(v_cycle.payout_paise, 0) USING ERRCODE = '23514';
  END IF;

  FOR v_payout IN
    SELECT * FROM public.chit_payouts
     WHERE cycle_id = p_cycle_id
     ORDER BY kind, amount_paise DESC
     FOR UPDATE
  LOOP
    IF v_payout.transaction_id IS NOT NULL THEN
      RAISE EXCEPTION 'Payout has already been requested for this cycle' USING ERRCODE = '23505';
    END IF;

    v_txn := public.record_money_event(
      CASE v_payout.kind WHEN 'prize' THEN 'CHIT_PRIZE_PAYOUT' ELSE 'CHIT_DIVIDEND' END,
      v_payout.member_id,
      v_payout.amount_paise,
      p_method,
      NULL,
      format('Chit cycle %s %s', v_cycle.cycle_no, v_payout.kind),
      gen_random_uuid(),
      'chit_cycle',
      p_cycle_id,
      NULL
    );

    UPDATE public.chit_payouts SET transaction_id = v_txn WHERE id = v_payout.id;
    v_lines := v_lines + 1;
    v_prize := v_prize + v_payout.amount_paise;
    IF EXISTS (SELECT 1 FROM public.transaction_meta tm WHERE tm.transaction_id = v_txn AND tm.status = 'pending') THEN
      v_pending := v_pending + 1;
    END IF;
  END LOOP;

  -- If all payouts auto-posted (unlikely for CHIT_PRIZE_PAYOUT), settle immediately; otherwise wait for approval!
  IF v_pending = 0 AND v_lines > 0 THEN
    UPDATE public.chit_cycles SET status = 'settled', settled_at = now() WHERE id = p_cycle_id;
    UPDATE public.chit_groups g
       SET status = 'completed'
     WHERE g.id = v_cycle.group_id
       AND NOT EXISTS (SELECT 1 FROM public.chit_cycles c WHERE c.group_id = g.id AND c.status <> 'settled');
  END IF;

  PERFORM public.write_audit('chit.payout_requested', 'chit_cycle', p_cycle_id, NULL,
    jsonb_build_object('lines', v_lines, 'prize_paise', v_prize, 'awaiting_approval', v_pending));

  RETURN jsonb_build_object(
    'lines', v_lines,
    'prize_paise', v_prize,
    'awaiting_approval', v_pending,
    'settled', v_pending = 0 AND v_lines > 0
  );
END
$$;

-- Update apply_domain_approval so CHIT_PRIZE_PAYOUT completion settles the cycle!
CREATE OR REPLACE FUNCTION public.apply_domain_approval(p_transaction_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta public.transaction_meta;
  v_code text;
  v_cid  uuid;
  v_gid  uuid;
BEGIN
  SELECT tm.* INTO v_meta FROM public.transaction_meta tm WHERE tm.transaction_id = p_transaction_id;
  SELECT c.code INTO v_code
    FROM public.transaction_meta tm
    JOIN public.transaction_categories c ON c.id = tm.category_id
   WHERE tm.transaction_id = p_transaction_id;

  CASE v_code
    WHEN 'CHIT_INSTALLMENT' THEN
      UPDATE public.chit_installments
         SET status = 'paid', paid_at = now(), transaction_id = p_transaction_id
       WHERE id = v_meta.linked_id;
      UPDATE public.chit_defaults
         SET status = 'resolved'
       WHERE installment_id = v_meta.linked_id AND status = 'open';

    WHEN 'EMERGENCY_DISBURSEMENT' THEN
      UPDATE public.emergency_requests
         SET stage = 'repaying', transaction_id = p_transaction_id
       WHERE id = v_meta.linked_id;
      INSERT INTO public.emergency_loans (request_id, member_id, principal_paise, outstanding_paise,
                                          interest_bp, term_months, due_date)
      SELECT r.id, r.member_id, coalesce(r.amount_approved_paise, r.amount_requested_paise),
             coalesce(r.amount_approved_paise, r.amount_requested_paise),
             r.interest_bp, coalesce(r.term_months, 12),
             (current_date + (coalesce(r.term_months, 12) || ' months')::interval)::date
        FROM public.emergency_requests r
       WHERE r.id = v_meta.linked_id
      ON CONFLICT (request_id) DO NOTHING;

    WHEN 'EMERGENCY_REPAYMENT' THEN
      UPDATE public.emergency_loans l
         SET outstanding_paise = greatest(l.outstanding_paise - v_meta.amount_paise, 0),
             status = CASE WHEN l.outstanding_paise - v_meta.amount_paise <= 0 THEN 'repaid' ELSE 'active' END
       WHERE l.id = v_meta.linked_id;
      INSERT INTO public.emergency_repayments (loan_id, transaction_id, amount_paise, principal_paise)
      VALUES (v_meta.linked_id, p_transaction_id, v_meta.amount_paise, v_meta.amount_paise);

    WHEN 'WALLET_WITHDRAWAL' THEN
      UPDATE public.withdrawal_requests
         SET status = 'paid', decided_by = auth.uid(), decided_at = now()
       WHERE transaction_id = p_transaction_id;

    WHEN 'ZYTHUNA_CONTRIBUTION' THEN
      UPDATE public.zf_contributions SET status = 'verified' WHERE transaction_id = p_transaction_id;

    WHEN 'EXPENSE_PAYMENT', 'EXPENSE_REIMBURSEMENT' THEN
      UPDATE public.expenses SET status = 'paid', transaction_id = p_transaction_id WHERE id = v_meta.linked_id;

    WHEN 'CHIT_PRIZE_PAYOUT', 'CHIT_DIVIDEND' THEN
      UPDATE public.chit_payouts
         SET transaction_id = p_transaction_id
       WHERE cycle_id = v_meta.linked_id
         AND member_id = v_meta.member_id
         AND kind = CASE WHEN v_code = 'CHIT_DIVIDEND' THEN 'dividend' ELSE 'prize' END;

      v_cid := v_meta.linked_id;
      IF v_cid IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.chit_payouts cp
          LEFT JOIN public.transaction_meta ptm ON ptm.transaction_id = cp.transaction_id
         WHERE cp.cycle_id = v_cid AND (cp.transaction_id IS NULL OR ptm.status <> 'completed')
      ) THEN
        UPDATE public.chit_cycles SET status = 'settled', settled_at = now() WHERE id = v_cid AND status = 'closed';
        SELECT group_id INTO v_gid FROM public.chit_cycles WHERE id = v_cid;
        UPDATE public.chit_groups g
           SET status = 'completed'
         WHERE g.id = v_gid
           AND NOT EXISTS (SELECT 1 FROM public.chit_cycles c WHERE c.group_id = g.id AND c.status <> 'settled');
      END IF;
    ELSE
      NULL;
  END CASE;
END
$$;

-- 4. Enhanced chit_group_detail & Shareable Draw Links -----------------------
CREATE OR REPLACE FUNCTION public.chit_group_detail(p_group_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group jsonb;
BEGIN
  PERFORM public.assert_permission('chit', 'view');
  SELECT to_jsonb(g.*) INTO v_group FROM public.chit_groups g WHERE g.id = p_group_id AND g.deleted_at IS NULL;
  IF v_group IS NULL THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;

  RETURN jsonb_build_object(
    'group', v_group,
    'members', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', cm.id, 'member_id', cm.member_id, 'ticket_no', cm.ticket_no,
        'full_name', m.full_name, 'member_number', m.member_number,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no, 'status', cm.status
      ) ORDER BY cm.ticket_no)
      FROM public.chit_members cm
      JOIN public.members m ON m.id = cm.member_id
      WHERE cm.group_id = p_group_id AND cm.status = 'active'
    ), '[]'::jsonb),
    'cycles', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', c.id, 'cycle_no', c.cycle_no, 'due_date', c.due_date, 'scheduled_draw_at', c.scheduled_draw_at,
        'status', c.status,
        'winner_member_id', c.winner_member_id,
        'winner_name', wm.full_name,
        'payout_paise', c.payout_paise, 'commission_paise', c.commission_paise,
        'closed_at', c.closed_at, 'settled_at', c.settled_at,
        'paid_count', (SELECT count(*) FROM public.chit_installments i WHERE i.cycle_id = c.id AND i.status = 'paid'),
        'total_dues', (SELECT count(*) FROM public.chit_installments i WHERE i.cycle_id = c.id),
        'collected_paise', coalesce((SELECT sum(i.amount_paise) FROM public.chit_installments i WHERE i.cycle_id = c.id AND i.status = 'paid'), 0),
        'payout_status', (
          SELECT coalesce(tm.status, CASE WHEN cp.id IS NOT NULL THEN 'ready_to_request' ELSE NULL END)
            FROM public.chit_payouts cp
            LEFT JOIN public.transaction_meta tm ON tm.transaction_id = cp.transaction_id
           WHERE cp.cycle_id = c.id AND cp.kind = 'prize'
           LIMIT 1
        ),
        'active_draw', (
          SELECT jsonb_build_object(
            'id', d.id, 'method', d.method, 'status', d.status,
            'winner_member_id', d.winner_member_id, 'winner_name', dm.full_name,
            'eligible_snapshot', d.eligible_snapshot, 'random_hash', d.random_hash,
            'reason', d.reason, 'was_override', d.was_override,
            'created_at', d.created_at, 'confirmed_at', d.confirmed_at
          )
          FROM public.chit_draws d
          JOIN public.members dm ON dm.id = d.winner_member_id
          WHERE d.cycle_id = c.id AND d.status IN ('drawn', 'confirmed')
          LIMIT 1
        ),
        'draw_history', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'id', dh.id, 'method', dh.method, 'status', dh.status,
            'winner_name', dhm.full_name, 'reason', dh.reason,
            'voided_reason', dh.voided_reason, 'was_override', dh.was_override,
            'random_hash', dh.random_hash, 'created_at', dh.created_at, 'confirmed_at', dh.confirmed_at,
            'actor_name', coalesce(dp.full_name, 'Staff')
          ) ORDER BY dh.created_at DESC)
          FROM public.chit_draws dh
          JOIN public.members dhm ON dhm.id = dh.winner_member_id
          LEFT JOIN public.profiles dp ON dp.id = coalesce(dh.confirmed_by, dh.drawn_by)
          WHERE dh.cycle_id = c.id
        ), '[]'::jsonb),
        'draw_links', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'id', dl.id, 'label', dl.label, 'require_auth', dl.require_auth,
            'expires_at', dl.expires_at, 'revoked_at', dl.revoked_at, 'created_at', dl.created_at
          ) ORDER BY dl.created_at DESC)
          FROM public.chit_draw_links dl
          WHERE dl.cycle_id = c.id
        ), '[]'::jsonb)
      ) ORDER BY c.cycle_no)
      FROM public.chit_cycles c
      LEFT JOIN public.members wm ON wm.id = c.winner_member_id
      WHERE c.group_id = p_group_id
    ), '[]'::jsonb),
    'installments', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', i.id, 'cycle_id', i.cycle_id, 'cycle_no', c.cycle_no,
        'member_id', i.member_id, 'member_name', m.full_name,
        'amount_paise', i.amount_paise, 'late_fee_paise', i.late_fee_paise,
        'due_date', i.due_date, 'status', i.status, 'paid_at', i.paid_at,
        'pending_verification', EXISTS (
          SELECT 1 FROM public.transaction_meta tm
           WHERE tm.linked_type = 'chit_installment' AND tm.linked_id = i.id AND tm.status = 'pending'
        )
      ) ORDER BY c.cycle_no DESC, m.full_name)
      FROM public.chit_installments i
      JOIN public.chit_cycles c ON c.id = i.cycle_id
      JOIN public.members m ON m.id = i.member_id
      WHERE i.group_id = p_group_id
    ), '[]'::jsonb),
    'payouts', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', cp.id, 'cycle_id', cp.cycle_id, 'cycle_no', c.cycle_no,
        'member_id', cp.member_id, 'member_name', m.full_name,
        'kind', cp.kind, 'amount_paise', cp.amount_paise,
        'transaction_id', cp.transaction_id,
        'tx_status', tm.status,
        'reference', lt.reference,
        'created_at', cp.created_at
      ) ORDER BY c.cycle_no DESC)
      FROM public.chit_payouts cp
      JOIN public.chit_cycles c ON c.id = cp.cycle_id
      JOIN public.members m ON m.id = cp.member_id
      LEFT JOIN public.transaction_meta tm ON tm.transaction_id = cp.transaction_id
      LEFT JOIN public.ledger_transactions lt ON lt.id = cp.transaction_id
      WHERE c.group_id = p_group_id
    ), '[]'::jsonb)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.chit_create_draw_link(
  p_cycle_id      uuid,
  p_expires_hours integer DEFAULT 72,
  p_label         text DEFAULT NULL,
  p_require_auth  boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions, pg_temp
AS $$
DECLARE
  v_cycle   public.chit_cycles;
  v_raw     text;
  v_hash    text;
  v_id      uuid;
  v_expires timestamptz;
BEGIN
  PERFORM public.assert_permission('chit', 'draw');
  SELECT * INTO v_cycle FROM public.chit_cycles WHERE id = p_cycle_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cycle not found' USING ERRCODE = 'P0002'; END IF;
  IF coalesce(p_expires_hours, 72) NOT BETWEEN 1 AND 720 THEN
    RAISE EXCEPTION 'Expiry must be between 1 and 720 hours' USING ERRCODE = '22023';
  END IF;

  v_raw := encode(gen_random_bytes(24), 'hex');
  v_hash := encode(digest(v_raw, 'sha256'), 'hex');
  v_expires := now() + make_interval(hours => p_expires_hours);

  INSERT INTO public.chit_draw_links (group_id, cycle_id, token_hash, label, require_auth, expires_at, created_by)
  VALUES (v_cycle.group_id, p_cycle_id, v_hash, nullif(btrim(p_label), ''), coalesce(p_require_auth, true), v_expires, auth.uid())
  RETURNING id INTO v_id;

  PERFORM public.write_audit('chit.draw_link_created', 'chit_cycle', p_cycle_id, NULL,
    jsonb_build_object('link_id', v_id, 'expires_at', v_expires, 'require_auth', coalesce(p_require_auth, true)));

  RETURN jsonb_build_object('id', v_id, 'token', v_raw, 'expires_at', v_expires, 'require_auth', coalesce(p_require_auth, true));
END
$$;

CREATE OR REPLACE FUNCTION public.chit_revoke_draw_link(p_link_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_link public.chit_draw_links;
BEGIN
  PERFORM public.assert_permission('chit', 'draw');
  SELECT * INTO v_link FROM public.chit_draw_links WHERE id = p_link_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Draw link not found' USING ERRCODE = 'P0002'; END IF;
  UPDATE public.chit_draw_links SET revoked_at = now() WHERE id = p_link_id AND revoked_at IS NULL;
  PERFORM public.write_audit('chit.draw_link_revoked', 'chit_cycle', v_link.cycle_id, NULL,
    jsonb_build_object('link_id', p_link_id));
END
$$;

CREATE OR REPLACE FUNCTION public.chit_public_draw_view(p_token text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions, pg_temp
AS $$
DECLARE
  v_hash             text;
  v_link             public.chit_draw_links;
  v_group            public.chit_groups;
  v_cycle            public.chit_cycles;
  v_uid              uuid := auth.uid();
  v_is_active_staff  boolean := false;
  v_is_active_member boolean := false;
  v_show_real_names  boolean := false;
BEGIN
  IF coalesce(btrim(p_token), '') = '' OR length(btrim(p_token)) < 16 THEN
    RAISE EXCEPTION 'Invalid or expired draw link' USING ERRCODE = '42501';
  END IF;

  v_hash := encode(digest(btrim(p_token), 'sha256'), 'hex');
  SELECT * INTO v_link
    FROM public.chit_draw_links
   WHERE token_hash = v_hash AND revoked_at IS NULL AND expires_at > now();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Draw link is invalid, revoked, or expired' USING ERRCODE = '42501';
  END IF;

  -- DEF-02: Verify authenticated viewer has an active profile AND (approved active membership OR chit staff access)
  IF v_uid IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.profiles p
       WHERE p.id = v_uid AND coalesce(p.status, 'active') = 'active'
         AND (p.role = 'super_admin' OR public.has_permission('chit', 'view'))
    ) INTO v_is_active_staff;

    SELECT EXISTS (
      SELECT 1 FROM public.profiles p
      JOIN public.members m ON m.id = p.member_id
       WHERE p.id = v_uid
         AND coalesce(p.status, 'active') = 'active'
         AND m.deleted_at IS NULL
         AND m.status = 'active'
         AND m.approval_status = 'approved'
    ) INTO v_is_active_member;
  END IF;

  IF v_link.require_auth THEN
    IF v_uid IS NULL THEN
      RAISE EXCEPTION 'Sign in with an active, approved Zytuna account to view this draw link' USING ERRCODE = '42501';
    END IF;
    IF NOT (v_is_active_staff OR v_is_active_member) THEN
      RAISE EXCEPTION 'Your account must be active and approved to view this protected draw link' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Show real member display names ONLY to verified active club members/staff; anonymous public links mask names to Ticket aliases
  v_show_real_names := (v_is_active_staff OR v_is_active_member);

  SELECT * INTO v_group FROM public.chit_groups WHERE id = v_link.group_id AND deleted_at IS NULL;
  SELECT * INTO v_cycle FROM public.chit_cycles WHERE id = v_link.cycle_id;
  IF v_group.id IS NULL OR v_cycle.id IS NULL THEN
    RAISE EXCEPTION 'Draw record unavailable' USING ERRCODE = 'P0002';
  END IF;

  RETURN jsonb_build_object(
    'group_name', v_group.name,
    'cycle_no', v_cycle.cycle_no,
    'total_cycles', v_group.total_cycles,
    'pot_paise', v_group.pot_paise,
    'receiver_method', v_group.receiver_method,
    'due_date', v_cycle.due_date,
    'scheduled_draw_at', v_cycle.scheduled_draw_at,
    'cycle_status', v_cycle.status,
    'expires_at', v_link.expires_at,
    'viewer_scope', CASE WHEN v_show_real_names THEN 'club_verified' ELSE 'public_masked' END,
    'participants', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'ticket_no', cm.ticket_no,
        'display_name', CASE WHEN v_show_real_names THEN m.full_name ELSE 'Ticket #' || cm.ticket_no END,
        'is_prized', cm.is_prized
      ) ORDER BY cm.ticket_no)
      FROM public.chit_members cm
      JOIN public.members m ON m.id = cm.member_id
      WHERE cm.group_id = v_group.id AND cm.status = 'active'
    ), '[]'::jsonb),
    'active_draw', (
      SELECT jsonb_build_object(
        'method', d.method,
        'status', d.status,
        'winner_name', CASE WHEN v_show_real_names THEN dm.full_name ELSE 'Ticket #' || coalesce(cm.ticket_no::text, '?') END,
        'ticket_no', cm.ticket_no,
        'random_hash', d.random_hash,
        'drawn_at', d.created_at,
        'confirmed_at', d.confirmed_at
      )
      FROM public.chit_draws d
      JOIN public.members dm ON dm.id = d.winner_member_id
      LEFT JOIN public.chit_members cm ON cm.group_id = v_group.id AND cm.member_id = d.winner_member_id
      WHERE d.cycle_id = v_cycle.id AND d.status IN ('drawn', 'confirmed')
      LIMIT 1
    ),
    'draw_history', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'method', dh.method,
        'status', dh.status,
        'winner_name', CASE WHEN v_show_real_names THEN dhm.full_name ELSE 'Ticket #' || coalesce(chm.ticket_no::text, '?') END,
        'voided_reason', dh.voided_reason,
        'drawn_at', dh.created_at,
        'confirmed_at', dh.confirmed_at
      ) ORDER BY dh.created_at DESC)
      FROM public.chit_draws dh
      JOIN public.members dhm ON dhm.id = dh.winner_member_id
      LEFT JOIN public.chit_members chm ON chm.group_id = v_group.id AND chm.member_id = dh.winner_member_id
      WHERE dh.cycle_id = v_cycle.id
    ), '[]'::jsonb)
  );
END
$$;

-- 5. Bulk enroll & group actions ---------------------------------------------
CREATE OR REPLACE FUNCTION public.chit_bulk_enroll_members(
  p_group_id   uuid,
  p_member_ids uuid[],
  p_reason     text,
  p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_mid      uuid;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_fail     integer := 0;
  v_batch_id uuid;
  v_hash     text;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  IF coalesce(cardinality(p_member_ids), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Provide 1-100 members' USING ERRCODE = '22023';
  END IF;
  v_hash := md5(p_group_id::text || p_member_ids::text);
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'chit_enroll' AND operation = 'enroll' AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_mid IN ARRAY p_member_ids LOOP
    BEGIN
      PERFORM public.chit_enroll_member(p_group_id, v_mid, NULL);
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_mid, 'status', 'succeeded', 'message', 'Enrolled');
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_mid, 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'chit_enroll', 'enroll', auth.uid(), v_hash, coalesce(btrim(p_reason), 'Bulk enroll'), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

CREATE OR REPLACE FUNCTION public.chit_bulk_group_action(
  p_ids        uuid[],
  p_operation  text,
  p_patch      jsonb DEFAULT '{}'::jsonb,
  p_reason     text DEFAULT '',
  p_request_id text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_gid      uuid;
  v_g        public.chit_groups;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_fail     integer := 0;
  v_batch_id uuid;
  v_hash     text;
BEGIN
  IF p_operation = 'archive' THEN
    IF NOT (public.has_permission('chit', 'delete') OR public.has_permission('chit', 'approve')) THEN
      RAISE EXCEPTION 'Permission denied' USING ERRCODE = '42501';
    END IF;
  ELSE
    PERFORM public.assert_permission('chit', 'edit');
  END IF;

  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 groups and enter a reason' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('archive', 'edit_draft', 'remind_dues') THEN
    RAISE EXCEPTION 'Unsupported operation %', p_operation USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation || coalesce(p_patch, '{}'::jsonb)::text);
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'chit_groups' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_gid IN ARRAY p_ids LOOP
    BEGIN
      SELECT * INTO v_g FROM public.chit_groups WHERE id = v_gid FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Group not found'; END IF;

      IF p_operation = 'archive' THEN
        PERFORM public.chit_archive_group(v_gid, p_reason);
      ELSIF p_operation = 'edit_draft' THEN
        IF v_g.status NOT IN ('draft', 'enrolling') THEN
          RAISE EXCEPTION 'Only draft/enrolling groups can be bulk-edited';
        END IF;
        PERFORM public.chit_edit_group(
          v_gid::uuid,
          NULL::text,
          (p_patch ->> 'description')::text,
          NULL::smallint,
          NULL::smallint,
          NULL::text,
          NULL::smallint,
          NULL::boolean
        );
      ELSIF p_operation = 'remind_dues' THEN
        INSERT INTO public.notifications (member_id, title, body, kind)
        SELECT DISTINCT i.member_id, 'Chit installment reminder',
               format('%s: Cycle %s due %s.', v_g.name, c.cycle_no, to_char(i.due_date, 'DD Mon')), 'warning'
          FROM public.chit_installments i
          JOIN public.chit_cycles c ON c.id = i.cycle_id
         WHERE i.group_id = v_gid AND i.status IN ('pending', 'overdue');
      END IF;

      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_gid, 'label', v_g.name, 'status', 'succeeded', 'message', p_operation || ' applied');
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_gid, 'label', coalesce(v_g.name, v_gid::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'chit_groups', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- 6. Grants ------------------------------------------------------------------
REVOKE ALL ON FUNCTION
  public.chit_create_group(text, integer, integer, bigint, integer, smallint, smallint, text, boolean, smallint, date, text, timestamptz, boolean, boolean),
  public.chit_schedule_cycles(uuid),
  public.chit_edit_group(uuid, text, text, smallint, smallint, text, smallint, boolean),
  public.chit_enroll_member(uuid, uuid, integer),
  public.chit_remove_member(uuid, uuid, text),
  public.chit_activate_group(uuid),
  public.chit_archive_group(uuid, text),
  public.chit_eligible_members(uuid),
  public.chit_spin_internal(uuid, text),
  public.chit_run_spin(uuid, text),
  public.chit_redraw(uuid, text, text),
  public.chit_select_receiver_manual(uuid, uuid, text, boolean),
  public.chit_confirm_draw(uuid),
  public.chit_settle_cycle(uuid, text),
  public.chit_group_detail(uuid),
  public.chit_create_draw_link(uuid, integer, text, boolean),
  public.chit_revoke_draw_link(uuid),
  public.chit_public_draw_view(text),
  public.chit_bulk_enroll_members(uuid, uuid[], text, text),
  public.chit_bulk_group_action(uuid[], text, jsonb, text, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.chit_create_group(text, integer, integer, bigint, integer, smallint, smallint, text, boolean, smallint, date, text, timestamptz, boolean, boolean),
  public.chit_schedule_cycles(uuid),
  public.chit_edit_group(uuid, text, text, smallint, smallint, text, smallint, boolean),
  public.chit_enroll_member(uuid, uuid, integer),
  public.chit_remove_member(uuid, uuid, text),
  public.chit_activate_group(uuid),
  public.chit_archive_group(uuid, text),
  public.chit_eligible_members(uuid),
  public.chit_run_spin(uuid, text),
  public.chit_redraw(uuid, text, text),
  public.chit_select_receiver_manual(uuid, uuid, text, boolean),
  public.chit_confirm_draw(uuid),
  public.chit_settle_cycle(uuid, text),
  public.chit_group_detail(uuid),
  public.chit_create_draw_link(uuid, integer, text, boolean),
  public.chit_revoke_draw_link(uuid),
  public.chit_public_draw_view(text),
  public.chit_bulk_enroll_members(uuid, uuid[], text, text),
  public.chit_bulk_group_action(uuid[], text, jsonb, text, text)
  TO authenticated;

GRANT EXECUTE ON FUNCTION public.chit_public_draw_view(text) TO anon;



-- -----------------------------------------------------------------------------
-- SECTION FROM: 22_remaining_modules_bulk.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 22_remaining_modules_bulk.sql â€” Stage 6 remaining module CRUD, drafts,
-- saved views, notifications lifecycle, settings reset & bulk actions
-- Run in Supabase SQL Editor AFTER 21_chit_upgrade_draws.sql.
-- =============================================================================


-- 1. Emergency Drafts & Safe Cancel ------------------------------------------
DO $$
DECLARE v_con text;
BEGIN
  SELECT conname INTO v_con
    FROM pg_constraint
   WHERE conrelid = 'public.emergency_requests'::regclass
     AND contype = 'c'
     AND pg_get_constraintdef(oid) ILIKE '%stage%';
  IF v_con IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.emergency_requests DROP CONSTRAINT %I', v_con);
  END IF;
  ALTER TABLE public.emergency_requests
    ADD CONSTRAINT emergency_requests_stage_check
    CHECK (stage IN ('draft', 'submitted', 'review', 'approved', 'disbursed', 'repaying', 'closed', 'rejected', 'cancelled'));
END $$;

CREATE OR REPLACE FUNCTION public.emergency_create_draft(
  p_member_id      uuid,
  p_reason_code    text,
  p_amount_paise   bigint,
  p_term_months    integer DEFAULT 12,
  p_note           text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; v_ref text;
BEGIN
  PERFORM public.assert_permission('emergency', 'create');
  IF coalesce(p_amount_paise, 0) <= 0 THEN RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023'; END IF;
  v_ref := public.next_reference('ZF-EM');
  INSERT INTO public.emergency_requests (reference, member_id, reason_code, amount_requested_paise, term_months, stage, note, requested_by)
  VALUES (v_ref, p_member_id, p_reason_code, p_amount_paise, coalesce(p_term_months, 12), 'draft', nullif(btrim(p_note), ''), auth.uid())
  RETURNING id INTO v_id;

  PERFORM public.write_audit('emergency.draft_created', 'emergency_request', v_id, NULL,
    jsonb_build_object('reference', v_ref, 'amount_paise', p_amount_paise));
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.emergency_update_draft(
  p_request_id     uuid,
  p_reason_code    text DEFAULT NULL,
  p_amount_paise   bigint DEFAULT NULL,
  p_term_months    integer DEFAULT NULL,
  p_note           text DEFAULT NULL,
  p_submit         boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE r public.emergency_requests; v_elig jsonb;
BEGIN
  PERFORM public.assert_permission('emergency', 'edit');
  SELECT * INTO r FROM public.emergency_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Emergency request not found' USING ERRCODE = 'P0002'; END IF;
  IF r.stage <> 'draft' THEN
    RAISE EXCEPTION 'Only unsubmitted draft requests can be edited (stage=%)', r.stage USING ERRCODE = '23514';
  END IF;

  IF p_amount_paise IS NOT NULL AND p_amount_paise <= 0 THEN
    RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023';
  END IF;

  IF coalesce(p_submit, false) THEN
    v_elig := public.check_emergency_eligibility(r.member_id, coalesce(p_amount_paise, r.amount_requested_paise));
  END IF;

  UPDATE public.emergency_requests
     SET reason_code = coalesce(p_reason_code, reason_code),
         amount_requested_paise = coalesce(p_amount_paise, amount_requested_paise),
         term_months = coalesce(p_term_months, term_months),
         note = coalesce(nullif(btrim(p_note), ''), note),
         stage = CASE WHEN coalesce(p_submit, false) THEN 'submitted' ELSE 'draft' END,
         eligibility = coalesce(v_elig, eligibility),
         updated_at = now()
   WHERE id = p_request_id;

  PERFORM public.write_audit(
    CASE WHEN coalesce(p_submit, false) THEN 'emergency.submitted' ELSE 'emergency.draft_updated' END,
    'emergency_request', p_request_id, NULL, NULL
  );
END $$;

CREATE OR REPLACE FUNCTION public.emergency_cancel_request(p_request_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE r public.emergency_requests;
BEGIN
  PERFORM public.assert_permission('emergency', 'delete');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Reason required to cancel emergency request' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO r FROM public.emergency_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Emergency request not found' USING ERRCODE = 'P0002'; END IF;
  IF r.stage NOT IN ('draft', 'submitted', 'review') OR r.transaction_id IS NOT NULL THEN
    RAISE EXCEPTION 'Only unapproved/undisbursed requests can be cancelled (stage=%)', r.stage USING ERRCODE = '23514';
  END IF;

  UPDATE public.emergency_requests
     SET stage = 'cancelled', decision_reason = btrim(p_reason), decided_by = auth.uid(), decided_at = now(), updated_at = now()
   WHERE id = p_request_id;

  PERFORM public.write_audit('emergency.cancelled', 'emergency_request', p_request_id,
    jsonb_build_object('stage', r.stage), jsonb_build_object('stage', 'cancelled', 'reason', btrim(p_reason)));
END $$;

CREATE OR REPLACE FUNCTION public.bulk_emergency_action(
  p_ids        uuid[],
  p_operation  text,
  p_reason     text,
  p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_id uuid; v_r public.emergency_requests; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  IF p_operation = 'cancel' THEN PERFORM public.assert_permission('emergency', 'delete');
  ELSE PERFORM public.assert_permission('emergency', 'edit'); END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 rows and provide a reason' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('cancel', 'remind_repay') THEN
    RAISE EXCEPTION 'Unsupported emergency bulk operation %', p_operation USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'emergency' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    BEGIN
      SELECT * INTO v_r FROM public.emergency_requests WHERE id = v_id FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Request not found'; END IF;
      IF p_operation = 'cancel' THEN
        PERFORM public.emergency_cancel_request(v_id, p_reason);
      ELSIF p_operation = 'remind_repay' THEN
        IF v_r.stage NOT IN ('disbursed', 'repaying') THEN
          RAISE EXCEPTION 'No active repayment due for stage %', v_r.stage;
        END IF;
        INSERT INTO public.notifications (member_id, title, body, kind)
        VALUES (v_r.member_id, 'Emergency repayment reminder',
                format('Reminder for emergency case %s: %s', v_r.reference, btrim(p_reason)), 'info');
      END IF;
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', v_r.reference, 'status', 'succeeded', 'message', p_operation);
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', coalesce(v_r.reference, v_id::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'emergency', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 2. Zytuna Safe Cancel & Bulk Actions ---------------------------------------
CREATE OR REPLACE FUNCTION public.zf_cancel_contribution(p_contrib_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE r public.zf_contributions;
BEGIN
  PERFORM public.assert_permission('zythuna', 'delete');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Reason required' USING ERRCODE = '22023'; END IF;
  SELECT * INTO r FROM public.zf_contributions WHERE id = p_contrib_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Contribution not found' USING ERRCODE = 'P0002'; END IF;
  IF r.status <> 'pending' THEN
    RAISE EXCEPTION 'Only unposted pending contributions can be cancelled (status=%)', r.status USING ERRCODE = '23514';
  END IF;
  IF r.transaction_id IS NOT NULL THEN
    PERFORM public.cancel_pending_transaction(r.transaction_id, p_reason);
  END IF;
  UPDATE public.zf_contributions SET status = 'void' WHERE id = p_contrib_id;
  PERFORM public.write_audit('zythuna.contribution_cancelled', 'zf_contribution', p_contrib_id, NULL,
    jsonb_build_object('reason', btrim(p_reason)));
END $$;

CREATE OR REPLACE FUNCTION public.bulk_zythuna_action(
  p_ids uuid[], p_operation text, p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_id uuid; v_r public.zf_contributions; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  IF p_operation = 'cancel_pending' THEN PERFORM public.assert_permission('zythuna', 'delete');
  ELSE PERFORM public.assert_permission('zythuna', 'edit'); END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 rows and enter a reason' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('cancel_pending', 'remind_dues') THEN RAISE EXCEPTION 'Unsupported operation'; END IF;

  v_hash := md5(p_ids::text || p_operation);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'zythuna' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    BEGIN
      SELECT * INTO v_r FROM public.zf_contributions WHERE id = v_id FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Record not found'; END IF;
      IF p_operation = 'cancel_pending' THEN
        PERFORM public.zf_cancel_contribution(v_id, p_reason);
      ELSE
        INSERT INTO public.notifications (member_id, title, body, kind)
        VALUES (v_r.member_id, 'Zytuna contribution reminder', btrim(p_reason), 'info');
      END IF;
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'succeeded', 'message', p_operation);
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'zythuna', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 3. Expenses Drafts, Safe Cancel & Bulk Actions -------------------------------
CREATE OR REPLACE FUNCTION public.expense_create_draft(
  p_requester_id uuid,
  p_category_id  uuid,
  p_amount_paise bigint,
  p_vendor       text DEFAULT NULL,
  p_expense_date date DEFAULT current_date,
  p_fund_module  text DEFAULT 'general',
  p_has_receipt  boolean DEFAULT false,
  p_note         text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; v_ref text := public.next_reference('ZF-EX');
BEGIN
  PERFORM public.assert_permission('expenses', 'create');
  IF coalesce(p_amount_paise, 0) <= 0 THEN RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023'; END IF;
  INSERT INTO public.expenses (reference, requester_id, category_id, vendor, amount_paise, expense_date, fund_module, has_receipt, status, note)
  VALUES (v_ref, p_requester_id, p_category_id, nullif(btrim(p_vendor), ''), p_amount_paise,
          coalesce(p_expense_date, current_date), coalesce(p_fund_module, 'general'),
          coalesce(p_has_receipt, false), 'draft', nullif(btrim(p_note), ''))
  RETURNING id INTO v_id;
  PERFORM public.write_audit('expense.draft_created', 'expense', v_id, NULL, jsonb_build_object('reference', v_ref));
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.expense_update_draft(
  p_expense_id   uuid,
  p_vendor       text DEFAULT NULL,
  p_amount_paise bigint DEFAULT NULL,
  p_fund_module  text DEFAULT NULL,
  p_has_receipt  boolean DEFAULT NULL,
  p_note         text DEFAULT NULL,
  p_submit       boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_exp public.expenses;
  v_req bigint := coalesce(public.setting('receipt_required_above_paise', '100000')::bigint, 0);
  v_amt bigint;
  v_rec boolean;
BEGIN
  PERFORM public.assert_permission('expenses', 'edit');
  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found' USING ERRCODE = 'P0002'; END IF;
  IF v_exp.status <> 'draft' THEN RAISE EXCEPTION 'Only unsubmitted drafts can be edited' USING ERRCODE = '23514'; END IF;

  v_amt := coalesce(p_amount_paise, v_exp.amount_paise);
  v_rec := coalesce(p_has_receipt, v_exp.has_receipt);
  IF v_amt <= 0 THEN RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_submit, false) AND v_req > 0 AND v_amt > v_req AND NOT v_rec THEN
    RAISE EXCEPTION 'Receipt required above % paise before submission', v_req USING ERRCODE = '23514';
  END IF;

  UPDATE public.expenses
     SET vendor = coalesce(nullif(btrim(p_vendor), ''), vendor),
         amount_paise = v_amt,
         fund_module = coalesce(p_fund_module, fund_module),
         has_receipt = v_rec,
         note = coalesce(nullif(btrim(p_note), ''), note),
         status = CASE WHEN coalesce(p_submit, false) THEN 'pending' ELSE 'draft' END,
         updated_at = now()
   WHERE id = p_expense_id;
  PERFORM public.write_audit(CASE WHEN coalesce(p_submit, false) THEN 'expense.submitted' ELSE 'expense.draft_updated' END, 'expense', p_expense_id, NULL, NULL);
END $$;

CREATE OR REPLACE FUNCTION public.expense_cancel(p_expense_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_exp public.expenses;
BEGIN
  PERFORM public.assert_permission('expenses', 'delete');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Reason required' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found' USING ERRCODE = 'P0002'; END IF;
  IF v_exp.status NOT IN ('draft', 'pending') OR v_exp.transaction_id IS NOT NULL THEN
    RAISE EXCEPTION 'Paid or approved expenses cannot be deleted/cancelled' USING ERRCODE = '23514';
  END IF;
  IF v_exp.status = 'draft' THEN
    UPDATE public.expenses SET deleted_at = now(), status = 'cancelled', decision_reason = btrim(p_reason), updated_at = now() WHERE id = p_expense_id;
  ELSE
    UPDATE public.expenses SET status = 'cancelled', decided_by = auth.uid(), decided_at = now(), decision_reason = btrim(p_reason), updated_at = now() WHERE id = p_expense_id;
  END IF;
  PERFORM public.write_audit('expense.cancelled', 'expense', p_expense_id, jsonb_build_object('status', v_exp.status), jsonb_build_object('reason', btrim(p_reason)));
END $$;

CREATE OR REPLACE FUNCTION public.bulk_expense_action(
  p_ids uuid[], p_operation text, p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_id uuid; v_e public.expenses; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  IF p_operation IN ('delete_draft', 'cancel_submitted') THEN
    PERFORM public.assert_permission('expenses', 'delete');
  ELSE
    RAISE EXCEPTION 'Unsupported operation %', p_operation USING ERRCODE = '22023';
  END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 rows and provide a reason' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'expenses' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    BEGIN
      SELECT * INTO v_e FROM public.expenses WHERE id = v_id AND deleted_at IS NULL FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found'; END IF;
      IF p_operation = 'delete_draft' AND v_e.status <> 'draft' THEN
        RAISE EXCEPTION 'Only unsubmitted drafts can be bulk deleted';
      END IF;
      PERFORM public.expense_cancel(v_id, p_reason);
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', v_e.reference, 'status', 'succeeded', 'message', p_operation);
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', coalesce(v_e.reference, v_id::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'expenses', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 4. Wallets Bulk Freeze/Unfreeze & Approvals Bulk Reject ---------------------
CREATE OR REPLACE FUNCTION public.bulk_wallet_freeze(
  p_member_ids uuid[], p_freeze boolean, p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_mid uuid; v_name text; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
  v_op text := CASE WHEN p_freeze THEN 'freeze' ELSE 'unfreeze' END;
BEGIN
  PERFORM public.assert_permission('wallets', 'edit');
  IF coalesce(cardinality(p_member_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 wallets and provide a reason' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_member_ids::text || v_op);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'wallets' AND operation = v_op AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_mid IN ARRAY p_member_ids LOOP
    BEGIN
      SELECT full_name INTO v_name FROM public.members WHERE id = v_mid;
      IF NOT FOUND THEN RAISE EXCEPTION 'Member not found'; END IF;
      PERFORM public.wallet_toggle_freeze(v_mid, p_freeze, btrim(p_reason));
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_mid, 'label', v_name, 'status', 'succeeded', 'message', v_op || 'd');
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_mid, 'label', coalesce(v_name, v_mid::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'wallets', v_op, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

CREATE OR REPLACE FUNCTION public.bulk_approval_reject(
  p_tx_ids uuid[], p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_tid uuid; v_tm public.transaction_meta; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  PERFORM public.assert_permission('approvals', 'approve');
  IF coalesce(cardinality(p_tx_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 5 THEN
    RAISE EXCEPTION 'Select 1-100 pending approvals and provide a rejection reason (min 5 chars)' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_tx_ids::text || 'reject');
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'approvals' AND operation = 'reject' AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_tid IN ARRAY p_tx_ids LOOP
    BEGIN
      SELECT * INTO v_tm FROM public.transaction_meta WHERE transaction_id = v_tid FOR UPDATE;
      IF NOT FOUND OR v_tm.status <> 'pending' THEN
        RAISE EXCEPTION 'Approval % is not pending', v_tid;
      END IF;
      PERFORM public.reject_money_event(v_tid, btrim(p_reason));
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_tid, 'status', 'succeeded', 'message', 'Rejected');
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_tid, 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'approvals', 'reject', auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 5. Notification Drafts & Scheduled Campaigns -------------------------------
CREATE TABLE IF NOT EXISTS public.notification_campaigns (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title          text NOT NULL,
  body           text NOT NULL,
  kind           text NOT NULL DEFAULT 'info' CHECK (kind IN ('info', 'warning', 'success', 'error')),
  audience_scope text NOT NULL DEFAULT 'all_active' CHECK (audience_scope IN ('all_active', 'chit_overdue', 'selected_members')),
  member_ids     uuid[],
  scheduled_for  timestamptz,
  status         text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'scheduled', 'dispatched', 'cancelled')),
  sent_count     integer NOT NULL DEFAULT 0,
  created_by     uuid REFERENCES public.profiles (id),
  dispatched_at  timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.notification_campaigns ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notification_campaigns FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.notification_campaign_list()
RETURNS SETOF public.notification_campaigns
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  PERFORM public.assert_permission('notifications', 'view');
  RETURN QUERY SELECT * FROM public.notification_campaigns ORDER BY created_at DESC LIMIT 100;
END $$;

CREATE OR REPLACE FUNCTION public.notification_campaign_upsert(
  p_id             uuid DEFAULT NULL,
  p_title          text DEFAULT '',
  p_body           text DEFAULT '',
  p_kind           text DEFAULT 'info',
  p_audience_scope text DEFAULT 'all_active',
  p_scheduled_for  timestamptz DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; v_status text; v_cur public.notification_campaigns;
BEGIN
  PERFORM public.assert_permission('notifications', 'edit');
  IF length(btrim(coalesce(p_title, ''))) < 2 OR length(btrim(coalesce(p_body, ''))) < 2 THEN
    RAISE EXCEPTION 'Title and body required' USING ERRCODE = '22023';
  END IF;
  v_status := CASE WHEN p_scheduled_for IS NOT NULL THEN 'scheduled' ELSE 'draft' END;

  IF p_id IS NULL THEN
    INSERT INTO public.notification_campaigns (title, body, kind, audience_scope, scheduled_for, status, created_by)
    VALUES (btrim(p_title), btrim(p_body), coalesce(p_kind, 'info'), coalesce(p_audience_scope, 'all_active'), p_scheduled_for, v_status, auth.uid())
    RETURNING id INTO v_id;
  ELSE
    SELECT * INTO v_cur FROM public.notification_campaigns WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Campaign not found' USING ERRCODE = 'P0002'; END IF;
    IF v_cur.status NOT IN ('draft', 'scheduled') THEN
      RAISE EXCEPTION 'Sent or cancelled notifications cannot be edited' USING ERRCODE = '23514';
    END IF;
    UPDATE public.notification_campaigns
       SET title = btrim(p_title), body = btrim(p_body), kind = coalesce(p_kind, kind),
           audience_scope = coalesce(p_audience_scope, audience_scope),
           scheduled_for = p_scheduled_for, status = v_status, updated_at = now()
     WHERE id = p_id;
    v_id := p_id;
  END IF;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.notification_campaign_dispatch(p_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE c public.notification_campaigns; v_sent integer := 0;
BEGIN
  PERFORM public.assert_permission('notifications', 'edit');
  SELECT * INTO c FROM public.notification_campaigns WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Campaign not found' USING ERRCODE = 'P0002'; END IF;
  IF c.status NOT IN ('draft', 'scheduled') THEN
    RAISE EXCEPTION 'Campaign already %', c.status USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.notifications (member_id, title, body, kind)
  SELECT m.id, c.title, c.body, c.kind
    FROM public.members m
   WHERE m.deleted_at IS NULL AND m.status = 'active'
     AND (
       c.audience_scope = 'all_active'
       OR (c.audience_scope = 'chit_overdue' AND EXISTS (
         SELECT 1 FROM public.chit_installments ci WHERE ci.member_id = m.id AND ci.status = 'overdue'
       ))
       OR (c.audience_scope = 'selected_members' AND m.id = ANY(coalesce(c.member_ids, ARRAY[]::uuid[])))
     );
  GET DIAGNOSTICS v_sent = ROW_COUNT;

  UPDATE public.notification_campaigns
     SET status = 'dispatched', sent_count = v_sent, dispatched_at = now(), updated_at = now()
   WHERE id = p_id;

  PERFORM public.write_audit('notifications.campaign_dispatched', 'notification_campaign', p_id, NULL,
    jsonb_build_object('sent_count', v_sent));
  RETURN v_sent;
END $$;

CREATE OR REPLACE FUNCTION public.notification_campaign_action(p_ids uuid[], p_operation text, p_reason text DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; c public.notification_campaigns; v_cnt integer := 0;
BEGIN
  PERFORM public.assert_permission('notifications', 'edit');
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Select 1-100 items'; END IF;
  FOREACH v_id IN ARRAY p_ids LOOP
    SELECT * INTO c FROM public.notification_campaigns WHERE id = v_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Campaign not found'; END IF;
    IF p_operation = 'delete_draft' THEN
      IF c.status <> 'draft' THEN RAISE EXCEPTION 'Only unsent drafts can be deleted'; END IF;
      DELETE FROM public.notification_campaigns WHERE id = v_id;
    ELSIF p_operation = 'cancel_scheduled' THEN
      IF c.status <> 'scheduled' THEN RAISE EXCEPTION 'Only un-dispatched scheduled campaigns can be cancelled'; END IF;
      UPDATE public.notification_campaigns SET status = 'cancelled', updated_at = now() WHERE id = v_id;
    ELSE
      RAISE EXCEPTION 'Unsupported campaign operation %', p_operation;
    END IF;
    v_cnt := v_cnt + 1;
  END LOOP;
  RETURN v_cnt;
END $$;

-- 6. Saved Analytics & Report Views ------------------------------------------
CREATE OR REPLACE FUNCTION public.saved_view_list(p_page text)
RETURNS SETOF public.saved_views
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT * FROM public.saved_views
   WHERE page = p_page AND (profile_id = auth.uid() OR is_shared)
   ORDER BY created_at DESC;
END $$;

CREATE OR REPLACE FUNCTION public.saved_view_upsert(
  p_page      text,
  p_name      text,
  p_query     jsonb,
  p_is_shared boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  IF length(btrim(coalesce(p_name, ''))) < 2 THEN RAISE EXCEPTION 'View name required'; END IF;
  INSERT INTO public.saved_views (profile_id, page, name, query, is_shared)
  VALUES (auth.uid(), p_page, btrim(p_name), coalesce(p_query, '{}'::jsonb), coalesce(p_is_shared, false))
  ON CONFLICT (profile_id, page, name) DO UPDATE
    SET query = excluded.query, is_shared = excluded.is_shared
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.saved_view_delete(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  DELETE FROM public.saved_views
   WHERE id = p_id AND (profile_id = auth.uid() OR public.current_role_name() = 'super_admin');
END $$;

-- 7. Settings Categorization & Safe Default Reset ----------------------------
ALTER TABLE public.platform_settings
  ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'general',
  ADD COLUMN IF NOT EXISTS default_value text,
  ADD COLUMN IF NOT EXISTS effective_from date DEFAULT current_date;

INSERT INTO public.platform_settings (key, value, default_value, description, category) VALUES
  ('club_name', 'Zytuna Knowledge Club', 'Zytuna Knowledge Club', 'Display name of the club on portals & receipts', 'general'),
  ('club_timezone', 'Asia/Kolkata', 'Asia/Kolkata', 'Display timezone for scheduled draws & receipts', 'general'),
  ('membership_auto_approve', 'false', 'false', 'Automatically approve newly submitted member profiles', 'membership'),
  ('chit_default_due_day', '24', '24', 'Default recurring monthly due day (1-28)', 'chit'),
  ('chit_default_grace_days', '0', '0', 'Default grace days before late marking (0-10)', 'chit'),
  ('chit_max_redraws_default', '1', '1', 'Default authorized redraw allowance per cycle', 'chit'),
  ('payment_require_utr', 'true', 'true', 'Require UTR/external ref for UPI/Bank transfers', 'payment'),
  ('dual_control_threshold_paise', '500000', '500000', 'Payouts above this amount require second approver', 'approval'),
  ('receipt_prefix', 'ZKC-RCPT', 'ZKC-RCPT', 'Receipt numbering prefix', 'receipt'),
  ('notif_d3_enabled', 'true', 'true', 'Send automatic chit reminder 3 days before due date', 'notifications'),
  ('session_idle_timeout_mins', '60', '60', 'Admin web idle lock reminder threshold (minutes)', 'security')
ON CONFLICT (key) DO UPDATE SET category = excluded.category, default_value = coalesce(platform_settings.default_value, excluded.default_value);

UPDATE public.platform_settings SET category = 'approval' WHERE key ILIKE '%approval%' OR key ILIKE '%dual%';
UPDATE public.platform_settings SET category = 'finance' WHERE key ILIKE '%receipt%' OR key ILIKE '%emergency%' OR key ILIKE '%finance%';
UPDATE public.platform_settings SET category = 'chit' WHERE key ILIKE 'chit%';

CREATE OR REPLACE FUNCTION public.settings_reset_defaults(p_category text, p_reason text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_count integer := 0; v_before jsonb;
BEGIN
  PERFORM public.assert_permission('settings', 'edit');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Reason required' USING ERRCODE = '22023'; END IF;
  SELECT jsonb_object_agg(key, value) INTO v_before FROM public.platform_settings WHERE category = p_category;

  UPDATE public.platform_settings
     SET value = default_value, updated_at = now()
   WHERE category = p_category AND default_value IS NOT NULL AND value IS DISTINCT FROM default_value;
  GET DIAGNOSTICS v_count = ROW_COUNT;

  PERFORM public.write_audit('settings.reset_defaults', 'platform_settings', NULL, v_before,
    jsonb_build_object('category', p_category, 'reset_count', v_count, 'reason', btrim(p_reason)));
  RETURN v_count;
END $$;

-- 8. Grants ------------------------------------------------------------------
REVOKE ALL ON FUNCTION
  public.emergency_create_draft(uuid, text, bigint, integer, text),
  public.emergency_update_draft(uuid, text, bigint, integer, text, boolean),
  public.emergency_cancel_request(uuid, text),
  public.bulk_emergency_action(uuid[], text, text, text),
  public.zf_cancel_contribution(uuid, text),
  public.bulk_zythuna_action(uuid[], text, text, text),
  public.expense_create_draft(uuid, uuid, bigint, text, date, text, boolean, text),
  public.expense_update_draft(uuid, text, bigint, text, boolean, text, boolean),
  public.expense_cancel(uuid, text),
  public.bulk_expense_action(uuid[], text, text, text),
  public.bulk_wallet_freeze(uuid[], boolean, text, text),
  public.bulk_approval_reject(uuid[], text, text),
  public.notification_campaign_list(),
  public.notification_campaign_upsert(uuid, text, text, text, text, timestamptz),
  public.notification_campaign_dispatch(uuid),
  public.notification_campaign_action(uuid[], text, text),
  public.saved_view_list(text),
  public.saved_view_upsert(text, text, jsonb, boolean),
  public.saved_view_delete(uuid),
  public.settings_reset_defaults(text, text)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.emergency_create_draft(uuid, text, bigint, integer, text),
  public.emergency_update_draft(uuid, text, bigint, integer, text, boolean),
  public.emergency_cancel_request(uuid, text),
  public.bulk_emergency_action(uuid[], text, text, text),
  public.zf_cancel_contribution(uuid, text),
  public.bulk_zythuna_action(uuid[], text, text, text),
  public.expense_create_draft(uuid, uuid, bigint, text, date, text, boolean, text),
  public.expense_update_draft(uuid, text, bigint, text, boolean, text, boolean),
  public.expense_cancel(uuid, text),
  public.bulk_expense_action(uuid[], text, text, text),
  public.bulk_wallet_freeze(uuid[], boolean, text, text),
  public.bulk_approval_reject(uuid[], text, text),
  public.notification_campaign_list(),
  public.notification_campaign_upsert(uuid, text, text, text, text, timestamptz),
  public.notification_campaign_dispatch(uuid),
  public.notification_campaign_action(uuid[], text, text),
  public.saved_view_list(text),
  public.saved_view_upsert(text, text, jsonb, boolean),
  public.saved_view_delete(uuid),
  public.settings_reset_defaults(text, text)
TO authenticated;


-- -----------------------------------------------------------------------------
-- SECTION FROM: 25_fix_approval_ledger_posting.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 25_fix_approval_ledger_posting.sql â€” DEF-10 Hotfix Migration
-- Safe for both fresh DBs after 20 and already-migrated staging/production DBs.
-- Fixes:
--   1. approve_money_event(): replaces buggy `(memo IS NULL OR memo NOT LIKE '% intake')`
--      with `memo = 'final'` so exact `'intake'` entries NEVER masquerade as final
--      postings and skip final credit/debit legs (CHIT_INSTALLMENT, WALLET_TOPUP,
--      WALLET_WITHDRAWAL, EMERGENCY_CONTRIBUTION, EMERGENCY_REPAYMENT,
--      ZYTHUNA_CONTRIBUTION).
--   2. Adds read-only super_admin diagnostic RPC `audit_completed_missing_final_legs()`
--      to inspect any historical completed transactions missing final postings.
-- Does NOT alter historical ledger_entries or artificially modify fund balances.
-- =============================================================================


CREATE OR REPLACE FUNCTION public.approve_money_event(
  p_transaction_id uuid,
  p_note           text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta       public.transaction_meta;
  v_cat        public.transaction_categories;
  v_route      public.category_routing;
  v_approval   public.approvals;
  v_required   integer;
  v_count      integer;
  v_final_legs integer;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('zytuna-finance-categories', 0));

  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Transaction % not found', p_transaction_id USING ERRCODE = 'P0002';
  END IF;
  IF v_meta.status <> 'pending' THEN
    RAISE EXCEPTION 'Transaction % is %, not pending', p_transaction_id, v_meta.status USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = v_meta.category_id;
  PERFORM public.assert_permission(v_cat.module, 'approve');

  IF v_meta.member_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.wallet_status WHERE member_id = v_meta.member_id AND status = 'frozen'
  ) THEN
    RAISE EXCEPTION 'Wallet is frozen for this member' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_approval
    FROM public.approvals
   WHERE entity_type = 'transaction' AND entity_id = p_transaction_id
   ORDER BY created_at
   LIMIT 1
   FOR UPDATE;

  IF v_approval.id IS NULL THEN
    INSERT INTO public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
    VALUES ('transaction', p_transaction_id, 'pending', v_meta.requested_by,
            public.required_approvals_for(v_meta.amount_paise))
    RETURNING * INTO v_approval;
  END IF;

  IF v_approval.required_approvals > 1 THEN
    IF EXISTS (
      SELECT 1 FROM public.approval_steps
       WHERE approval_id = v_approval.id AND approver_id = auth.uid()
    ) THEN
      RAISE EXCEPTION 'A distinct second approver is required for this amount' USING ERRCODE = '42501';
    END IF;
  END IF;

  INSERT INTO public.approval_steps (approval_id, approver_id, decision, note)
  VALUES (v_approval.id, auth.uid(), 'approved', p_note)
  ON CONFLICT (approval_id, approver_id) DO NOTHING;

  v_required := v_approval.required_approvals;
  SELECT count(*) INTO v_count
    FROM public.approval_steps
   WHERE approval_id = v_approval.id AND decision = 'approved';

  IF v_count < v_required THEN
    PERFORM public.write_audit('transaction.approval_cast', 'transaction', p_transaction_id, NULL,
      jsonb_build_object('approvals', v_count, 'required', v_required));
    RETURN 'awaiting_second_approver';
  END IF;

  -- DEF-10 FIX: post_routed_legs records exact memo = 'intake' and memo = 'final'.
  -- Check memo = 'final' (NOT LIKE '% intake' previously matched exact 'intake'!).
  SELECT count(*) INTO v_final_legs
    FROM public.ledger_entries
   WHERE transaction_id = p_transaction_id
     AND memo = 'final';

  SELECT * INTO v_route FROM public.category_routing WHERE category_id = v_cat.id;

  IF v_final_legs = 0 AND v_route.final_debit_kind IS NOT NULL THEN
    PERFORM public.post_routed_legs(p_transaction_id, v_route, v_meta.member_id, v_meta.amount_paise, 'final');
    PERFORM public.assert_balanced(p_transaction_id);
  END IF;

  UPDATE public.transaction_meta
     SET status = 'completed', decided_by = auth.uid(), decided_at = now()
   WHERE transaction_id = p_transaction_id;

  UPDATE public.approvals SET status = 'approved' WHERE id = v_approval.id;

  PERFORM public.apply_domain_approval(p_transaction_id);

  PERFORM public.write_audit('transaction.approved', 'transaction', p_transaction_id,
    jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'completed'));

  INSERT INTO public.notifications (member_id, title, body, kind)
  SELECT v_meta.member_id, 'Payment completed', c.name || ' Â· ' || (v_meta.amount_paise / 100)::text || ' INR', 'success'
    FROM public.transaction_categories c
   WHERE c.id = v_meta.category_id AND v_meta.member_id IS NOT NULL;

  RETURN 'completed';
END
$$;

-- Read-only diagnostic RPC listing any completed transactions missing final postings
-- (excluding transactions already remediated via linked_type = 'def10_remediation').
CREATE OR REPLACE FUNCTION public.audit_completed_missing_final_legs()
RETURNS TABLE (
  transaction_id    uuid,
  reference         text,
  category_code     text,
  module            text,
  member_id         uuid,
  amount_paise      bigint,
  final_debit_kind  text,
  final_credit_kind text,
  intake_legs_count bigint,
  final_legs_count  bigint,
  decided_at        timestamptz,
  created_at        timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  PERFORM public.assert_super_admin();

  RETURN QUERY
  SELECT tm.transaction_id,
         lt.reference,
         tc.code AS category_code,
         tm.module,
         tm.member_id,
         tm.amount_paise,
         cr.final_debit_kind,
         cr.final_credit_kind,
         (SELECT count(*) FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'intake') AS intake_legs_count,
         (SELECT count(*) FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final') AS final_legs_count,
         tm.decided_at,
         tm.created_at
    FROM public.transaction_meta tm
    JOIN public.ledger_transactions lt ON lt.id = tm.transaction_id
    JOIN public.transaction_categories tc ON tc.id = tm.category_id
    JOIN public.category_routing cr ON cr.category_id = tc.id
   WHERE tm.status = 'completed'
     AND tc.code NOT IN ('ADJUSTMENT', 'REVERSAL')
     AND cr.final_debit_kind IS NOT NULL
     AND cr.final_credit_kind IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM public.ledger_entries le
        WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final'
     )
     AND NOT EXISTS (
       SELECT 1 FROM public.transaction_meta rm
        WHERE rm.linked_type = 'def10_remediation'
          AND rm.linked_id = tm.transaction_id
          AND rm.status = 'completed'
     )
   ORDER BY tm.created_at;
END
$$;

REVOKE ALL ON FUNCTION public.approve_money_event(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_money_event(uuid, text) TO authenticated;

REVOKE ALL ON FUNCTION public.audit_completed_missing_final_legs() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.audit_completed_missing_final_legs() TO authenticated;



-- -----------------------------------------------------------------------------
-- SECTION FROM: 01_PRD3_DATABASE_UPGRADE.sql
-- -----------------------------------------------------------------------------
-- =============================================================================
-- 01_PRD3_DATABASE_UPGRADE.sql
-- Zytuna Knowledge Club â€” PRD 3 Consolidated Database Upgrade (v3.0.0)
--
-- TARGET: Existing Supabase PostgreSQL database (after base blocks 01-17,
--         with or without migrations 18-27 already applied).
-- DO NOT run 00_COMPLETE_SCHEMA.sql against an existing production database.
--
-- FEATURES & GUARANTEES:
--   * Executes inside a single transaction (BEGIN ... COMMIT) with preflight
--     and post-upgrade assertions. Any critical failure rolls back cleanly.
--   * Idempotent: detects installed version and safely handles repeat runs.
--   * Preserves all existing users, ledger rows, historical chit groups
--     (including legacy 3-slot/6-cycle groups), commissions, and balances.
--   * Consolidates DEF-01, DEF-02, DEF-03, DEF-10 fixes, zero-commission
--     guards, member-level financial participation registry, automatic roster
--     preview/sync/activation, partial & wallet-transfer chit collections,
--     group-scoped payout safety, safe hard-delete of unused drafts, and
--     reconciled inflow/outflow reporting.
-- =============================================================================


-- =============================================================================
-- 1. PREFLIGHT CHECKS & SCHEMA VERSIONING
-- =============================================================================
DO $$
DECLARE
  v_missing text[];
  v_unbalanced integer;
BEGIN
  SELECT array_agg(t) INTO v_missing
  FROM unnest(ARRAY[
    'members','profiles','accounts','ledger_transactions','ledger_entries',
    'transaction_categories','category_routing','transaction_meta',
    'chit_groups','chit_members','chit_cycles','chit_installments',
    'chit_draws','chit_payouts','permission_catalog','admin_permissions',
    'role_permissions','platform_settings','audit_logs'
  ]) AS t
  WHERE to_regclass('public.' || t) IS NULL;

  IF cardinality(v_missing) > 0 THEN
    RAISE EXCEPTION 'Preflight failed: missing base table(s): %. For a fresh database install 00_COMPLETE_SCHEMA.sql instead.',
      array_to_string(v_missing, ', ');
  END IF;

  SELECT count(*) INTO v_unbalanced
  FROM (
    SELECT transaction_id
      FROM public.ledger_entries
     GROUP BY transaction_id
    HAVING sum(debit_paise) <> sum(credit_paise)
  ) s;

  IF v_unbalanced > 0 THEN
    RAISE EXCEPTION 'Preflight failed: % unbalanced ledger transaction(s) detected. Resolve ledger drift before upgrading.', v_unbalanced;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.schema_versions (
  version     text PRIMARY KEY,
  description text NOT NULL,
  applied_at  timestamptz NOT NULL DEFAULT now(),
  applied_by  uuid
);

ALTER TABLE public.schema_versions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS ref_read_schema_versions ON public.schema_versions;
CREATE POLICY ref_read_schema_versions ON public.schema_versions
  FOR SELECT TO authenticated USING (true);
REVOKE ALL ON public.schema_versions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.schema_versions TO authenticated;

-- =============================================================================
-- 2. CONSOLIDATED PREREQUISITE SCHEMA FOUNDATIONS (safe if 18-27 already ran)
-- =============================================================================

ALTER TABLE public.transaction_categories
  ADD COLUMN IF NOT EXISTS custom_finance boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS description    text;

ALTER TABLE public.platform_settings
  ADD COLUMN IF NOT EXISTS category       text NOT NULL DEFAULT 'general',
  ADD COLUMN IF NOT EXISTS default_value  text,
  ADD COLUMN IF NOT EXISTS effective_from date DEFAULT current_date;

ALTER TABLE public.members
  ADD COLUMN IF NOT EXISTS archived_at     timestamptz,
  ADD COLUMN IF NOT EXISTS archived_reason text;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS applied_template_code text,
  ADD COLUMN IF NOT EXISTS session_revoked_at    timestamptz;

ALTER TABLE public.chit_groups
  ADD COLUMN IF NOT EXISTS description             text,
  ADD COLUMN IF NOT EXISTS archived_at             timestamptz,
  ADD COLUMN IF NOT EXISTS exclude_prior_receivers boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS all_continue_paying     boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS first_draw_at           timestamptz;

ALTER TABLE public.chit_cycles
  ADD COLUMN IF NOT EXISTS scheduled_draw_at timestamptz;

ALTER TABLE public.chit_installments
  ADD COLUMN IF NOT EXISTS paid_paise bigint NOT NULL DEFAULT 0;

DO $$
DECLARE v_con text;
BEGIN
  SELECT conname INTO v_con
    FROM pg_constraint
   WHERE conrelid = 'public.chit_installments'::regclass
     AND contype = 'c'
     AND pg_get_constraintdef(oid) ILIKE '%status%';
  IF v_con IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.chit_installments DROP CONSTRAINT %I', v_con);
  END IF;
  ALTER TABLE public.chit_installments
    ADD CONSTRAINT chit_installments_status_check
    CHECK (status IN ('pending', 'partial', 'paid', 'overdue', 'waived'));

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conrelid = 'public.chit_installments'::regclass
       AND conname = 'chit_installments_paid_paise_check'
  ) THEN
    ALTER TABLE public.chit_installments
      ADD CONSTRAINT chit_installments_paid_paise_check CHECK (paid_paise >= 0);
  END IF;
END $$;

-- Backfill paid_paise on previously paid installments (idempotent)
UPDATE public.chit_installments
   SET paid_paise = amount_paise + late_fee_paise
 WHERE status = 'paid' AND paid_paise = 0;

-- Additive group/cycle attribution on transaction_meta (does not mutate ledger_entries)
ALTER TABLE public.transaction_meta
  ADD COLUMN IF NOT EXISTS chit_group_id uuid REFERENCES public.chit_groups (id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS chit_cycle_id uuid REFERENCES public.chit_cycles (id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS transaction_meta_chit_group_idx
  ON public.transaction_meta (chit_group_id, status, created_at DESC)
  WHERE chit_group_id IS NOT NULL;

-- Backfill attribution for existing chit_installment & chit_cycle transactions
UPDATE public.transaction_meta tm
   SET chit_group_id = ci.group_id,
       chit_cycle_id = ci.cycle_id
  FROM public.chit_installments ci
 WHERE tm.linked_type = 'chit_installment'
   AND tm.linked_id = ci.id
   AND tm.chit_group_id IS NULL;

UPDATE public.transaction_meta tm
   SET chit_group_id = cc.group_id,
       chit_cycle_id = cc.id
  FROM public.chit_cycles cc
 WHERE tm.linked_type = 'chit_cycle'
   AND tm.linked_id = cc.id
   AND tm.chit_group_id IS NULL;

-- Expand receiver_method constraint to permit 'hybrid' alongside legacy modes
DO $$
DECLARE v_cname text;
BEGIN
  SELECT conname INTO v_cname
    FROM pg_constraint
   WHERE conrelid = 'public.chit_groups'::regclass
     AND contype = 'c'
     AND pg_get_constraintdef(oid) LIKE '%receiver_method%';
  IF v_cname IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.chit_groups DROP CONSTRAINT %I', v_cname);
  END IF;
  ALTER TABLE public.chit_groups
    ADD CONSTRAINT chit_groups_receiver_method_check
    CHECK (receiver_method IN ('auction', 'spin', 'manual', 'hybrid'));
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS chit_payouts_one_prize_per_cycle
  ON public.chit_payouts (cycle_id)
  WHERE kind = 'prize';

CREATE TABLE IF NOT EXISTS public.chit_draw_links (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  group_id     uuid NOT NULL REFERENCES public.chit_groups (id) ON DELETE CASCADE,
  cycle_id     uuid NOT NULL REFERENCES public.chit_cycles (id) ON DELETE CASCADE,
  token_hash   text NOT NULL UNIQUE,
  label        text,
  require_auth boolean NOT NULL DEFAULT true,
  expires_at   timestamptz NOT NULL,
  revoked_at   timestamptz,
  created_by   uuid REFERENCES public.profiles (id),
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS chit_draw_links_cycle_idx
  ON public.chit_draw_links (cycle_id, revoked_at, expires_at);
ALTER TABLE public.chit_draw_links ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS staff_read_chit_draw_links ON public.chit_draw_links;
CREATE POLICY staff_read_chit_draw_links ON public.chit_draw_links
  FOR SELECT TO authenticated
  USING (public.has_permission('chit', 'view'));
REVOKE ALL ON public.chit_draw_links FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.chit_draw_links TO authenticated;

CREATE TABLE IF NOT EXISTS public.bulk_operation_batches (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id      text NOT NULL,
  module          text NOT NULL,
  operation       text NOT NULL,
  actor_id        uuid NOT NULL REFERENCES public.profiles (id),
  payload_hash    text NOT NULL,
  reason          text NOT NULL,
  total_count     integer NOT NULL,
  succeeded_count integer NOT NULL DEFAULT 0,
  failed_count    integer NOT NULL DEFAULT 0,
  unchanged_count integer NOT NULL DEFAULT 0,
  results         jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (actor_id, module, operation, request_id)
);
ALTER TABLE public.bulk_operation_batches ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS staff_read_bulk_batches ON public.bulk_operation_batches;
CREATE POLICY staff_read_bulk_batches ON public.bulk_operation_batches
  FOR SELECT TO authenticated
  USING (public.current_role_name() = 'super_admin' OR actor_id = auth.uid());
REVOKE ALL ON public.bulk_operation_batches FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.bulk_operation_batches TO authenticated;

-- Zero-commission & slot/cycle parity guard for NEW chit groups (preserves legacy groups)
CREATE OR REPLACE FUNCTION public.zytuna_guard_new_chit_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.commission_bp IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'New chit groups must have zero commission' USING ERRCODE = '23514';
    END IF;
    IF NEW.total_cycles IS DISTINCT FROM NEW.member_slots THEN
      RAISE EXCEPTION 'New chit groups require one cycle per slot' USING ERRCODE = '23514';
    END IF;
    IF NEW.receiver_method NOT IN ('spin', 'manual', 'hybrid') THEN
      RAISE EXCEPTION 'New chit groups require spin, manual, or hybrid selection' USING ERRCODE = '23514';
    END IF;
  ELSE
    IF NEW.commission_bp IS DISTINCT FROM OLD.commission_bp THEN
      RAISE EXCEPTION 'Commission change requires reviewed migration' USING ERRCODE = '23514';
    END IF;
    IF OLD.commission_bp = 0 AND OLD.total_cycles = OLD.member_slots
       AND NEW.total_cycles IS DISTINCT FROM NEW.member_slots THEN
      RAISE EXCEPTION 'Cycles must equal member slots' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS zytuna_guard_new_chit_commission ON public.chit_groups;
CREATE TRIGGER zytuna_guard_new_chit_commission
  BEFORE INSERT OR UPDATE OF commission_bp, total_cycles, member_slots, receiver_method
  ON public.chit_groups
  FOR EACH ROW
  EXECUTE FUNCTION public.zytuna_guard_new_chit_commission();
REVOKE ALL ON FUNCTION public.zytuna_guard_new_chit_commission() FROM PUBLIC, anon, authenticated;

-- Internal wallet-to-chit transfer category (no external cash double-counting)
INSERT INTO public.transaction_categories (code, name, direction, module, requires_approval, is_active, custom_finance, description)
VALUES (
  'CHIT_INSTALLMENT_WALLET',
  'Chit installment (wallet transfer)',
  'internal',
  'chit',
  true,
  true,
  false,
  'Internal transfer from member available wallet balance to Chit fund pool.'
)
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.category_routing (
  category_id, intake_debit_kind, intake_credit_kind,
  final_debit_kind, final_credit_kind, target_fund_module, auto_post
)
SELECT c.id, 'member_available', 'member_locked', 'member_locked', 'fund_chit', 'chit', false
  FROM public.transaction_categories c
 WHERE c.code = 'CHIT_INSTALLMENT_WALLET'
ON CONFLICT (category_id) DO NOTHING;

-- Expand permission catalog for PRD 3 granular actions
INSERT INTO public.permission_catalog (module, action, label, sort_order) VALUES
  ('members', 'create',  'Add member records',                  82),
  ('members', 'delete',  'Archive or remove members',           83),
  ('members', 'export',  'Export member register',              84),
  ('members', 'approve', 'Approve members & fund memberships',  85),
  ('chit',    'edit',    'Edit chit schemes',                   47),
  ('chit',    'delete',  'Delete unused draft chit groups',     48),
  ('chit',    'export',  'Export chit data',                    49)
ON CONFLICT (module, action) DO UPDATE
  SET label = excluded.label, sort_order = excluded.sort_order;

INSERT INTO public.platform_settings (key, value, default_value, description, category) VALUES
  ('chit_default_installment_paise', '50000', '50000', 'Default monthly chit installment in paise (â‚¹500)', 'chit'),
  ('chit_default_due_day',           '24',    '24',    'Default recurring monthly due day (1-28)',          'chit'),
  ('chit_default_grace_days',        '0',     '0',     'Default grace days before late marking (0-10)',     'chit'),
  ('chit_max_redraws_default',       '1',     '1',     'Default authorized redraw allowance per cycle',     'chit'),
  ('enable_bulk_financial_approve',  'false', 'false', 'Allow bulk financial posting/approval/reversal',    'approval')
ON CONFLICT (key) DO NOTHING;

-- =============================================================================
-- 3. MEMBER-LEVEL FINANCIAL PARTICIPATION REGISTRY
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.member_fund_memberships (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  member_id      uuid NOT NULL REFERENCES public.members (id) ON DELETE CASCADE,
  fund_code      text NOT NULL CHECK (fund_code IN ('chit', 'wallet', 'emergency', 'zythuna')),
  status         text NOT NULL DEFAULT 'not_enrolled'
                 CHECK (status IN ('not_enrolled', 'requested', 'approved', 'rejected', 'suspended', 'exit_pending', 'ended')),
  requested_at   timestamptz,
  requested_by   uuid,
  approved_at    timestamptz,
  approved_by    uuid,
  effective_date date,
  ended_at       timestamptz,
  reason         text,
  terms_accepted boolean NOT NULL DEFAULT false,
  terms_version  text,
  notes          text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (member_id, fund_code)
);

CREATE INDEX IF NOT EXISTS member_fund_memberships_fund_status_idx
  ON public.member_fund_memberships (fund_code, status);

DROP TRIGGER IF EXISTS member_fund_memberships_touch ON public.member_fund_memberships;
CREATE TRIGGER member_fund_memberships_touch
  BEFORE UPDATE ON public.member_fund_memberships
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE IF NOT EXISTS public.member_fund_membership_history (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  membership_id   uuid REFERENCES public.member_fund_memberships (id) ON DELETE CASCADE,
  member_id       uuid NOT NULL REFERENCES public.members (id) ON DELETE CASCADE,
  fund_code       text NOT NULL CHECK (fund_code IN ('chit', 'wallet', 'emergency', 'zythuna')),
  previous_status text,
  new_status      text NOT NULL,
  effective_date  date,
  reason          text,
  actor_id        uuid,
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS member_fund_history_member_idx
  ON public.member_fund_membership_history (member_id, fund_code, created_at DESC);

ALTER TABLE public.member_fund_memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.member_fund_membership_history ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS staff_read_fund_memberships ON public.member_fund_memberships;
CREATE POLICY staff_read_fund_memberships ON public.member_fund_memberships
  FOR SELECT TO authenticated
  USING (
    public.current_role_name() IN ('super_admin', 'admin', 'reviewer')
    OR member_id = public.current_member_id()
  );

DROP POLICY IF EXISTS staff_read_fund_membership_history ON public.member_fund_membership_history;
CREATE POLICY staff_read_fund_membership_history ON public.member_fund_membership_history
  FOR SELECT TO authenticated
  USING (
    public.current_role_name() IN ('super_admin', 'admin', 'reviewer')
    OR member_id = public.current_member_id()
  );

REVOKE ALL ON public.member_fund_memberships FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.member_fund_membership_history FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.member_fund_memberships TO authenticated;
GRANT SELECT ON public.member_fund_membership_history TO authenticated;

-- Safe non-destructive backfill:
-- 1) Preserve existing wallet access for members who already have wallet accounts.
INSERT INTO public.member_fund_memberships (member_id, fund_code, status, approved_at, effective_date, reason)
SELECT DISTINCT a.owner_member_id, 'wallet', 'approved', now(), current_date, 'Backfilled from existing wallet account'
  FROM public.accounts a
  JOIN public.members m ON m.id = a.owner_member_id
 WHERE a.owner_member_id IS NOT NULL
   AND m.deleted_at IS NULL
ON CONFLICT (member_id, fund_code) DO NOTHING;

-- 2) Flag existing chit_members enrollments as 'requested' pending explicit owner review
--    (does NOT auto-approve all 25 students and does NOT alter active group rosters).
INSERT INTO public.member_fund_memberships (member_id, fund_code, status, requested_at, reason)
SELECT DISTINCT cm.member_id, 'chit', 'requested', min(cm.joined_at), 'Legacy chit enrollment pending owner confirmation in PRD 3 registry'
  FROM public.chit_members cm
  JOIN public.chit_groups g ON g.id = cm.group_id
  JOIN public.members m ON m.id = cm.member_id
 WHERE cm.status = 'active'
   AND g.deleted_at IS NULL
   AND m.deleted_at IS NULL
 GROUP BY cm.member_id
ON CONFLICT (member_id, fund_code) DO NOTHING;

-- 3) Preserve existing emergency/zythuna historical participation evidence
INSERT INTO public.member_fund_memberships (member_id, fund_code, status, approved_at, effective_date, reason)
SELECT DISTINCT er.member_id, 'emergency', 'approved', min(er.created_at), current_date, 'Backfilled from existing emergency fund history'
  FROM public.emergency_requests er
  JOIN public.members m ON m.id = er.member_id
 WHERE m.deleted_at IS NULL
 GROUP BY er.member_id
ON CONFLICT (member_id, fund_code) DO NOTHING;

INSERT INTO public.member_fund_memberships (member_id, fund_code, status, approved_at, effective_date, reason)
SELECT DISTINCT zc.member_id, 'zythuna', 'approved', min(zc.created_at), current_date, 'Backfilled from existing Zytuna fund history'
  FROM public.zf_contributions zc
  JOIN public.members m ON m.id = zc.member_id
 WHERE m.deleted_at IS NULL AND zc.status = 'verified'
 GROUP BY zc.member_id
ON CONFLICT (member_id, fund_code) DO NOTHING;

-- =============================================================================
-- 4. SIGNUP TRIGGER & FUND PARTICIPATION WORKFLOWS
-- =============================================================================

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_member       uuid;
  v_name         text;
  v_auto_approve boolean;
  v_approval     text;
  v_mem_num      text;
  v_reqs         jsonb;
  v_chit_terms   boolean;
  v_fund         text;
  v_mship_id     uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = NEW.id) THEN
    RETURN NEW;
  END IF;
  IF EXISTS (SELECT 1 FROM public.admin_invitations i WHERE lower(i.email) = lower(NEW.email)) THEN
    RETURN NEW;
  END IF;
  IF coalesce(NEW.raw_app_meta_data ->> 'staff_account', '') = 'true' THEN
    RETURN NEW;
  END IF;

  v_name := coalesce(nullif(btrim(NEW.raw_user_meta_data ->> 'full_name'), ''), split_part(NEW.email, '@', 1));
  v_auto_approve := lower(coalesce(public.setting('auto_approve_members', 'false'), 'false')) = 'true';
  v_approval := CASE WHEN v_auto_approve THEN 'approved' ELSE 'pending' END;

  SELECT m.id INTO v_member
    FROM public.members m
   WHERE lower(m.email) = lower(NEW.email) AND m.deleted_at IS NULL
   LIMIT 1;

  IF v_member IS NULL THEN
    v_mem_num := CASE WHEN v_auto_approve THEN 'ZKC-' || nextval('public.member_number_seq') ELSE NULL END;
    INSERT INTO public.members (full_name, email, phone, status, approval_status, member_number, approved_at)
    VALUES (
      v_name,
      NEW.email,
      nullif(btrim(NEW.raw_user_meta_data ->> 'phone'), ''),
      'active',
      v_approval,
      v_mem_num,
      CASE WHEN v_auto_approve THEN now() ELSE NULL END
    )
    RETURNING id INTO v_member;
  END IF;

  INSERT INTO public.profiles (id, full_name, email, phone, role, status, member_id)
  VALUES (
    NEW.id, v_name, NEW.email,
    nullif(btrim(NEW.raw_user_meta_data ->> 'phone'), ''),
    'member', 'active', v_member
  );

  -- Record ONLY explicitly opted-in fund participation requests (never auto-approve, never post money)
  v_reqs := coalesce(NEW.raw_user_meta_data -> 'fund_requests', '{}'::jsonb);
  v_chit_terms := coalesce((NEW.raw_user_meta_data ->> 'chit_terms_accepted')::boolean, false);

  FOR v_fund IN SELECT unnest(ARRAY['chit', 'wallet', 'emergency', 'zythuna']) LOOP
    IF coalesce((v_reqs ->> v_fund)::boolean, false) IS TRUE THEN
      INSERT INTO public.member_fund_memberships (
        member_id, fund_code, status, requested_at, requested_by,
        reason, terms_accepted, terms_version
      ) VALUES (
        v_member, v_fund, 'requested', now(), NEW.id,
        'Opted in during member signup',
        CASE WHEN v_fund = 'chit' THEN v_chit_terms ELSE true END,
        CASE WHEN v_fund = 'chit' AND v_chit_terms THEN 'chit-prd3-v1' ELSE NULL END
      )
      ON CONFLICT (member_id, fund_code) DO NOTHING
      RETURNING id INTO v_mship_id;

      IF v_mship_id IS NOT NULL THEN
        INSERT INTO public.member_fund_membership_history (
          membership_id, member_id, fund_code, previous_status, new_status, reason, actor_id
        ) VALUES (
          v_mship_id, v_member, v_fund, 'not_enrolled', 'requested', 'Opted in during member signup', NEW.id
        );
      END IF;
    END IF;
  END LOOP;

  IF NOT v_auto_approve THEN
    INSERT INTO public.notifications (profile_id, title, body, kind)
    SELECT p.id, 'New member awaiting approval',
           v_name || ' (' || coalesce(NEW.email, 'no email') || ') registered.', 'info'
      FROM public.profiles p
     WHERE p.role = 'super_admin' AND p.status = 'active';
  END IF;

  RETURN NEW;
END
$$;

-- Approve member: approve club membership ONLY (never silently force-enroll into Chit/Emergency/Zythuna)
CREATE OR REPLACE FUNCTION public.approve_member(p_member_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_num text;
BEGIN
  IF NOT (public.has_permission('members', 'edit') OR public.has_permission('members', 'approve')) THEN
    RAISE EXCEPTION 'Not allowed to approve members' USING ERRCODE = '42501';
  END IF;

  UPDATE public.members
     SET approval_status = 'approved',
         status = 'active',
         rejection_reason = null,
         member_number = coalesce(member_number, 'ZKC-' || nextval('public.member_number_seq')),
         approved_by = auth.uid(),
         approved_at = now(),
         updated_at = now()
   WHERE id = p_member_id AND deleted_at IS NULL
  RETURNING member_number INTO v_num;

  IF v_num IS NULL THEN
    RAISE EXCEPTION 'Member not found' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.notifications (member_id, title, body, kind)
  VALUES (p_member_id, 'Membership approved', 'Welcome to Zytuna Knowledge Club. Your member number is ' || v_num || '.', 'success');

  PERFORM public.write_audit('member.approved', 'member', p_member_id, NULL,
    jsonb_build_object('member_number', v_num));
  RETURN v_num;
END
$$;

-- Member self-service: request participation in a fund (pending admin approval)
CREATE OR REPLACE FUNCTION public.member_request_fund_participation(
  p_fund_code      text,
  p_terms_accepted boolean DEFAULT false,
  p_note           text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid  uuid := public.current_member_id();
  v_m    public.members;
  v_prev public.member_fund_memberships;
  v_id   uuid;
  v_fund text := lower(btrim(coalesce(p_fund_code, '')));
BEGIN
  IF v_mid IS NULL THEN
    RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501';
  END IF;
  IF v_fund NOT IN ('chit', 'wallet', 'emergency', 'zythuna') THEN
    RAISE EXCEPTION 'Invalid fund code %', p_fund_code USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_m FROM public.members WHERE id = v_mid AND deleted_at IS NULL;
  IF NOT FOUND OR v_m.approval_status <> 'approved' OR v_m.status <> 'active' THEN
    RAISE EXCEPTION 'Your club membership must be approved and active before requesting fund participation' USING ERRCODE = '42501';
  END IF;

  IF v_fund = 'chit' AND NOT coalesce(p_terms_accepted, false) THEN
    RAISE EXCEPTION 'Please review and accept the Chit Fund terms (â‚¹500/month, due 24th IST, 0%% commission) before requesting participation' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_prev
    FROM public.member_fund_memberships
   WHERE member_id = v_mid AND fund_code = v_fund
   FOR UPDATE;

  IF FOUND AND v_prev.status IN ('approved', 'requested', 'exit_pending') THEN
    RETURN v_prev.id;
  END IF;
  IF FOUND AND v_prev.status = 'suspended' THEN
    RAISE EXCEPTION 'Your % participation is currently suspended; contact an administrator', v_fund USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.member_fund_memberships (
    member_id, fund_code, status, requested_at, requested_by, reason,
    terms_accepted, terms_version, notes
  ) VALUES (
    v_mid, v_fund, 'requested', now(), auth.uid(),
    coalesce(nullif(btrim(p_note), ''), 'Member requested participation'),
    coalesce(p_terms_accepted, false),
    CASE WHEN v_fund = 'chit' THEN 'chit-prd3-v1' ELSE NULL END,
    nullif(btrim(p_note), '')
  )
  ON CONFLICT (member_id, fund_code) DO UPDATE
    SET status = 'requested',
        requested_at = now(),
        requested_by = auth.uid(),
        reason = coalesce(nullif(btrim(p_note), ''), 'Member re-requested participation'),
        terms_accepted = coalesce(p_terms_accepted, member_fund_memberships.terms_accepted),
        updated_at = now()
  RETURNING id INTO v_id;

  INSERT INTO public.member_fund_membership_history (
    membership_id, member_id, fund_code, previous_status, new_status, reason, actor_id
  ) VALUES (
    v_id, v_mid, v_fund, coalesce(v_prev.status, 'not_enrolled'), 'requested',
    coalesce(nullif(btrim(p_note), ''), 'Member requested participation'), auth.uid()
  );

  PERFORM public.write_audit('member_fund.requested', 'member', v_mid,
    jsonb_build_object('fund', v_fund, 'status', coalesce(v_prev.status, 'not_enrolled')),
    jsonb_build_object('fund', v_fund, 'status', 'requested'));

  INSERT INTO public.notifications (profile_id, title, body, kind)
  SELECT p.id, 'Fund participation request',
         format('%s requested %s participation.', v_m.full_name, initcap(v_fund)), 'info'
    FROM public.profiles p
   WHERE p.role IN ('super_admin', 'admin') AND p.status = 'active';

  RETURN v_id;
END
$$;

-- Member self-service: request withdrawal/exit from a fund (cannot erase active obligations)
CREATE OR REPLACE FUNCTION public.member_request_fund_exit(
  p_fund_code text,
  p_reason    text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid  uuid := public.current_member_id();
  v_prev public.member_fund_memberships;
  v_fund text := lower(btrim(coalesce(p_fund_code, '')));
BEGIN
  IF v_mid IS NULL THEN RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501'; END IF;
  IF v_fund NOT IN ('chit', 'wallet', 'emergency', 'zythuna') THEN
    RAISE EXCEPTION 'Invalid fund code %', p_fund_code USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Please provide a reason for your exit request' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_prev
    FROM public.member_fund_memberships
   WHERE member_id = v_mid AND fund_code = v_fund
   FOR UPDATE;

  IF NOT FOUND OR v_prev.status <> 'approved' THEN
    RAISE EXCEPTION 'You do not have an active approved % membership to exit', v_fund USING ERRCODE = '23514';
  END IF;

  UPDATE public.member_fund_memberships
     SET status = 'exit_pending',
         reason = btrim(p_reason),
         updated_at = now()
   WHERE id = v_prev.id;

  INSERT INTO public.member_fund_membership_history (
    membership_id, member_id, fund_code, previous_status, new_status, reason, actor_id
  ) VALUES (
    v_prev.id, v_mid, v_fund, v_prev.status, 'exit_pending', btrim(p_reason), auth.uid()
  );

  PERFORM public.write_audit('member_fund.exit_requested', 'member', v_mid,
    jsonb_build_object('fund', v_fund, 'status', v_prev.status),
    jsonb_build_object('fund', v_fund, 'status', 'exit_pending', 'reason', btrim(p_reason)));
END
$$;

-- Admin: approve/reject/enable/suspend/end a member's fund participation
CREATE OR REPLACE FUNCTION public.member_set_fund_membership(
  p_member_id      uuid,
  p_fund_code      text,
  p_status         text,
  p_effective_date date DEFAULT current_date,
  p_reason         text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_m          public.members;
  v_prev       public.member_fund_memberships;
  v_id         uuid;
  v_fund       text := lower(btrim(coalesce(p_fund_code, '')));
  v_status     text := lower(btrim(coalesce(p_status, '')));
  v_eff        date := coalesce(p_effective_date, current_date);
  v_prev_stat  text;
BEGIN
  IF NOT (
    public.has_permission('members', 'approve')
    OR public.has_permission('members', 'edit')
    OR (v_fund = 'wallet' AND public.has_permission('wallets', 'approve'))
  ) THEN
    RAISE EXCEPTION 'Permission denied: fund membership management' USING ERRCODE = '42501';
  END IF;

  IF v_fund NOT IN ('chit', 'wallet', 'emergency', 'zythuna') THEN
    RAISE EXCEPTION 'Invalid fund code %', p_fund_code USING ERRCODE = '22023';
  END IF;
  IF v_status NOT IN ('approved', 'rejected', 'suspended', 'ended', 'not_enrolled') THEN
    RAISE EXCEPTION 'Invalid fund membership status %', p_status USING ERRCODE = '22023';
  END IF;
  IF v_status IN ('rejected', 'suspended', 'ended') AND length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'A reason (min 3 characters) is required for %', v_status USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_m FROM public.members WHERE id = p_member_id FOR UPDATE;
  IF NOT FOUND OR v_m.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Member not found or archived' USING ERRCODE = 'P0002';
  END IF;

  IF v_status = 'approved' AND (v_m.approval_status <> 'approved' OR v_m.status <> 'active') THEN
    RAISE EXCEPTION 'Approve and activate club membership for % before approving % participation', v_m.full_name, v_fund
      USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_prev
    FROM public.member_fund_memberships
   WHERE member_id = p_member_id AND fund_code = v_fund
   FOR UPDATE;

  v_prev_stat := coalesce(v_prev.status, 'not_enrolled');

  INSERT INTO public.member_fund_memberships (
    member_id, fund_code, status,
    requested_at, requested_by,
    approved_at, approved_by,
    effective_date, ended_at, reason
  ) VALUES (
    p_member_id, v_fund, v_status,
    CASE WHEN v_prev.id IS NULL THEN now() ELSE v_prev.requested_at END,
    CASE WHEN v_prev.id IS NULL THEN auth.uid() ELSE v_prev.requested_by END,
    CASE WHEN v_status = 'approved' THEN now() ELSE NULL END,
    CASE WHEN v_status = 'approved' THEN auth.uid() ELSE NULL END,
    v_eff,
    CASE WHEN v_status = 'ended' THEN now() ELSE NULL END,
    nullif(btrim(p_reason), '')
  )
  ON CONFLICT (member_id, fund_code) DO UPDATE
    SET status = excluded.status,
        approved_at = CASE WHEN excluded.status = 'approved' THEN now() ELSE member_fund_memberships.approved_at END,
        approved_by = CASE WHEN excluded.status = 'approved' THEN auth.uid() ELSE member_fund_memberships.approved_by END,
        effective_date = excluded.effective_date,
        ended_at = CASE WHEN excluded.status = 'ended' THEN now() ELSE NULL END,
        reason = coalesce(excluded.reason, member_fund_memberships.reason),
        updated_at = now()
  RETURNING id INTO v_id;

  -- Enabling Wallet creates at most one valid wallet bucket set; never posts money!
  IF v_fund = 'wallet' AND v_status = 'approved' THEN
    PERFORM public.ensure_member_wallet(p_member_id);
  END IF;

  IF v_prev_stat IS DISTINCT FROM v_status OR nullif(btrim(p_reason), '') IS NOT NULL THEN
    INSERT INTO public.member_fund_membership_history (
      membership_id, member_id, fund_code, previous_status, new_status, effective_date, reason, actor_id
    ) VALUES (
      v_id, p_member_id, v_fund, v_prev_stat, v_status, v_eff, nullif(btrim(p_reason), ''), auth.uid()
    );
  END IF;

  PERFORM public.write_audit('member_fund.status_changed', 'member', p_member_id,
    jsonb_build_object('fund', v_fund, 'status', v_prev_stat),
    jsonb_build_object('fund', v_fund, 'status', v_status, 'effective_date', v_eff, 'reason', nullif(btrim(p_reason), '')));

  INSERT INTO public.notifications (member_id, title, body, kind)
  VALUES (
    p_member_id,
    format('%s participation %s', initcap(v_fund), v_status),
    CASE
      WHEN v_status = 'approved' THEN format('Your %s participation/access is active effective %s.', v_fund, to_char(v_eff, 'DD Mon YYYY'))
      ELSE format('Your %s status is now %s.%s', v_fund, v_status, coalesce(' Reason: ' || nullif(btrim(p_reason), ''), ''))
    END,
    CASE WHEN v_status = 'approved' THEN 'success' WHEN v_status = 'rejected' THEN 'error' ELSE 'info' END
  );

  RETURN v_id;
END
$$;

-- Bulk Fund Membership Preflight & Execute
CREATE OR REPLACE FUNCTION public.bulk_fund_membership_preflight(
  p_member_ids     uuid[],
  p_fund_code      text,
  p_target_status  text,
  p_effective_date date DEFAULT current_date
)
RETURNS TABLE (
  id             uuid,
  label          text,
  current_status text,
  new_status     text,
  effective_date date,
  eligible       boolean,
  reason         text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid  uuid;
  v_m    public.members;
  v_cur  text;
  v_fund text := lower(btrim(coalesce(p_fund_code, '')));
  v_stat text := lower(btrim(coalesce(p_target_status, '')));
  v_eff  date := coalesce(p_effective_date, current_date);
BEGIN
  PERFORM public.assert_permission('members', 'view');
  IF coalesce(cardinality(p_member_ids), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Select between 1 and 100 members' USING ERRCODE = '22023';
  END IF;
  IF v_fund NOT IN ('chit', 'wallet', 'emergency', 'zythuna') THEN
    RAISE EXCEPTION 'Invalid fund code %', p_fund_code USING ERRCODE = '22023';
  END IF;
  IF v_stat NOT IN ('approved', 'rejected', 'suspended', 'ended') THEN
    RAISE EXCEPTION 'Invalid target status %', p_target_status USING ERRCODE = '22023';
  END IF;

  FOREACH v_mid IN ARRAY p_member_ids LOOP
    SELECT * INTO v_m FROM public.members m WHERE m.id = v_mid;
    IF NOT FOUND THEN
      id := v_mid; label := v_mid::text; current_status := 'unknown'; new_status := v_stat;
      effective_date := v_eff; eligible := false; reason := 'Unknown member ID';
      RETURN NEXT; CONTINUE;
    END IF;

    SELECT coalesce(mfm.status, 'not_enrolled') INTO v_cur
      FROM public.member_fund_memberships mfm
     WHERE mfm.member_id = v_mid AND mfm.fund_code = v_fund;
    v_cur := coalesce(v_cur, 'not_enrolled');

    id := v_m.id;
    label := v_m.full_name;
    current_status := v_cur;
    new_status := v_stat;
    effective_date := v_eff;
    eligible := true;
    reason := 'Eligible';

    IF v_m.deleted_at IS NOT NULL THEN
      eligible := false; reason := 'Member is archived';
    ELSIF v_stat = 'approved' AND (v_m.approval_status <> 'approved' OR v_m.status <> 'active') THEN
      eligible := false; reason := 'Club membership is ' || v_m.approval_status || ' (approve member first)';
    ELSIF v_cur = v_stat THEN
      eligible := false; reason := 'Already ' || v_stat;
    ELSIF v_stat = 'rejected' AND v_cur <> 'requested' THEN
      eligible := false; reason := 'Only requested memberships can be rejected';
    ELSIF v_stat = 'ended' AND v_fund = 'chit' AND EXISTS (
      SELECT 1 FROM public.chit_members cm
        JOIN public.chit_groups g ON g.id = cm.group_id
       WHERE cm.member_id = v_mid AND cm.status = 'active'
         AND g.deleted_at IS NULL AND g.status = 'active'
    ) THEN
      -- Note: ending general chit registry membership does NOT cancel active scheme obligations,
      -- or we can allow with note or block ending while active scheme is running.
      eligible := true; reason := 'Eligible (active scheme obligations remain frozen until tenure completes)';
    END IF;

    RETURN NEXT;
  END LOOP;
END
$$;

CREATE OR REPLACE FUNCTION public.bulk_fund_membership_execute(
  p_member_ids     uuid[],
  p_fund_code      text,
  p_target_status  text,
  p_effective_date date DEFAULT current_date,
  p_reason         text DEFAULT '',
  p_request_id     text DEFAULT ''
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_mid      uuid;
  v_name     text;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_fail     integer := 0;
  v_batch_id uuid;
  v_hash     text;
  v_fund     text := lower(btrim(coalesce(p_fund_code, '')));
  v_stat     text := lower(btrim(coalesce(p_target_status, '')));
  v_eff      date := coalesce(p_effective_date, current_date);
BEGIN
  IF NOT (public.has_permission('members', 'approve') OR public.has_permission('members', 'edit')) THEN
    RAISE EXCEPTION 'Permission denied: members / approve' USING ERRCODE = '42501';
  END IF;
  IF coalesce(cardinality(p_member_ids), 0) NOT BETWEEN 1 AND 100
     OR array_position(p_member_ids, NULL::uuid) IS NOT NULL
     OR (SELECT count(DISTINCT x) FROM unnest(p_member_ids) x) <> cardinality(p_member_ids) THEN
    RAISE EXCEPTION 'Provide 1-100 unique non-null member IDs' USING ERRCODE = '22023';
  END IF;
  IF v_fund NOT IN ('chit', 'wallet', 'emergency', 'zythuna') THEN
    RAISE EXCEPTION 'Invalid fund code %', p_fund_code USING ERRCODE = '22023';
  END IF;
  IF v_stat NOT IN ('approved', 'rejected', 'suspended', 'ended') THEN
    RAISE EXCEPTION 'Invalid target status %', p_target_status USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 OR coalesce(btrim(p_request_id), '') = '' THEN
    RAISE EXCEPTION 'Reason (min 3 chars) and requestId are required' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_member_ids::text || v_fund || v_stat || v_eff::text);
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid()
     AND module = 'member_funds'
     AND operation = v_fund || ':' || v_stat
     AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN
      RAISE EXCEPTION 'Idempotency conflict: requestId reused with different payload' USING ERRCODE = '23505';
    END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_mid IN ARRAY (SELECT array_agg(x ORDER BY x) FROM unnest(p_member_ids) x) LOOP
    BEGIN
      SELECT full_name INTO v_name FROM public.members WHERE id = v_mid;
      PERFORM public.member_set_fund_membership(v_mid, v_fund, v_stat, v_eff, btrim(p_reason));
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object(
        'id', v_mid, 'label', coalesce(v_name, v_mid::text),
        'status', 'succeeded', 'message', format('%s -> %s', v_fund, v_stat)
      );
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object(
        'id', v_mid, 'label', coalesce(v_name, v_mid::text),
        'status', 'failed', 'message', SQLERRM
      );
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (
    request_id, module, operation, actor_id, payload_hash, reason,
    total_count, succeeded_count, failed_count, results
  ) VALUES (
    p_request_id, 'member_funds', v_fund || ':' || v_stat, auth.uid(), v_hash,
    btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results
  )
  RETURNING id INTO v_batch_id;

  PERFORM public.write_audit('members.bulk_fund_membership', 'bulk_operation_batch', v_batch_id, NULL,
    jsonb_build_object('fund', v_fund, 'status', v_stat, 'effective_date', v_eff, 'succeeded', v_ok, 'failed', v_fail));

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- Upgrade member_list (drop prior 5-arg overload cleanly, replace with 7-arg with defaults)
DROP FUNCTION IF EXISTS public.member_list(text, text, integer, integer, boolean);
CREATE OR REPLACE FUNCTION public.member_list(
  p_search           text DEFAULT NULL,
  p_status           text DEFAULT NULL,
  p_limit            integer DEFAULT 25,
  p_offset           integer DEFAULT 0,
  p_include_archived boolean DEFAULT false,
  p_fund_code        text DEFAULT NULL,
  p_fund_status      text DEFAULT NULL
)
RETURNS TABLE (
  id                 uuid,
  user_id            uuid,
  member_number      text,
  full_name          text,
  email              text,
  phone              text,
  status             text,
  kyc_status         text,
  joined_at          timestamptz,
  last_sign_in_at    timestamptz,
  notes              text,
  rejection_reason   text,
  deleted_at         timestamptz,
  updated_at         timestamptz,
  chit_status        text,
  wallet_status      text,
  emergency_status   text,
  zythuna_status     text,
  active_chit_scheme text,
  total_count        bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_q           text := nullif(btrim(coalesce(p_search, '')), '');
  v_fund        text := nullif(lower(btrim(coalesce(p_fund_code, ''))), '');
  v_fund_status text := nullif(lower(btrim(coalesce(p_fund_status, ''))), '');
BEGIN
  PERFORM public.assert_permission('members', 'view');

  RETURN QUERY
  WITH fund_pivot AS (
    SELECT m.id AS member_id,
           coalesce(max(CASE WHEN mfm.fund_code = 'chit'      THEN mfm.status END), 'not_enrolled') AS chit_status,
           coalesce(max(CASE WHEN mfm.fund_code = 'wallet'    THEN mfm.status END), 'not_enrolled') AS wallet_status,
           coalesce(max(CASE WHEN mfm.fund_code = 'emergency' THEN mfm.status END), 'not_enrolled') AS emergency_status,
           coalesce(max(CASE WHEN mfm.fund_code = 'zythuna'   THEN mfm.status END), 'not_enrolled') AS zythuna_status
      FROM public.members m
      LEFT JOIN public.member_fund_memberships mfm ON mfm.member_id = m.id
     GROUP BY m.id
  )
  SELECT m.id,
         p.id AS user_id,
         m.member_number,
         m.full_name,
         m.email,
         m.phone,
         CASE
           WHEN m.deleted_at IS NOT NULL THEN 'archived'
           WHEN m.status = 'inactive' THEN 'inactive'
           ELSE m.approval_status
         END AS status,
         m.kyc_status,
         m.joined_at,
         u.last_sign_in_at,
         m.notes,
         m.rejection_reason,
         m.deleted_at,
         m.updated_at,
         fp.chit_status,
         fp.wallet_status,
         fp.emergency_status,
         fp.zythuna_status,
         (
           SELECT g.name
             FROM public.chit_members cm
             JOIN public.chit_groups g ON g.id = cm.group_id
            WHERE cm.member_id = m.id AND cm.status = 'active'
              AND g.deleted_at IS NULL AND g.status = 'active'
            ORDER BY g.created_at DESC
            LIMIT 1
         ) AS active_chit_scheme,
         count(*) OVER () AS total_count
    FROM public.members m
    JOIN fund_pivot fp ON fp.member_id = m.id
    LEFT JOIN public.profiles p ON p.member_id = m.id
    LEFT JOIN auth.users u ON u.id = p.id
   WHERE ((p_include_archived AND m.deleted_at IS NOT NULL) OR (NOT p_include_archived AND m.deleted_at IS NULL) OR p_status = 'archived')
     AND (
       p_status IS NULL OR p_status = ''
       OR (p_status = 'archived' AND m.deleted_at IS NOT NULL)
       OR (p_status = 'inactive' AND m.deleted_at IS NULL AND m.status = 'inactive')
       OR (p_status NOT IN ('archived', 'inactive') AND m.deleted_at IS NULL AND m.approval_status = p_status)
     )
     AND (
       v_fund IS NULL
       OR (
         CASE v_fund
           WHEN 'chit'      THEN (v_fund_status IS NULL AND fp.chit_status <> 'not_enrolled') OR fp.chit_status = v_fund_status
           WHEN 'wallet'    THEN (v_fund_status IS NULL AND fp.wallet_status <> 'not_enrolled') OR fp.wallet_status = v_fund_status
           WHEN 'emergency' THEN (v_fund_status IS NULL AND fp.emergency_status <> 'not_enrolled') OR fp.emergency_status = v_fund_status
           WHEN 'zythuna'   THEN (v_fund_status IS NULL AND fp.zythuna_status <> 'not_enrolled') OR fp.zythuna_status = v_fund_status
           ELSE true
         END
       )
     )
     AND (
       v_fund IS NOT NULL OR v_fund_status IS NULL
       OR fp.chit_status = v_fund_status
       OR fp.wallet_status = v_fund_status
       OR fp.emergency_status = v_fund_status
       OR fp.zythuna_status = v_fund_status
     )
     AND (
       v_q IS NULL
       OR m.full_name ILIKE '%' || v_q || '%'
       OR coalesce(m.email, '') ILIKE '%' || v_q || '%'
       OR coalesce(m.phone, '') ILIKE '%' || v_q || '%'
       OR coalesce(m.member_number, '') ILIKE '%' || v_q || '%'
     )
   ORDER BY (m.approval_status = 'pending' AND m.deleted_at IS NULL) DESC, m.joined_at DESC
   LIMIT greatest(1, least(coalesce(p_limit, 25), 100))
   OFFSET greatest(coalesce(p_offset, 0), 0);
END
$$;

-- Upgrade member_detail_bundle for 8-tab Member Detail panel
CREATE OR REPLACE FUNCTION public.member_detail_bundle(p_member_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_wallet jsonb;
BEGIN
  IF p_member_id IS DISTINCT FROM public.current_member_id() THEN
    PERFORM public.assert_permission('members', 'view');
  END IF;

  SELECT to_jsonb(w.*) INTO v_wallet FROM public.wallet_accounts w WHERE w.member_id = p_member_id;

  RETURN jsonb_build_object(
    'wallet', coalesce(v_wallet, jsonb_build_object(
      'available_paise', 0, 'pending_paise', 0, 'locked_paise', 0,
      'withdrawn_paise', 0, 'wallet_status', 'active'
    )),
    'wallet_account_exists', EXISTS (SELECT 1 FROM public.accounts a WHERE a.owner_member_id = p_member_id),
    'fund_memberships', coalesce((
      SELECT jsonb_object_agg(f.fund_code, jsonb_build_object(
        'fund_code', f.fund_code,
        'status', coalesce(mfm.status, 'not_enrolled'),
        'requested_at', mfm.requested_at,
        'approved_at', mfm.approved_at,
        'effective_date', mfm.effective_date,
        'ended_at', mfm.ended_at,
        'reason', mfm.reason,
        'terms_accepted', coalesce(mfm.terms_accepted, false),
        'updated_at', mfm.updated_at
      ))
      FROM (VALUES ('chit'), ('wallet'), ('emergency'), ('zythuna')) AS f(fund_code)
      LEFT JOIN public.member_fund_memberships mfm
        ON mfm.member_id = p_member_id AND mfm.fund_code = f.fund_code
    ), '{}'::jsonb),
    'membership_history', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', h.id, 'fund_code', h.fund_code,
        'previous_status', h.previous_status, 'new_status', h.new_status,
        'effective_date', h.effective_date, 'reason', h.reason,
        'actor_name', coalesce(pr.full_name, 'System'),
        'created_at', h.created_at
      ) ORDER BY h.created_at DESC)
      FROM public.member_fund_membership_history h
      LEFT JOIN public.profiles pr ON pr.id = h.actor_id
      WHERE h.member_id = p_member_id
    ), '[]'::jsonb),
    'chit_groups', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'group_id', g.id, 'group_name', g.name, 'group_status', g.status,
        'ticket_no', cm.ticket_no, 'is_prized', cm.is_prized,
        'prize_cycle_no', cm.prize_cycle_no, 'status', cm.status,
        'monthly_installment_paise', g.monthly_installment_paise,
        'total_cycles', g.total_cycles, 'due_day', g.due_day,
        'total_paid_paise', coalesce((
          SELECT sum(ci.paid_paise) FROM public.chit_installments ci
           WHERE ci.group_id = g.id AND ci.member_id = p_member_id
        ), 0),
        'total_outstanding_paise', coalesce((
          SELECT sum(greatest((ci.amount_paise + ci.late_fee_paise) - ci.paid_paise, 0))
            FROM public.chit_installments ci
           WHERE ci.group_id = g.id AND ci.member_id = p_member_id AND ci.status <> 'waived'
        ), 0),
        'pending_approval_paise', coalesce((
          SELECT sum(tm.amount_paise)
            FROM public.transaction_meta tm
           WHERE tm.member_id = p_member_id AND tm.chit_group_id = g.id
             AND tm.module = 'chit' AND tm.direction IN ('in', 'internal') AND tm.status = 'pending'
        ), 0)
      ) ORDER BY g.created_at DESC)
      FROM public.chit_members cm
      JOIN public.chit_groups g ON g.id = cm.group_id AND g.deleted_at IS NULL
      WHERE cm.member_id = p_member_id
    ), '[]'::jsonb),
    'chit_installments', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', i.id, 'group_id', i.group_id, 'group_name', g.name,
        'cycle_id', i.cycle_id, 'cycle_no', c.cycle_no,
        'due_date', i.due_date, 'amount_paise', i.amount_paise,
        'late_fee_paise', i.late_fee_paise, 'paid_paise', i.paid_paise,
        'remaining_paise', greatest((i.amount_paise + i.late_fee_paise) - i.paid_paise, 0),
        'status', i.status, 'paid_at', i.paid_at,
        'pending_paise', coalesce((
          SELECT sum(tm.amount_paise) FROM public.transaction_meta tm
           WHERE tm.linked_type = 'chit_installment' AND tm.linked_id = i.id AND tm.status = 'pending'
        ), 0)
      ) ORDER BY c.cycle_no DESC, g.name)
      FROM public.chit_installments i
      JOIN public.chit_cycles c ON c.id = i.cycle_id
      JOIN public.chit_groups g ON g.id = i.group_id AND g.deleted_at IS NULL
      WHERE i.member_id = p_member_id
    ), '[]'::jsonb),
    'chit_payouts', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', cp.id, 'group_name', g.name, 'cycle_no', c.cycle_no,
        'kind', cp.kind, 'amount_paise', cp.amount_paise,
        'tx_status', tm.status, 'reference', lt.reference, 'created_at', cp.created_at
      ) ORDER BY cp.created_at DESC)
      FROM public.chit_payouts cp
      JOIN public.chit_cycles c ON c.id = cp.cycle_id
      JOIN public.chit_groups g ON g.id = c.group_id
      LEFT JOIN public.transaction_meta tm ON tm.transaction_id = cp.transaction_id
      LEFT JOIN public.ledger_transactions lt ON lt.id = cp.transaction_id
      WHERE cp.member_id = p_member_id
    ), '[]'::jsonb),
    'emergency_contributed_paise', coalesce((
      SELECT sum(tm.amount_paise)
        FROM public.transaction_meta tm
        JOIN public.transaction_categories c ON c.id = tm.category_id
       WHERE tm.member_id = p_member_id AND tm.status = 'completed'
         AND c.code = 'EMERGENCY_CONTRIBUTION'
    ), 0),
    'emergency_requests', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'reference', r.reference, 'reason_code', r.reason_code,
        'amount_requested_paise', r.amount_requested_paise,
        'amount_approved_paise', r.amount_approved_paise,
        'stage', r.stage, 'created_at', r.created_at
      ) ORDER BY r.created_at DESC)
      FROM public.emergency_requests r WHERE r.member_id = p_member_id
    ), '[]'::jsonb),
    'emergency_loans', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', l.id, 'principal_paise', l.principal_paise, 'outstanding_paise', l.outstanding_paise,
        'status', l.status, 'due_date', l.due_date
      ) ORDER BY l.created_at DESC)
      FROM public.emergency_loans l WHERE l.member_id = p_member_id
    ), '[]'::jsonb),
    'zythuna_total_paise', coalesce((
      SELECT sum(amount_paise) FROM public.zf_contributions WHERE member_id = p_member_id AND status = 'verified'
    ), 0),
    'zythuna_contributions', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', zc.id, 'cycle_month', zc.cycle_month, 'amount_paise', zc.amount_paise,
        'status', zc.status, 'created_at', zc.created_at
      ) ORDER BY zc.cycle_month DESC)
      FROM public.zf_contributions zc WHERE zc.member_id = p_member_id
    ), '[]'::jsonb),
    'transactions', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'transaction_id', tm.transaction_id, 'reference', lt.reference, 'category', c.name,
        'module', tm.module, 'direction', tm.direction, 'amount_paise', tm.amount_paise,
        'status', tm.status, 'created_at', tm.created_at
      ) ORDER BY tm.created_at DESC)
      FROM (
        SELECT * FROM public.transaction_meta WHERE member_id = p_member_id ORDER BY created_at DESC LIMIT 30
      ) tm
      JOIN public.ledger_transactions lt ON lt.id = tm.transaction_id
      JOIN public.transaction_categories c ON c.id = tm.category_id
    ), '[]'::jsonb),
    'bank_accounts', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', b.id, 'bank_name', b.bank_name, 'account_last4', b.account_last4,
        'ifsc', b.ifsc, 'is_primary', b.is_primary, 'verified', b.verified
      ) ORDER BY b.is_primary DESC, b.created_at DESC)
      FROM public.member_bank_accounts b WHERE b.member_id = p_member_id AND b.deleted_at IS NULL
    ), '[]'::jsonb),
    'activity', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', a.id, 'action', a.action, 'created_at', a.created_at, 'after', a.after
      ) ORDER BY a.created_at DESC)
      FROM (
        SELECT * FROM public.audit_logs WHERE entity_id = p_member_id ORDER BY created_at DESC LIMIT 25
      ) a
    ), '[]'::jsonb)
  );
END
$$;

-- =============================================================================
-- 5. MONEY ENGINE: DEF-10 FIX, ATTRIBUTION & PARTIAL CHIT COLLECTION
-- =============================================================================

CREATE OR REPLACE FUNCTION public.record_money_event(
  p_category_code   text,
  p_member_id       uuid,
  p_amount_paise    bigint,
  p_method          text DEFAULT 'upi',
  p_external_ref    text DEFAULT NULL,
  p_note            text DEFAULT NULL,
  p_idempotency_key uuid DEFAULT NULL,
  p_linked_type     text DEFAULT NULL,
  p_linked_id       uuid DEFAULT NULL,
  p_occurred_at     timestamptz DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cat        public.transaction_categories;
  v_route      public.category_routing;
  v_txn        uuid;
  v_existing   uuid;
  v_status     text;
  v_reference  text;
  v_required   integer;
  v_chit_gid   uuid;
  v_chit_cid   uuid;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('zytuna-finance-categories', 0));

  SELECT * INTO v_cat FROM public.transaction_categories WHERE code = p_category_code;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Unknown category %', p_category_code USING ERRCODE = '22023';
  END IF;
  IF NOT v_cat.is_active THEN
    RAISE EXCEPTION 'Category % is inactive', p_category_code USING ERRCODE = '22023';
  END IF;

  PERFORM public.assert_permission(v_cat.module, 'create');

  IF p_amount_paise IS NULL OR p_amount_paise <= 0 THEN
    RAISE EXCEPTION 'Amount must be greater than zero' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_route FROM public.category_routing WHERE category_id = v_cat.id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No routing configured for %', v_cat.code USING ERRCODE = '22023';
  END IF;

  IF (coalesce(v_route.intake_debit_kind, '') LIKE 'member_%'
      OR coalesce(v_route.intake_credit_kind, '') LIKE 'member_%'
      OR coalesce(v_route.final_debit_kind, '') LIKE 'member_%'
      OR coalesce(v_route.final_credit_kind, '') LIKE 'member_%')
     AND p_member_id IS NULL THEN
    RAISE EXCEPTION 'A member must be selected for category %', v_cat.name USING ERRCODE = '22023';
  END IF;

  IF p_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.members
       WHERE id = p_member_id AND status = 'active' AND deleted_at IS NULL
    ) THEN
      RAISE EXCEPTION 'Member is not active' USING ERRCODE = '22023';
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.wallet_status ws
       WHERE ws.member_id = p_member_id AND ws.status = 'frozen'
    ) THEN
      RAISE EXCEPTION 'Wallet is frozen for this member' USING ERRCODE = '22023';
    END IF;
  END IF;

  IF p_method IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.payment_methods WHERE code = p_method AND is_active
  ) THEN
    RAISE EXCEPTION 'Unknown or inactive payment method %', p_method USING ERRCODE = '22023';
  END IF;

  IF p_idempotency_key IS NOT NULL THEN
    SELECT transaction_id INTO v_existing
      FROM public.transaction_meta WHERE idempotency_key = p_idempotency_key;
    IF v_existing IS NOT NULL THEN
      RETURN v_existing;
    END IF;
  END IF;

  IF p_external_ref IS NOT NULL AND btrim(p_external_ref) <> ''
     AND coalesce(public.setting('duplicate_utr', 'block'), 'block') = 'block' THEN
    IF EXISTS (
      SELECT 1 FROM public.transaction_meta
       WHERE external_ref = btrim(p_external_ref) AND method = p_method
    ) THEN
      RAISE EXCEPTION 'Duplicate reference % for %', p_external_ref, p_method USING ERRCODE = '23505';
    END IF;
  END IF;

  IF v_cat.code IN ('ADJUSTMENT', 'REVERSAL') THEN
    RAISE EXCEPTION 'Use adjust_wallet_balance() / void_transaction() for %', v_cat.code;
  END IF;

  IF p_linked_type = 'chit_installment' AND p_linked_id IS NOT NULL THEN
    SELECT ci.group_id, ci.cycle_id INTO v_chit_gid, v_chit_cid
      FROM public.chit_installments ci WHERE ci.id = p_linked_id;
  ELSIF p_linked_type = 'chit_cycle' AND p_linked_id IS NOT NULL THEN
    SELECT cc.group_id, cc.id INTO v_chit_gid, v_chit_cid
      FROM public.chit_cycles cc WHERE cc.id = p_linked_id;
  END IF;

  v_status := CASE WHEN v_route.auto_post THEN 'completed' ELSE 'pending' END;
  v_reference := public.next_reference('ZF');

  INSERT INTO public.ledger_transactions (reference, occurred_at, description, created_by)
  VALUES (v_reference, coalesce(p_occurred_at, now()), coalesce(nullif(btrim(p_note), ''), v_cat.name), auth.uid())
  RETURNING id INTO v_txn;

  INSERT INTO public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction, method,
    external_ref, status, note, linked_type, linked_id, chit_group_id, chit_cycle_id,
    idempotency_key, requested_by
  ) VALUES (
    v_txn, v_cat.id, v_cat.module, p_member_id, p_amount_paise, v_cat.direction, p_method,
    nullif(btrim(p_external_ref), ''), v_status, nullif(btrim(p_note), ''),
    p_linked_type, p_linked_id, v_chit_gid, v_chit_cid, p_idempotency_key, auth.uid()
  );

  PERFORM public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'intake');

  IF v_route.auto_post THEN
    PERFORM public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'final');
    PERFORM public.assert_balanced(v_txn);
  END IF;

  IF NOT v_route.auto_post AND NOT v_cat.requires_approval THEN
    UPDATE public.transaction_meta SET status = 'completed', decided_at = now(), decided_by = auth.uid()
     WHERE transaction_id = v_txn;
    v_status := 'completed';
    PERFORM public.post_routed_legs(v_txn, v_route, p_member_id, p_amount_paise, 'final');
    PERFORM public.assert_balanced(v_txn);
  END IF;

  v_required := public.required_approvals_for(p_amount_paise);

  IF v_status = 'pending' THEN
    IF v_cat.code = 'WALLET_WITHDRAWAL' THEN
      INSERT INTO public.withdrawal_requests (transaction_id, member_id, amount_paise, requested_by)
      VALUES (v_txn, p_member_id, p_amount_paise, auth.uid())
      ON CONFLICT (transaction_id) DO NOTHING;
    ELSE
      INSERT INTO public.payment_requests (
        transaction_id, category_id, member_id, amount_paise, method, external_ref,
        note, domain_type, domain_id, requested_by
      ) VALUES (
        v_txn, v_cat.id, p_member_id, p_amount_paise, p_method, nullif(btrim(p_external_ref), ''),
        nullif(btrim(p_note), ''), p_linked_type, p_linked_id, auth.uid()
      )
      ON CONFLICT (transaction_id) DO NOTHING;
    END IF;

    INSERT INTO public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
    VALUES ('transaction', v_txn, 'pending', auth.uid(), v_required)
    ON CONFLICT DO NOTHING;
  END IF;

  PERFORM public.write_audit('transaction.recorded', 'transaction', v_txn, NULL,
    jsonb_build_object('category', v_cat.code, 'amount_paise', p_amount_paise, 'status', v_status, 'chit_group_id', v_chit_gid));

  RETURN v_txn;
END
$$;

CREATE OR REPLACE FUNCTION public.apply_domain_approval(p_transaction_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta  public.transaction_meta;
  v_code  text;
  v_cid   uuid;
  v_gid   uuid;
  v_inst  public.chit_installments;
  v_new_paid bigint;
BEGIN
  SELECT tm.* INTO v_meta FROM public.transaction_meta tm WHERE tm.transaction_id = p_transaction_id;
  SELECT c.code INTO v_code
    FROM public.transaction_meta tm
    JOIN public.transaction_categories c ON c.id = tm.category_id
   WHERE tm.transaction_id = p_transaction_id;

  CASE v_code
    WHEN 'CHIT_INSTALLMENT', 'CHIT_INSTALLMENT_WALLET' THEN
      SELECT * INTO v_inst FROM public.chit_installments WHERE id = v_meta.linked_id FOR UPDATE;
      IF FOUND THEN
        v_new_paid := v_inst.paid_paise + v_meta.amount_paise;
        UPDATE public.chit_installments
           SET paid_paise = v_new_paid,
               status = CASE
                 WHEN v_new_paid >= (v_inst.amount_paise + v_inst.late_fee_paise) THEN 'paid'
                 WHEN v_new_paid > 0 THEN 'partial'
                 ELSE status
               END,
               paid_at = CASE
                 WHEN v_new_paid >= (v_inst.amount_paise + v_inst.late_fee_paise) THEN now()
                 ELSE paid_at
               END,
               transaction_id = p_transaction_id,
               updated_at = now()
         WHERE id = v_inst.id;

        IF v_new_paid >= (v_inst.amount_paise + v_inst.late_fee_paise) THEN
          UPDATE public.chit_defaults
             SET status = 'resolved'
           WHERE installment_id = v_inst.id AND status = 'open';
        END IF;
      END IF;

    WHEN 'EMERGENCY_DISBURSEMENT' THEN
      UPDATE public.emergency_requests
         SET stage = 'repaying', transaction_id = p_transaction_id
       WHERE id = v_meta.linked_id;
      INSERT INTO public.emergency_loans (request_id, member_id, principal_paise, outstanding_paise,
                                          interest_bp, term_months, due_date)
      SELECT r.id, r.member_id, coalesce(r.amount_approved_paise, r.amount_requested_paise),
             coalesce(r.amount_approved_paise, r.amount_requested_paise),
             r.interest_bp, coalesce(r.term_months, 12),
             (current_date + (coalesce(r.term_months, 12) || ' months')::interval)::date
        FROM public.emergency_requests r
       WHERE r.id = v_meta.linked_id
      ON CONFLICT (request_id) DO NOTHING;

    WHEN 'EMERGENCY_REPAYMENT' THEN
      UPDATE public.emergency_loans l
         SET outstanding_paise = greatest(l.outstanding_paise - v_meta.amount_paise, 0),
             status = CASE WHEN l.outstanding_paise - v_meta.amount_paise <= 0 THEN 'repaid' ELSE 'active' END
       WHERE l.id = v_meta.linked_id;
      INSERT INTO public.emergency_repayments (loan_id, transaction_id, amount_paise, principal_paise)
      VALUES (v_meta.linked_id, p_transaction_id, v_meta.amount_paise, v_meta.amount_paise);

    WHEN 'WALLET_WITHDRAWAL' THEN
      UPDATE public.withdrawal_requests
         SET status = 'paid', decided_by = auth.uid(), decided_at = now()
       WHERE transaction_id = p_transaction_id;

    WHEN 'ZYTHUNA_CONTRIBUTION' THEN
      UPDATE public.zf_contributions SET status = 'verified' WHERE transaction_id = p_transaction_id;

    WHEN 'EXPENSE_PAYMENT', 'EXPENSE_REIMBURSEMENT' THEN
      UPDATE public.expenses SET status = 'paid', transaction_id = p_transaction_id WHERE id = v_meta.linked_id;

    WHEN 'CHIT_PRIZE_PAYOUT', 'CHIT_DIVIDEND' THEN
      UPDATE public.chit_payouts
         SET transaction_id = p_transaction_id
       WHERE cycle_id = v_meta.linked_id
         AND member_id = v_meta.member_id
         AND kind = CASE WHEN v_code = 'CHIT_DIVIDEND' THEN 'dividend' ELSE 'prize' END;

      v_cid := v_meta.linked_id;
      IF v_cid IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.chit_payouts cp
          LEFT JOIN public.transaction_meta ptm ON ptm.transaction_id = cp.transaction_id
         WHERE cp.cycle_id = v_cid AND (cp.transaction_id IS NULL OR ptm.status <> 'completed')
      ) THEN
        UPDATE public.chit_cycles SET status = 'settled', settled_at = now() WHERE id = v_cid AND status = 'closed';
        SELECT group_id INTO v_gid FROM public.chit_cycles WHERE id = v_cid;
        UPDATE public.chit_groups g
           SET status = 'completed'
         WHERE g.id = v_gid
           AND NOT EXISTS (SELECT 1 FROM public.chit_cycles c WHERE c.group_id = g.id AND c.status <> 'settled');
      END IF;
    ELSE
      NULL;
  END CASE;
END
$$;

CREATE OR REPLACE FUNCTION public.approve_money_event(
  p_transaction_id uuid,
  p_note           text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta       public.transaction_meta;
  v_cat        public.transaction_categories;
  v_route      public.category_routing;
  v_approval   public.approvals;
  v_required   integer;
  v_count      integer;
  v_final_legs integer;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('zytuna-finance-categories', 0));

  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Transaction % not found', p_transaction_id USING ERRCODE = 'P0002';
  END IF;
  IF v_meta.status <> 'pending' THEN
    RAISE EXCEPTION 'Transaction % is %, not pending', p_transaction_id, v_meta.status USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = v_meta.category_id;
  PERFORM public.assert_permission(v_cat.module, 'approve');

  IF v_meta.member_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.wallet_status WHERE member_id = v_meta.member_id AND status = 'frozen'
  ) THEN
    RAISE EXCEPTION 'Wallet is frozen for this member' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO v_approval
    FROM public.approvals
   WHERE entity_type = 'transaction' AND entity_id = p_transaction_id
   ORDER BY created_at
   LIMIT 1
   FOR UPDATE;

  IF v_approval.id IS NULL THEN
    INSERT INTO public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
    VALUES ('transaction', p_transaction_id, 'pending', v_meta.requested_by,
            public.required_approvals_for(v_meta.amount_paise))
    RETURNING * INTO v_approval;
  END IF;

  IF v_approval.required_approvals > 1 THEN
    IF EXISTS (
      SELECT 1 FROM public.approval_steps
       WHERE approval_id = v_approval.id AND approver_id = auth.uid()
    ) THEN
      RAISE EXCEPTION 'A distinct second approver is required for this amount' USING ERRCODE = '42501';
    END IF;
  END IF;

  INSERT INTO public.approval_steps (approval_id, approver_id, decision, note)
  VALUES (v_approval.id, auth.uid(), 'approved', p_note)
  ON CONFLICT (approval_id, approver_id) DO NOTHING;

  v_required := v_approval.required_approvals;
  SELECT count(*) INTO v_count
    FROM public.approval_steps
   WHERE approval_id = v_approval.id AND decision = 'approved';

  IF v_count < v_required THEN
    PERFORM public.write_audit('transaction.approval_cast', 'transaction', p_transaction_id, NULL,
      jsonb_build_object('approvals', v_count, 'required', v_required));
    RETURN 'awaiting_second_approver';
  END IF;

  SELECT count(*) INTO v_final_legs
    FROM public.ledger_entries
   WHERE transaction_id = p_transaction_id
     AND memo = 'final';

  SELECT * INTO v_route FROM public.category_routing WHERE category_id = v_cat.id;

  IF v_final_legs = 0 AND v_route.final_debit_kind IS NOT NULL THEN
    PERFORM public.post_routed_legs(p_transaction_id, v_route, v_meta.member_id, v_meta.amount_paise, 'final');
    PERFORM public.assert_balanced(p_transaction_id);
  END IF;

  UPDATE public.transaction_meta
     SET status = 'completed', decided_by = auth.uid(), decided_at = now()
   WHERE transaction_id = p_transaction_id;

  UPDATE public.approvals SET status = 'approved' WHERE id = v_approval.id;

  PERFORM public.apply_domain_approval(p_transaction_id);

  PERFORM public.write_audit('transaction.approved', 'transaction', p_transaction_id,
    jsonb_build_object('status', 'pending'), jsonb_build_object('status', 'completed'));

  INSERT INTO public.notifications (member_id, title, body, kind)
  SELECT v_meta.member_id, 'Payment completed',
         c.name || ' Â· ' || (v_meta.amount_paise / 100)::text || ' INR', 'success'
    FROM public.transaction_categories c
   WHERE c.id = v_meta.category_id AND v_meta.member_id IS NOT NULL;

  RETURN 'completed';
END
$$;

-- Reverse/reject a money event: attributes reversal to chit_group/cycle and restores installment balance on void
CREATE OR REPLACE FUNCTION public.reverse_transaction(
  p_transaction_id uuid,
  p_reason         text,
  p_new_status     text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta      public.transaction_meta;
  v_reversal  uuid;
  v_reference text;
  v_cat       uuid;
  v_entry     record;
  v_inst      public.chit_installments;
  v_new_paid  bigint;
BEGIN
  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction % not found', p_transaction_id USING ERRCODE = 'P0002'; END IF;
  IF v_meta.status IN ('reversed', 'rejected') THEN
    RAISE EXCEPTION 'Transaction % is already %', p_transaction_id, v_meta.status USING ERRCODE = '23514';
  END IF;
  IF p_reason IS NULL OR length(btrim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'A reason is required' USING ERRCODE = '22023';
  END IF;

  IF p_new_status = 'reversed' THEN
    PERFORM public.assert_permission(v_meta.module, 'reverse');
    IF coalesce(public.setting('void_window_days', '0')::integer, 0) > 0
       AND v_meta.created_at < now() - (coalesce(public.setting('void_window_days', '0')::integer, 0) || ' days')::interval THEN
      RAISE EXCEPTION 'The voiding window has closed for this transaction' USING ERRCODE = '23514';
    END IF;
  END IF;

  v_reference := public.next_reference('ZF-RV');

  INSERT INTO public.ledger_transactions (reference, occurred_at, description, reversal_of, created_by)
  VALUES (v_reference, now(), 'Reversal: ' || p_reason, p_transaction_id, auth.uid())
  RETURNING id INTO v_reversal;

  FOR v_entry IN
    SELECT account_id, debit_paise, credit_paise
      FROM public.ledger_entries
     WHERE transaction_id = p_transaction_id
  LOOP
    PERFORM public.post_leg(
      v_reversal,
      v_entry.account_id,
      CASE WHEN v_entry.debit_paise > 0 THEN v_entry.debit_paise ELSE v_entry.credit_paise END,
      CASE WHEN v_entry.debit_paise > 0 THEN 'credit' ELSE 'debit' END,
      'reversal'
    );
  END LOOP;

  PERFORM public.assert_balanced(v_reversal);

  SELECT id INTO v_cat FROM public.transaction_categories WHERE code = 'REVERSAL';

  INSERT INTO public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction,
    method, status, note, linked_type, linked_id, chit_group_id, chit_cycle_id,
    requested_by, decided_by, decided_at
  ) VALUES (
    v_reversal, v_cat, v_meta.module, v_meta.member_id, v_meta.amount_paise, 'internal',
    v_meta.method, 'completed', p_reason, 'transaction', p_transaction_id,
    v_meta.chit_group_id, v_meta.chit_cycle_id,
    auth.uid(), auth.uid(), now()
  );

  UPDATE public.transaction_meta
     SET status = p_new_status,
         decided_by = auth.uid(),
         decided_at = now(),
         rejection_reason = CASE WHEN p_new_status = 'rejected' THEN p_reason ELSE rejection_reason END
   WHERE transaction_id = p_transaction_id;

  UPDATE public.approvals
     SET status = CASE WHEN p_new_status = 'rejected' THEN 'rejected' ELSE 'cancelled' END,
         reason = p_reason
   WHERE entity_type = 'transaction' AND entity_id = p_transaction_id;

  IF p_new_status = 'reversed' AND v_meta.linked_type = 'chit_installment' AND v_meta.linked_id IS NOT NULL THEN
    SELECT * INTO v_inst FROM public.chit_installments WHERE id = v_meta.linked_id FOR UPDATE;
    IF FOUND THEN
      v_new_paid := greatest(v_inst.paid_paise - v_meta.amount_paise, 0);
      UPDATE public.chit_installments
         SET paid_paise = v_new_paid,
             status = CASE
               WHEN v_new_paid >= (v_inst.amount_paise + v_inst.late_fee_paise) THEN 'paid'
               WHEN v_new_paid > 0 THEN 'partial'
               WHEN v_inst.due_date < current_date THEN 'overdue'
               ELSE 'pending'
             END,
             paid_at = CASE WHEN v_new_paid >= (v_inst.amount_paise + v_inst.late_fee_paise) THEN v_inst.paid_at ELSE NULL END,
             updated_at = now()
       WHERE id = v_inst.id;
    END IF;
  END IF;

  PERFORM public.write_audit('transaction.' || p_new_status, 'transaction', p_transaction_id,
    jsonb_build_object('status', v_meta.status), jsonb_build_object('status', p_new_status, 'reversal', v_reversal));

  IF p_new_status = 'rejected' AND v_meta.member_id IS NOT NULL THEN
    INSERT INTO public.notifications (member_id, title, body, kind)
    VALUES (v_meta.member_id, 'Request rejected', p_reason, 'warning');
  END IF;

  RETURN v_reversal;
END
$$;

-- =============================================================================
-- 6. CHIT REGISTRY ROSTER, LIFECYCLE, COLLECTIONS, DRAWS, PAYOUTS, SAFE DELETE
-- =============================================================================

-- Ensure Cycle 1+ due dates never precede start_date & preserve configured IST draw time (DEF-03)
CREATE OR REPLACE FUNCTION public.chit_schedule_cycles(p_group_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  g               public.chit_groups;
  v_n             integer;
  v_month_offset  integer;
  v_draw_time_ist time;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  SELECT * INTO g FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF g.start_date IS NULL THEN RAISE EXCEPTION 'Set the group start date first' USING ERRCODE = '22023'; END IF;

  v_month_offset := CASE
    WHEN extract(day FROM g.start_date)::integer > g.due_day THEN 1
    ELSE 0
  END;

  v_draw_time_ist := CASE
    WHEN g.first_draw_at IS NOT NULL THEN (g.first_draw_at AT TIME ZONE 'Asia/Kolkata')::time
    ELSE time '18:00:00'
  END;

  INSERT INTO public.chit_cycles (group_id, cycle_no, due_date, scheduled_draw_at)
  SELECT g.id,
         n,
         (date_trunc('month', g.start_date) + make_interval(months => (n - 1) + v_month_offset) + make_interval(days => g.due_day - 1))::date AS due_dt,
         CASE
           WHEN n = 1 AND g.first_draw_at IS NOT NULL THEN g.first_draw_at
           ELSE (((date_trunc('month', g.start_date) + make_interval(months => (n - 1) + v_month_offset) + make_interval(days => g.due_day - 1))::date + v_draw_time_ist) AT TIME ZONE 'Asia/Kolkata')
         END
    FROM generate_series(1, g.total_cycles) n
  ON CONFLICT (group_id, cycle_no) DO UPDATE
    SET due_date = CASE
          WHEN chit_cycles.status = 'open' AND NOT EXISTS (SELECT 1 FROM public.chit_draws cd WHERE cd.cycle_id = chit_cycles.id)
          THEN excluded.due_date
          ELSE chit_cycles.due_date
        END,
        scheduled_draw_at = coalesce(chit_cycles.scheduled_draw_at, excluded.scheduled_draw_at);

  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END
$$;

-- Preview approved chit participants eligible for a new scheme or draft sync
CREATE OR REPLACE FUNCTION public.chit_draft_roster_preview(p_exclude_group_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_included jsonb := '[]'::jsonb;
  v_excluded jsonb := '[]'::jsonb;
  v_count    integer := 0;
BEGIN
  PERFORM public.assert_permission('chit', 'view');

  WITH classified AS (
    SELECT m.id AS member_id,
           m.member_number,
           m.full_name,
           m.status AS club_active,
           m.approval_status AS club_approval,
           coalesce(mfm.status, 'not_enrolled') AS chit_reg_status,
           (
             SELECT g.name
               FROM public.chit_members cm
               JOIN public.chit_groups g ON g.id = cm.group_id
              WHERE cm.member_id = m.id
                AND cm.status = 'active'
                AND g.deleted_at IS NULL
                AND g.status = 'active'
                AND (p_exclude_group_id IS NULL OR g.id <> p_exclude_group_id)
              LIMIT 1
           ) AS conflicting_scheme
      FROM public.members m
      LEFT JOIN public.member_fund_memberships mfm
        ON mfm.member_id = m.id AND mfm.fund_code = 'chit'
     WHERE m.deleted_at IS NULL
  ),
  evaluated AS (
    SELECT *,
           (club_active = 'active'
            AND club_approval = 'approved'
            AND chit_reg_status = 'approved'
            AND conflicting_scheme IS NULL) AS is_included,
           CASE
             WHEN club_approval <> 'approved' OR club_active <> 'active'
               THEN 'Club membership is ' || club_approval
             WHEN chit_reg_status = 'not_enrolled'
               THEN 'Not opted into Chit Fund'
             WHEN chit_reg_status = 'requested'
               THEN 'Chit participation request pending approval'
             WHEN chit_reg_status IN ('rejected', 'suspended', 'exit_pending', 'ended')
               THEN 'Chit participation is ' || replace(chit_reg_status, '_', ' ')
             WHEN conflicting_scheme IS NOT NULL
               THEN 'Committed to active scheme: ' || conflicting_scheme
             ELSE 'Approved chit participant'
           END AS reason
      FROM classified
  )
  SELECT coalesce((
           SELECT jsonb_agg(jsonb_build_object(
             'member_id', e.member_id,
             'member_number', e.member_number,
             'full_name', e.full_name,
             'ticket_no', row_number_idx
           ) ORDER BY row_number_idx)
             FROM (
               SELECT e.*, row_number() OVER (ORDER BY e.full_name, e.member_id) AS row_number_idx
                 FROM evaluated e
                WHERE e.is_included
             ) e
         ), '[]'::jsonb),
         coalesce((
           SELECT jsonb_agg(jsonb_build_object(
             'member_id', e.member_id,
             'member_number', e.member_number,
             'full_name', e.full_name,
             'chit_status', e.chit_reg_status,
             'reason', e.reason
           ) ORDER BY e.full_name)
             FROM evaluated e
            WHERE NOT e.is_included
         ), '[]'::jsonb)
    INTO v_included, v_excluded;

  v_count := jsonb_array_length(v_included);

  RETURN jsonb_build_object(
    'included', v_included,
    'excluded', v_excluded,
    'participant_count', v_count,
    'total_cycles', v_count
  );
END
$$;

-- Create a zero-commission scheme automatically from approved Chit Fund participants
CREATE OR REPLACE FUNCTION public.chit_create_scheme_from_registry(
  p_name                      text,
  p_monthly_installment_paise bigint DEFAULT 50000,
  p_due_day                   smallint DEFAULT 24,
  p_grace_days                smallint DEFAULT 0,
  p_receiver_method           text DEFAULT 'hybrid',
  p_require_paid_up           boolean DEFAULT true,
  p_max_redraws               smallint DEFAULT 1,
  p_start_date                date DEFAULT current_date,
  p_description               text DEFAULT NULL,
  p_first_draw_at             timestamptz DEFAULT NULL,
  p_activate_now              boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_gid      uuid;
  v_method   text := lower(btrim(coalesce(p_receiver_method, 'hybrid')));
  v_mids     uuid[];
  v_n        integer;
  v_i        integer;
  v_act_res  jsonb := '{}'::jsonb;
BEGIN
  PERFORM public.assert_permission('chit', 'create');

  IF coalesce(btrim(p_name), '') = '' THEN
    RAISE EXCEPTION 'Scheme name is required' USING ERRCODE = '22023';
  END IF;
  IF coalesce(p_monthly_installment_paise, 0) <= 0 THEN
    RAISE EXCEPTION 'Monthly installment must be positive' USING ERRCODE = '22023';
  END IF;
  IF p_due_day NOT BETWEEN 1 AND 28 THEN
    RAISE EXCEPTION 'Due day must be between 1 and 28' USING ERRCODE = '22023';
  END IF;
  IF p_grace_days NOT BETWEEN 0 AND 10 THEN
    RAISE EXCEPTION 'Grace days must be between 0 and 10' USING ERRCODE = '22023';
  END IF;
  IF p_max_redraws NOT BETWEEN 0 AND 5 THEN
    RAISE EXCEPTION 'Max redraws must be between 0 and 5' USING ERRCODE = '22023';
  END IF;
  IF v_method NOT IN ('spin', 'manual', 'hybrid') THEN
    RAISE EXCEPTION 'Receiver method must be spin, manual, or hybrid' USING ERRCODE = '22023';
  END IF;
  IF p_start_date IS NULL THEN
    RAISE EXCEPTION 'Start date is required' USING ERRCODE = '22023';
  END IF;
  IF p_first_draw_at IS NOT NULL AND (p_first_draw_at AT TIME ZONE 'Asia/Kolkata')::date < p_start_date THEN
    RAISE EXCEPTION 'First scheduled draw time cannot precede scheme start date' USING ERRCODE = '22023';
  END IF;

  -- Lock eligible approved chit memberships in deterministic order to prevent races
  SELECT array_agg(m.id ORDER BY m.full_name, m.id)
    INTO v_mids
    FROM public.members m
    JOIN public.member_fund_memberships mfm
      ON mfm.member_id = m.id AND mfm.fund_code = 'chit'
   WHERE m.deleted_at IS NULL
     AND m.status = 'active'
     AND m.approval_status = 'approved'
     AND mfm.status = 'approved'
     AND NOT EXISTS (
       SELECT 1 FROM public.chit_members cm
         JOIN public.chit_groups g ON g.id = cm.group_id
        WHERE cm.member_id = m.id AND cm.status = 'active'
          AND g.deleted_at IS NULL AND g.status = 'active'
     )
   FOR UPDATE OF mfm;

  v_n := coalesce(array_length(v_mids, 1), 0);
  IF v_n < 2 THEN
    RAISE EXCEPTION 'At least 2 approved Chit Fund participants are required to create a scheme (found %)', v_n
      USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.chit_groups (
    name, description, status, total_cycles, member_slots, monthly_installment_paise,
    commission_bp, auction_method, due_day, grace_days, receiver_method,
    require_paid_up, max_redraws, start_date, first_draw_at,
    exclude_prior_receivers, all_continue_paying, created_by
  ) VALUES (
    btrim(p_name), nullif(btrim(p_description), ''), 'draft', v_n, v_n, p_monthly_installment_paise,
    0, 'lottery', p_due_day, p_grace_days, v_method,
    coalesce(p_require_paid_up, true), p_max_redraws, p_start_date, p_first_draw_at,
    true, true, auth.uid()
  )
  RETURNING id INTO v_gid;

  FOR v_i IN 1 .. v_n LOOP
    INSERT INTO public.chit_members (group_id, member_id, ticket_no, status)
    VALUES (v_gid, v_mids[v_i], v_i, 'active');
  END LOOP;

  PERFORM public.chit_schedule_cycles(v_gid);

  PERFORM public.write_audit('chit.scheme_created_from_registry', 'chit_group', v_gid, NULL,
    jsonb_build_object(
      'name', btrim(p_name), 'participant_count', v_n, 'total_cycles', v_n,
      'installment_paise', p_monthly_installment_paise, 'commission_bp', 0
    ));

  IF coalesce(p_activate_now, false) THEN
    v_act_res := public.chit_activate_group(v_gid);
  END IF;

  RETURN jsonb_build_object(
    'group_id', v_gid,
    'participant_count', v_n,
    'total_cycles', v_n,
    'pot_paise', v_n * p_monthly_installment_paise,
    'activated', coalesce(p_activate_now, false)
  ) || v_act_res;
END
$$;

-- Sync a draft/enrolling scheme roster from approved chit participants
CREATE OR REPLACE FUNCTION public.chit_sync_draft_roster(p_group_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group public.chit_groups;
  v_mids  uuid[];
  v_n     integer;
  v_i     integer;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  SELECT * INTO v_group FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF v_group.status NOT IN ('draft', 'enrolling') THEN
    RAISE EXCEPTION 'Active, completed, or cancelled scheme rosters are frozen and cannot be synced' USING ERRCODE = '23514';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.chit_installments WHERE group_id = p_group_id AND (status IN ('paid', 'partial') OR paid_paise > 0)
  ) OR EXISTS (
    SELECT 1 FROM public.chit_draws cd JOIN public.chit_cycles cc ON cc.id = cd.cycle_id WHERE cc.group_id = p_group_id
  ) THEN
    RAISE EXCEPTION 'Cannot sync roster after payments or draws exist' USING ERRCODE = '23514';
  END IF;

  SELECT array_agg(m.id ORDER BY m.full_name, m.id)
    INTO v_mids
    FROM public.members m
    JOIN public.member_fund_memberships mfm
      ON mfm.member_id = m.id AND mfm.fund_code = 'chit'
   WHERE m.deleted_at IS NULL
     AND m.status = 'active'
     AND m.approval_status = 'approved'
     AND mfm.status = 'approved'
     AND NOT EXISTS (
       SELECT 1 FROM public.chit_members cm
         JOIN public.chit_groups g ON g.id = cm.group_id
        WHERE cm.member_id = m.id AND cm.status = 'active'
          AND g.deleted_at IS NULL AND g.status = 'active' AND g.id <> p_group_id
     )
   FOR UPDATE OF mfm;

  v_n := coalesce(array_length(v_mids, 1), 0);
  IF v_n < 2 THEN
    RAISE EXCEPTION 'At least 2 approved Chit Fund participants are required (currently %)', v_n USING ERRCODE = '23514';
  END IF;

  DELETE FROM public.chit_installments WHERE group_id = p_group_id;
  DELETE FROM public.chit_cycles WHERE group_id = p_group_id;
  DELETE FROM public.chit_members WHERE group_id = p_group_id;

  UPDATE public.chit_groups
     SET member_slots = v_n,
         total_cycles = v_n,
         updated_at = now()
   WHERE id = p_group_id;

  FOR v_i IN 1 .. v_n LOOP
    INSERT INTO public.chit_members (group_id, member_id, ticket_no, status)
    VALUES (p_group_id, v_mids[v_i], v_i, 'active');
  END LOOP;

  PERFORM public.chit_schedule_cycles(p_group_id);

  PERFORM public.write_audit('chit.draft_roster_synced', 'chit_group', p_group_id, NULL,
    jsonb_build_object('participant_count', v_n));

  RETURN jsonb_build_object('group_id', p_group_id, 'participant_count', v_n, 'total_cycles', v_n);
END
$$;

-- Atomic activation: freezes roster, assigns/verifies unique tickets, prevents conflicts, generates Cycle 1 dues
CREATE OR REPLACE FUNCTION public.chit_activate_group(p_group_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group     public.chit_groups;
  v_filled    integer;
  v_c1        uuid;
  v_dues      integer := 0;
  v_conflict  text;
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  SELECT * INTO v_group FROM public.chit_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;
  IF v_group.status NOT IN ('draft', 'enrolling') THEN
    RAISE EXCEPTION 'Scheme is already % and cannot be re-activated', v_group.status USING ERRCODE = '23514';
  END IF;
  IF v_group.start_date IS NULL THEN
    RAISE EXCEPTION 'Schedule start date is required before activation' USING ERRCODE = '22023';
  END IF;

  SELECT count(DISTINCT member_id) INTO v_filled
    FROM public.chit_members WHERE group_id = p_group_id AND status = 'active';
  IF v_filled < 2 THEN
    RAISE EXCEPTION 'At least 2 participants are required before activation (currently %)', v_filled USING ERRCODE = '23514';
  END IF;
  IF v_filled <> v_group.member_slots THEN
    RAISE EXCEPTION 'Roster has % active member(s) but scheme slots are % â€” sync draft roster or fill remaining slots first',
      v_filled, v_group.member_slots USING ERRCODE = '23514';
  END IF;

  SELECT m.full_name || ' (' || g2.name || ')' INTO v_conflict
    FROM public.chit_members cm
    JOIN public.members m ON m.id = cm.member_id
    JOIN public.chit_members cm2 ON cm2.member_id = cm.member_id AND cm2.status = 'active' AND cm2.group_id <> p_group_id
    JOIN public.chit_groups g2 ON g2.id = cm2.group_id AND g2.deleted_at IS NULL AND g2.status = 'active'
   WHERE cm.group_id = p_group_id AND cm.status = 'active'
   LIMIT 1;
  IF v_conflict IS NOT NULL THEN
    RAISE EXCEPTION 'Conflicting active scheme enrollment for %', v_conflict USING ERRCODE = '23514';
  END IF;

  PERFORM public.chit_schedule_cycles(p_group_id);

  UPDATE public.chit_groups SET status = 'active', updated_at = now() WHERE id = p_group_id;

  SELECT id INTO v_c1 FROM public.chit_cycles WHERE group_id = p_group_id AND cycle_no = 1;
  IF v_c1 IS NOT NULL THEN
    v_dues := public.chit_generate_cycle_dues(p_group_id, v_c1);
  END IF;

  PERFORM public.write_audit('chit.group_activated', 'chit_group', p_group_id,
    jsonb_build_object('status', v_group.status),
    jsonb_build_object('status', 'active', 'roster_count', v_filled, 'cycle1_dues_generated', v_dues));

  RETURN jsonb_build_object('status', 'active', 'roster_count', v_filled, 'cycle1_dues_generated', v_dues);
END
$$;

-- Safe Hard-Delete Preview & Execute (replaces Archive Eligible UI)
CREATE OR REPLACE FUNCTION public.chit_delete_group_preview(p_group_ids uuid[])
RETURNS TABLE (
  id                      uuid,
  name                    text,
  status                  text,
  eligible                boolean,
  reason                  text,
  active_roster_count     bigint,
  paid_installments_count bigint,
  pending_tx_count        bigint,
  draw_count              bigint,
  payout_count            bigint,
  ledger_tx_count         bigint
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_gid      uuid;
  v_g        public.chit_groups;
  v_roster   bigint;
  v_paid     bigint;
  v_pending  bigint;
  v_draws    bigint;
  v_payouts  bigint;
  v_txns     bigint;
BEGIN
  PERFORM public.assert_permission('chit', 'view');
  IF coalesce(cardinality(p_group_ids), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Select between 1 and 100 groups' USING ERRCODE = '22023';
  END IF;

  FOREACH v_gid IN ARRAY p_group_ids LOOP
    SELECT * INTO v_g FROM public.chit_groups g WHERE g.id = v_gid;
    IF NOT FOUND THEN
      id := v_gid; name := v_gid::text; status := 'missing'; eligible := false;
      reason := 'Group not found'; active_roster_count := 0; paid_installments_count := 0;
      pending_tx_count := 0; draw_count := 0; payout_count := 0; ledger_tx_count := 0;
      RETURN NEXT; CONTINUE;
    END IF;

    SELECT count(*) INTO v_roster FROM public.chit_members cm WHERE cm.group_id = v_gid AND cm.status = 'active';
    SELECT count(*) INTO v_paid FROM public.chit_installments ci WHERE ci.group_id = v_gid AND (ci.status IN ('paid', 'partial') OR ci.paid_paise > 0);
    SELECT count(*) INTO v_draws FROM public.chit_draws cd JOIN public.chit_cycles cc ON cc.id = cd.cycle_id WHERE cc.group_id = v_gid;
    SELECT count(*) INTO v_payouts FROM public.chit_payouts cp JOIN public.chit_cycles cc ON cc.id = cp.cycle_id WHERE cc.group_id = v_gid;
    SELECT count(*) INTO v_txns
      FROM public.transaction_meta tm
     WHERE tm.chit_group_id = v_gid
        OR (tm.linked_type = 'chit_installment' AND tm.linked_id IN (SELECT ci.id FROM public.chit_installments ci WHERE ci.group_id = v_gid))
        OR (tm.linked_type = 'chit_cycle' AND tm.linked_id IN (SELECT cc.id FROM public.chit_cycles cc WHERE cc.group_id = v_gid));
    SELECT count(*) INTO v_pending
      FROM public.transaction_meta tm
     WHERE tm.status = 'pending'
       AND (
         tm.chit_group_id = v_gid
         OR (tm.linked_type = 'chit_installment' AND tm.linked_id IN (SELECT ci.id FROM public.chit_installments ci WHERE ci.group_id = v_gid))
         OR (tm.linked_type = 'chit_cycle' AND tm.linked_id IN (SELECT cc.id FROM public.chit_cycles cc WHERE cc.group_id = v_gid))
       );

    id := v_g.id;
    name := v_g.name;
    status := v_g.status;
    active_roster_count := v_roster;
    paid_installments_count := v_paid;
    pending_tx_count := v_pending;
    draw_count := v_draws;
    payout_count := v_payouts;
    ledger_tx_count := v_txns;

    IF v_g.deleted_at IS NOT NULL THEN
      eligible := false; reason := 'Already archived â€” historical records remain read-only';
    ELSIF v_g.status NOT IN ('draft', 'enrolling') THEN
      eligible := false; reason := format('Cannot delete %s scheme; close or settle instead', v_g.status);
    ELSIF v_txns > 0 OR v_pending > 0 THEN
      eligible := false; reason := format('%s linked ledger/pending transaction(s) exist', v_txns);
    ELSIF v_paid > 0 THEN
      eligible := false; reason := format('%s paid/partial installment(s) exist', v_paid);
    ELSIF v_draws > 0 OR v_payouts > 0 THEN
      eligible := false; reason := 'Draw or payout history exists';
    ELSE
      eligible := true;
      reason := CASE WHEN v_roster > 0 THEN format('Eligible (removes %s uncommitted draft slot(s))', v_roster)
                     ELSE 'Eligible (empty draft)' END;
    END IF;

    RETURN NEXT;
  END LOOP;
END
$$;

CREATE OR REPLACE FUNCTION public.chit_delete_group(p_group_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_g       public.chit_groups;
  v_preview record;
BEGIN
  IF NOT (public.has_permission('chit', 'delete') OR public.current_role_name() = 'super_admin') THEN
    RAISE EXCEPTION 'Permission denied: chit / delete' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 5 THEN
    RAISE EXCEPTION 'Deletion reason (min 5 characters) is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_g FROM public.chit_groups WHERE id = p_group_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_preview FROM public.chit_delete_group_preview(ARRAY[p_group_id]);
  IF NOT coalesce(v_preview.eligible, false) THEN
    RAISE EXCEPTION 'Cannot delete "%": %', v_g.name, v_preview.reason USING ERRCODE = '23514';
  END IF;

  DELETE FROM public.chit_draw_links WHERE group_id = p_group_id;
  DELETE FROM public.chit_defaults WHERE group_id = p_group_id;
  DELETE FROM public.chit_installments WHERE group_id = p_group_id;
  DELETE FROM public.chit_cycles WHERE group_id = p_group_id;
  DELETE FROM public.chit_members WHERE group_id = p_group_id;
  DELETE FROM public.chit_groups WHERE id = p_group_id;

  PERFORM public.write_audit('chit.group_deleted', 'chit_group', p_group_id,
    jsonb_build_object('name', v_g.name, 'status', v_g.status, 'slots', v_g.member_slots),
    jsonb_build_object('deleted', true, 'reason', btrim(p_reason)));

  RETURN jsonb_build_object('deleted', true, 'id', p_group_id, 'name', v_g.name);
END
$$;

CREATE OR REPLACE FUNCTION public.chit_bulk_delete_groups(
  p_ids        uuid[],
  p_reason     text,
  p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_gid      uuid;
  v_name     text;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_fail     integer := 0;
  v_batch_id uuid;
  v_hash     text;
BEGIN
  IF NOT (public.has_permission('chit', 'delete') OR public.current_role_name() = 'super_admin') THEN
    RAISE EXCEPTION 'Permission denied: chit / delete' USING ERRCODE = '42501';
  END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100
     OR length(btrim(coalesce(p_reason, ''))) < 5
     OR coalesce(btrim(p_request_id), '') = '' THEN
    RAISE EXCEPTION 'Select 1-100 groups, enter a reason (min 5 chars), and provide requestId' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || 'delete');
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'chit_groups' AND operation = 'delete' AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_gid IN ARRAY (SELECT array_agg(x ORDER BY x) FROM unnest(p_ids) x) LOOP
    BEGIN
      SELECT name INTO v_name FROM public.chit_groups WHERE id = v_gid;
      PERFORM public.chit_delete_group(v_gid, p_reason);
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_gid, 'label', coalesce(v_name, v_gid::text), 'status', 'succeeded', 'message', 'Deleted permanently');
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_gid, 'label', coalesce(v_name, v_gid::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'chit_groups', 'delete', auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- Member-based Chit installment collection (supports partial, actual date, note, and wallet transfer)
DROP FUNCTION IF EXISTS public.chit_record_installment(uuid, text, text, uuid);
CREATE OR REPLACE FUNCTION public.chit_record_installment(
  p_installment_id  uuid,
  p_method          text DEFAULT 'upi',
  p_external_ref    text DEFAULT NULL,
  p_idempotency_key uuid DEFAULT NULL,
  p_amount_paise    bigint DEFAULT NULL,
  p_occurred_at     timestamptz DEFAULT NULL,
  p_note            text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_inst         public.chit_installments;
  v_remaining    bigint;
  v_pending_sum  bigint;
  v_pay_amount   bigint;
  v_cat_code     text;
  v_wallet_avail bigint;
BEGIN
  PERFORM public.assert_permission('chit', 'create');

  SELECT * INTO v_inst FROM public.chit_installments WHERE id = p_installment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Installment % not found', p_installment_id USING ERRCODE = '22023';
  END IF;
  IF v_inst.status IN ('paid', 'waived') THEN
    RAISE EXCEPTION 'Installment is already %', v_inst.status USING ERRCODE = '23514';
  END IF;

  v_remaining := (v_inst.amount_paise + v_inst.late_fee_paise) - v_inst.paid_paise;
  IF v_remaining <= 0 THEN
    RAISE EXCEPTION 'Installment already has zero remaining balance' USING ERRCODE = '23514';
  END IF;

  SELECT coalesce(sum(tm.amount_paise), 0) INTO v_pending_sum
    FROM public.transaction_meta tm
   WHERE tm.linked_type = 'chit_installment'
     AND tm.linked_id = v_inst.id
     AND tm.status = 'pending';

  v_pay_amount := coalesce(p_amount_paise, v_remaining - v_pending_sum);
  IF v_pay_amount <= 0 THEN
    RAISE EXCEPTION 'Amount must be positive (remaining unsubmitted: % paise)', greatest(v_remaining - v_pending_sum, 0) USING ERRCODE = '22023';
  END IF;
  IF (v_pending_sum + v_pay_amount) > v_remaining THEN
    RAISE EXCEPTION 'Amount (% paise) plus pending approvals (% paise) exceeds remaining due (% paise)',
      v_pay_amount, v_pending_sum, v_remaining USING ERRCODE = '23514';
  END IF;

  IF p_method = 'wallet' THEN
    v_wallet_avail := public.account_balance(public.wallet_account(v_inst.member_id, 'available'));
    IF v_wallet_avail < v_pay_amount THEN
      RAISE EXCEPTION 'Member wallet available balance (% paise) is below payment (% paise)', v_wallet_avail, v_pay_amount USING ERRCODE = '23514';
    END IF;
    v_cat_code := 'CHIT_INSTALLMENT_WALLET';
  ELSE
    v_cat_code := 'CHIT_INSTALLMENT';
  END IF;

  RETURN public.record_money_event(
    v_cat_code,
    v_inst.member_id,
    v_pay_amount,
    p_method,
    p_external_ref,
    coalesce(nullif(btrim(p_note), ''), format('Chit installment due %s', v_inst.due_date)),
    p_idempotency_key,
    'chit_installment',
    v_inst.id,
    p_occurred_at
  );
END
$$;

-- Eligibility check: active roster member, no prior receipt, paid through current cycle, active member status
DROP FUNCTION IF EXISTS public.chit_eligible_members(uuid);
CREATE OR REPLACE FUNCTION public.chit_eligible_members(p_cycle_id uuid)
RETURNS TABLE (
  member_id       uuid,
  ticket_no       integer,
  full_name       text,
  eligible        boolean,
  reason          text,
  is_prized       boolean,
  paid_cycles     integer,
  unpaid_cycles   integer,
  pending_verify  integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
#variable_conflict use_column
BEGIN
  PERFORM public.assert_permission('chit', 'view');

  RETURN QUERY
  SELECT cm.member_id,
         cm.ticket_no,
         m.full_name,
         (
           NOT cm.is_prized
           AND m.deleted_at IS NULL
           AND m.status = 'active'
           AND m.approval_status = 'approved'
           AND (
             NOT g.require_paid_up
             OR (
               coalesce(u.unpaid_cnt, 0) = 0
               AND coalesce(u.paid_cnt, 0) >= c.cycle_no
             )
           )
         ) AS eligible,
         CASE
           WHEN cm.is_prized THEN 'Already received (Cycle ' || coalesce(cm.prize_cycle_no::text, '?') || ')'
           WHEN m.deleted_at IS NOT NULL OR m.status <> 'active' OR m.approval_status <> 'approved'
             THEN 'Member account ' || m.approval_status
           WHEN g.require_paid_up AND coalesce(u.pending_ver_cnt, 0) > 0 THEN 'Payment pending verification'
           WHEN g.require_paid_up AND coalesce(u.unpaid_cnt, 0) > 0 THEN u.unpaid_cnt || ' installment(s) unpaid/partial'
           WHEN g.require_paid_up AND coalesce(u.paid_cnt, 0) < c.cycle_no THEN 'Cycle dues not generated/paid'
           ELSE NULL
         END AS reason,
         cm.is_prized,
         coalesce(u.paid_cnt, 0)::integer AS paid_cycles,
         coalesce(u.unpaid_cnt, 0)::integer AS unpaid_cycles,
         coalesce(u.pending_ver_cnt, 0)::integer AS pending_verify
    FROM public.chit_cycles c
    JOIN public.chit_groups g ON g.id = c.group_id
    JOIN public.chit_members cm ON cm.group_id = g.id AND cm.status = 'active'
    JOIN public.members m ON m.id = cm.member_id
    LEFT JOIN LATERAL (
      SELECT count(*) FILTER (WHERE i.status IN ('paid', 'waived')) AS paid_cnt,
             count(*) FILTER (WHERE i.status IN ('pending', 'partial', 'overdue')) AS unpaid_cnt,
             count(*) FILTER (
               WHERE i.status IN ('pending', 'partial', 'overdue')
                 AND EXISTS (
                   SELECT 1 FROM public.transaction_meta tm
                    WHERE tm.linked_type = 'chit_installment' AND tm.linked_id = i.id AND tm.status = 'pending'
                 )
             ) AS pending_ver_cnt
        FROM public.chit_installments i
        JOIN public.chit_cycles c2 ON c2.id = i.cycle_id
       WHERE i.member_id = cm.member_id AND i.group_id = g.id AND c2.cycle_no <= c.cycle_no
    ) u ON true
   WHERE c.id = p_cycle_id
   ORDER BY cm.ticket_no;
END
$$;

-- Idempotent draw confirmation
CREATE OR REPLACE FUNCTION public.chit_confirm_draw(p_draw_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  d      public.chit_draws;
  c      public.chit_cycles;
  g      public.chit_groups;
  cm     public.chit_members;
  e      record;
  v_comm bigint;
  v_pay  bigint;
  v_name text;
BEGIN
  IF NOT (
    public.has_permission('chit', 'draw')
    OR public.has_permission('chit', 'select')
    OR public.has_permission('chit', 'approve')
  ) THEN
    RAISE EXCEPTION 'Permission denied: chit draw confirmation' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO d FROM public.chit_draws WHERE id = p_draw_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Draw not found' USING ERRCODE = 'P0002';
  END IF;

  SELECT g2.* INTO g
    FROM public.chit_cycles c2
    JOIN public.chit_groups g2 ON g2.id = c2.group_id
   WHERE c2.id = d.cycle_id
   FOR UPDATE OF g2;
  SELECT * INTO c FROM public.chit_cycles WHERE id = d.cycle_id FOR UPDATE;

  IF d.status = 'confirmed' THEN
    RETURN jsonb_build_object(
      'draw_id', d.id,
      'cycle_id', c.id,
      'winner_member_id', d.winner_member_id,
      'payout_paise', c.payout_paise,
      'commission_paise', c.commission_paise,
      'already_confirmed', true
    );
  END IF;
  IF d.status <> 'drawn' THEN
    RAISE EXCEPTION 'Only a provisional draw can be confirmed (status=%)', d.status USING ERRCODE = '23514';
  END IF;
  IF g.status <> 'active' OR c.status NOT IN ('open', 'auction') THEN
    RAISE EXCEPTION 'Group or cycle is not open for confirmation' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO cm FROM public.chit_members WHERE group_id = g.id AND member_id = d.winner_member_id AND status = 'active' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Selected receiver is no longer an active group member' USING ERRCODE = '23514';
  END IF;
  IF cm.is_prized THEN
    RAISE EXCEPTION 'Selected receiver has already won a payout in another cycle' USING ERRCODE = '23514';
  END IF;

  SELECT * INTO e FROM public.chit_eligible_members(c.id) x WHERE x.member_id = d.winner_member_id;
  IF NOT e.eligible AND NOT d.was_override THEN
    RAISE EXCEPTION 'Receiver is no longer eligible (%). Void & redraw or settle dues first.', e.reason USING ERRCODE = '23514';
  END IF;

  v_comm := (g.pot_paise * g.commission_bp) / 10000;
  v_pay  := g.pot_paise - v_comm;

  UPDATE public.chit_draws
     SET status = 'confirmed', confirmed_by = auth.uid(), confirmed_at = now()
   WHERE id = d.id;

  UPDATE public.chit_cycles
     SET status = 'closed',
         winner_member_id = d.winner_member_id,
         bid_discount_paise = v_comm,
         payout_paise = v_pay,
         commission_paise = v_comm,
         dividend_total_paise = 0,
         closed_at = now()
   WHERE id = c.id;

  UPDATE public.chit_members
     SET is_prized = true, prize_cycle_no = c.cycle_no
   WHERE id = cm.id;

  INSERT INTO public.chit_payouts (cycle_id, member_id, kind, amount_paise)
  VALUES (c.id, d.winner_member_id, 'prize', v_pay)
  ON CONFLICT (cycle_id) WHERE kind = 'prize' DO NOTHING;

  SELECT full_name INTO v_name FROM public.members WHERE id = d.winner_member_id;
  PERFORM public.chit_notify_group(g.id, 'Chit receiver confirmed',
    v_name || ' is confirmed as receiver for Cycle ' || c.cycle_no || ' in ' || g.name || '.', 'success');

  PERFORM public.write_audit('chit.draw_confirmed', 'chit_cycle', c.id, NULL,
    jsonb_build_object('draw_id', d.id, 'winner_member_id', d.winner_member_id, 'payout_paise', v_pay, 'commission_paise', v_comm));

  RETURN jsonb_build_object(
    'draw_id', d.id,
    'cycle_id', c.id,
    'winner_member_id', d.winner_member_id,
    'payout_paise', v_pay,
    'commission_paise', v_comm
  );
END
$$;

-- Payout settlement: verifies cycle collection, FUND-CHIT balance, AND group-scoped net funds (no cross-group borrowing)
CREATE OR REPLACE FUNCTION public.chit_settle_cycle(
  p_cycle_id uuid,
  p_method   text DEFAULT 'wallet'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cycle          public.chit_cycles;
  v_group          public.chit_groups;
  v_payout         public.chit_payouts;
  v_txn            uuid;
  v_unpaid         integer;
  v_paid_sum       bigint;
  v_pool           bigint;
  v_group_in       bigint;
  v_group_out      bigint;
  v_group_avail    bigint;
  v_prize          bigint := 0;
  v_lines          integer := 0;
  v_pending        integer := 0;
BEGIN
  PERFORM public.assert_permission('chit', 'approve');

  SELECT * INTO v_cycle FROM public.chit_cycles WHERE id = p_cycle_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Cycle % not found', p_cycle_id USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO v_group FROM public.chit_groups WHERE id = v_cycle.group_id FOR UPDATE;

  IF v_cycle.status <> 'closed' OR v_cycle.winner_member_id IS NULL THEN
    RAISE EXCEPTION 'Confirm a receiver before requesting payout for cycle %', v_cycle.cycle_no USING ERRCODE = '23514';
  END IF;

  SELECT count(*) FILTER (WHERE status NOT IN ('paid', 'waived')),
         coalesce(sum(paid_paise) FILTER (WHERE status = 'paid'), 0)
    INTO v_unpaid, v_paid_sum
    FROM public.chit_installments
   WHERE cycle_id = p_cycle_id;

  IF v_unpaid > 0 OR v_paid_sum < coalesce(v_cycle.payout_paise, 0) THEN
    RAISE EXCEPTION 'Full cycle collection is required before payout (% unpaid installment(s), collected % of % paise)',
      v_unpaid, v_paid_sum, coalesce(v_cycle.payout_paise, 0) USING ERRCODE = '23514';
  END IF;

  v_pool := public.account_balance((SELECT id FROM public.accounts WHERE code = 'FUND-CHIT'));
  IF v_pool < coalesce(v_cycle.payout_paise, 0) THEN
    RAISE EXCEPTION 'Chit fund pool balance (% paise) is below required payout (% paise)',
      v_pool, coalesce(v_cycle.payout_paise, 0) USING ERRCODE = '23514';
  END IF;

  -- Group-scoped fund verification: never borrow another chit group's pot!
  SELECT coalesce(sum(ci.paid_paise), 0) INTO v_group_in
    FROM public.chit_installments ci
   WHERE ci.group_id = v_group.id AND ci.status IN ('paid', 'partial');

  SELECT coalesce(sum(cp.amount_paise), 0) INTO v_group_out
    FROM public.chit_payouts cp
    JOIN public.chit_cycles cc ON cc.id = cp.cycle_id
    LEFT JOIN public.transaction_meta tm ON tm.transaction_id = cp.transaction_id
   WHERE cc.group_id = v_group.id
     AND cp.transaction_id IS NOT NULL
     AND coalesce(tm.status, 'completed') IN ('pending', 'completed');

  v_group_avail := v_group_in - v_group_out;
  IF v_group_avail < coalesce(v_cycle.payout_paise, 0) THEN
    RAISE EXCEPTION 'Group "%" verified available funds (% paise) are below required payout (% paise); cannot borrow from another scheme',
      v_group.name, v_group_avail, coalesce(v_cycle.payout_paise, 0) USING ERRCODE = '23514';
  END IF;

  FOR v_payout IN
    SELECT * FROM public.chit_payouts
     WHERE cycle_id = p_cycle_id
     ORDER BY kind, amount_paise DESC
     FOR UPDATE
  LOOP
    IF v_payout.transaction_id IS NOT NULL THEN
      RAISE EXCEPTION 'Payout has already been requested for this cycle' USING ERRCODE = '23505';
    END IF;

    v_txn := public.record_money_event(
      CASE v_payout.kind WHEN 'prize' THEN 'CHIT_PRIZE_PAYOUT' ELSE 'CHIT_DIVIDEND' END,
      v_payout.member_id,
      v_payout.amount_paise,
      p_method,
      NULL,
      format('%s Â· Cycle %s %s', v_group.name, v_cycle.cycle_no, v_payout.kind),
      gen_random_uuid(),
      'chit_cycle',
      p_cycle_id,
      NULL
    );

    UPDATE public.chit_payouts SET transaction_id = v_txn WHERE id = v_payout.id;
    v_lines := v_lines + 1;
    v_prize := v_prize + v_payout.amount_paise;
    IF EXISTS (SELECT 1 FROM public.transaction_meta tm WHERE tm.transaction_id = v_txn AND tm.status = 'pending') THEN
      v_pending := v_pending + 1;
    END IF;
  END LOOP;

  IF v_pending = 0 AND v_lines > 0 THEN
    UPDATE public.chit_cycles SET status = 'settled', settled_at = now() WHERE id = p_cycle_id;
    UPDATE public.chit_groups g
       SET status = 'completed'
     WHERE g.id = v_cycle.group_id
       AND NOT EXISTS (SELECT 1 FROM public.chit_cycles c WHERE c.group_id = g.id AND c.status <> 'settled');
  END IF;

  PERFORM public.write_audit('chit.payout_requested', 'chit_cycle', p_cycle_id, NULL,
    jsonb_build_object('lines', v_lines, 'prize_paise', v_prize, 'awaiting_approval', v_pending, 'group_available_paise', v_group_avail));

  RETURN jsonb_build_object(
    'lines', v_lines,
    'prize_paise', v_prize,
    'awaiting_approval', v_pending,
    'settled', v_pending = 0 AND v_lines > 0
  );
END
$$;

-- Protected draw viewer: restrict protected links to relevant active group participants or authorized chit staff
CREATE OR REPLACE FUNCTION public.chit_public_draw_view(p_token text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, extensions, pg_temp
AS $$
DECLARE
  v_hash             text;
  v_link             public.chit_draw_links;
  v_group            public.chit_groups;
  v_cycle            public.chit_cycles;
  v_uid              uuid := auth.uid();
  v_is_active_staff  boolean := false;
  v_is_participant   boolean := false;
  v_show_real_names  boolean := false;
BEGIN
  IF coalesce(btrim(p_token), '') = '' OR length(btrim(p_token)) < 16 THEN
    RAISE EXCEPTION 'Invalid or expired draw link' USING ERRCODE = '42501';
  END IF;

  v_hash := encode(digest(btrim(p_token), 'sha256'), 'hex');
  SELECT * INTO v_link
    FROM public.chit_draw_links
   WHERE token_hash = v_hash AND revoked_at IS NULL AND expires_at > now();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Draw link is invalid, revoked, or expired' USING ERRCODE = '42501';
  END IF;

  IF v_uid IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.profiles p
       WHERE p.id = v_uid AND coalesce(p.status, 'active') = 'active'
         AND (p.role = 'super_admin' OR public.has_permission('chit', 'view'))
    ) INTO v_is_active_staff;

    SELECT EXISTS (
      SELECT 1 FROM public.profiles p
      JOIN public.members m ON m.id = p.member_id
      JOIN public.chit_members cm ON cm.member_id = m.id AND cm.group_id = v_link.group_id AND cm.status = 'active'
       WHERE p.id = v_uid
         AND coalesce(p.status, 'active') = 'active'
         AND m.deleted_at IS NULL
         AND m.status = 'active'
         AND m.approval_status = 'approved'
    ) INTO v_is_participant;
  END IF;

  IF v_link.require_auth THEN
    IF v_uid IS NULL THEN
      RAISE EXCEPTION 'Sign in with an active, approved Zytuna account to view this draw link' USING ERRCODE = '42501';
    END IF;
    IF NOT (v_is_active_staff OR v_is_participant) THEN
      RAISE EXCEPTION 'Your account must be active and approved as a participant of this scheme (or authorized staff) to view this protected draw link' USING ERRCODE = '42501';
    END IF;
  END IF;

  v_show_real_names := (v_is_active_staff OR v_is_participant);

  SELECT * INTO v_group FROM public.chit_groups WHERE id = v_link.group_id AND deleted_at IS NULL;
  SELECT * INTO v_cycle FROM public.chit_cycles WHERE id = v_link.cycle_id;
  IF v_group.id IS NULL OR v_cycle.id IS NULL THEN
    RAISE EXCEPTION 'Draw record unavailable' USING ERRCODE = 'P0002';
  END IF;

  RETURN jsonb_build_object(
    'group_name', v_group.name,
    'cycle_no', v_cycle.cycle_no,
    'total_cycles', v_group.total_cycles,
    'pot_paise', v_group.pot_paise,
    'receiver_method', v_group.receiver_method,
    'due_date', v_cycle.due_date,
    'scheduled_draw_at', v_cycle.scheduled_draw_at,
    'cycle_status', v_cycle.status,
    'expires_at', v_link.expires_at,
    'viewer_scope', CASE WHEN v_show_real_names THEN 'club_verified' ELSE 'public_masked' END,
    'participants', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'ticket_no', cm.ticket_no,
        'display_name', CASE WHEN v_show_real_names THEN m.full_name ELSE 'Ticket #' || cm.ticket_no END,
        'is_prized', cm.is_prized
      ) ORDER BY cm.ticket_no)
      FROM public.chit_members cm
      JOIN public.members m ON m.id = cm.member_id
      WHERE cm.group_id = v_group.id AND cm.status = 'active'
    ), '[]'::jsonb),
    'active_draw', (
      SELECT jsonb_build_object(
        'method', d.method,
        'status', d.status,
        'winner_name', CASE WHEN v_show_real_names THEN dm.full_name ELSE 'Ticket #' || coalesce(cm.ticket_no::text, '?') END,
        'ticket_no', cm.ticket_no,
        'random_hash', d.random_hash,
        'drawn_at', d.created_at,
        'confirmed_at', d.confirmed_at
      )
      FROM public.chit_draws d
      JOIN public.members dm ON dm.id = d.winner_member_id
      LEFT JOIN public.chit_members cm ON cm.group_id = v_group.id AND cm.member_id = d.winner_member_id
      WHERE d.cycle_id = v_cycle.id AND d.status IN ('drawn', 'confirmed')
      LIMIT 1
    ),
    'draw_history', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'method', dh.method,
        'status', dh.status,
        'winner_name', CASE WHEN v_show_real_names THEN dhm.full_name ELSE 'Ticket #' || coalesce(chm.ticket_no::text, '?') END,
        'voided_reason', dh.voided_reason,
        'drawn_at', dh.created_at,
        'confirmed_at', dh.confirmed_at
      ) ORDER BY dh.created_at DESC)
      FROM public.chit_draws dh
      JOIN public.members dhm ON dhm.id = dh.winner_member_id
      LEFT JOIN public.chit_members chm ON chm.group_id = v_group.id AND chm.member_id = dh.winner_member_id
      WHERE dh.cycle_id = v_cycle.id
    ), '[]'::jsonb)
  );
END
$$;

-- Enhanced chit_group_detail with paid_paise, pending_paise, remaining_paise, ticket_no, and group funds
CREATE OR REPLACE FUNCTION public.chit_group_detail(p_group_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_group       jsonb;
  v_group_in    bigint := 0;
  v_group_out   bigint := 0;
  v_fund_pool   bigint := 0;
BEGIN
  PERFORM public.assert_permission('chit', 'view');
  SELECT to_jsonb(g.*) INTO v_group FROM public.chit_groups g WHERE g.id = p_group_id AND g.deleted_at IS NULL;
  IF v_group IS NULL THEN RAISE EXCEPTION 'Chit group not found' USING ERRCODE = 'P0002'; END IF;

  SELECT coalesce(sum(ci.paid_paise), 0) INTO v_group_in
    FROM public.chit_installments ci WHERE ci.group_id = p_group_id AND ci.status IN ('paid', 'partial');

  SELECT coalesce(sum(cp.amount_paise), 0) INTO v_group_out
    FROM public.chit_payouts cp
    JOIN public.chit_cycles cc ON cc.id = cp.cycle_id
    JOIN public.transaction_meta tm ON tm.transaction_id = cp.transaction_id
   WHERE cc.group_id = p_group_id AND tm.status = 'completed';

  SELECT coalesce(public.account_balance(id), 0) INTO v_fund_pool FROM public.accounts WHERE code = 'FUND-CHIT';

  RETURN jsonb_build_object(
    'group', v_group,
    'fund_summary', jsonb_build_object(
      'group_verified_collected_paise', v_group_in,
      'group_disbursed_paise', v_group_out,
      'group_available_paise', v_group_in - v_group_out,
      'fund_chit_balance_paise', v_fund_pool
    ),
    'members', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', cm.id, 'member_id', cm.member_id, 'ticket_no', cm.ticket_no,
        'full_name', m.full_name, 'member_number', m.member_number,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no, 'status', cm.status
      ) ORDER BY cm.ticket_no)
      FROM public.chit_members cm
      JOIN public.members m ON m.id = cm.member_id
      WHERE cm.group_id = p_group_id AND cm.status = 'active'
    ), '[]'::jsonb),
    'cycles', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', c.id, 'cycle_no', c.cycle_no, 'due_date', c.due_date, 'scheduled_draw_at', c.scheduled_draw_at,
        'status', c.status,
        'winner_member_id', c.winner_member_id,
        'winner_name', wm.full_name,
        'payout_paise', c.payout_paise, 'commission_paise', c.commission_paise,
        'closed_at', c.closed_at, 'settled_at', c.settled_at,
        'paid_count', (SELECT count(*) FROM public.chit_installments i WHERE i.cycle_id = c.id AND i.status = 'paid'),
        'total_dues', (SELECT count(*) FROM public.chit_installments i WHERE i.cycle_id = c.id),
        'collected_paise', coalesce((SELECT sum(i.paid_paise) FROM public.chit_installments i WHERE i.cycle_id = c.id), 0),
        'expected_paise', coalesce((SELECT sum(i.amount_paise + i.late_fee_paise) FROM public.chit_installments i WHERE i.cycle_id = c.id AND i.status <> 'waived'), 0),
        'pending_paise', coalesce((
          SELECT sum(tm.amount_paise)
            FROM public.transaction_meta tm
            JOIN public.chit_installments i ON i.id = tm.linked_id
           WHERE tm.linked_type = 'chit_installment' AND i.cycle_id = c.id AND tm.status = 'pending'
        ), 0),
        'payout_status', (
          SELECT coalesce(tm.status, CASE WHEN cp.id IS NOT NULL THEN 'ready_to_request' ELSE NULL END)
            FROM public.chit_payouts cp
            LEFT JOIN public.transaction_meta tm ON tm.transaction_id = cp.transaction_id
           WHERE cp.cycle_id = c.id AND cp.kind = 'prize'
           LIMIT 1
        ),
        'active_draw', (
          SELECT jsonb_build_object(
            'id', d.id, 'method', d.method, 'status', d.status,
            'winner_member_id', d.winner_member_id, 'winner_name', dm.full_name,
            'eligible_snapshot', d.eligible_snapshot, 'random_hash', d.random_hash,
            'reason', d.reason, 'was_override', d.was_override,
            'created_at', d.created_at, 'confirmed_at', d.confirmed_at
          )
          FROM public.chit_draws d
          JOIN public.members dm ON dm.id = d.winner_member_id
          WHERE d.cycle_id = c.id AND d.status IN ('drawn', 'confirmed')
          LIMIT 1
        ),
        'draw_history', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'id', dh.id, 'method', dh.method, 'status', dh.status,
            'winner_name', dhm.full_name, 'reason', dh.reason,
            'voided_reason', dh.voided_reason, 'was_override', dh.was_override,
            'random_hash', dh.random_hash, 'created_at', dh.created_at, 'confirmed_at', dh.confirmed_at,
            'actor_name', coalesce(dp.full_name, 'Staff')
          ) ORDER BY dh.created_at DESC)
          FROM public.chit_draws dh
          JOIN public.members dhm ON dhm.id = dh.winner_member_id
          LEFT JOIN public.profiles dp ON dp.id = coalesce(dh.confirmed_by, dh.drawn_by)
          WHERE dh.cycle_id = c.id
        ), '[]'::jsonb),
        'draw_links', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'id', dl.id, 'label', dl.label, 'require_auth', dl.require_auth,
            'expires_at', dl.expires_at, 'revoked_at', dl.revoked_at, 'created_at', dl.created_at
          ) ORDER BY dl.created_at DESC)
          FROM public.chit_draw_links dl
          WHERE dl.cycle_id = c.id
        ), '[]'::jsonb)
      ) ORDER BY c.cycle_no)
      FROM public.chit_cycles c
      LEFT JOIN public.members wm ON wm.id = c.winner_member_id
      WHERE c.group_id = p_group_id
    ), '[]'::jsonb),
    'installments', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', i.id, 'cycle_id', i.cycle_id, 'cycle_no', c.cycle_no,
        'member_id', i.member_id, 'member_name', m.full_name,
        'member_number', m.member_number, 'ticket_no', cm.ticket_no,
        'is_prized', coalesce(cm.is_prized, false), 'prize_cycle_no', cm.prize_cycle_no,
        'amount_paise', i.amount_paise, 'late_fee_paise', i.late_fee_paise,
        'paid_paise', i.paid_paise,
        'remaining_paise', greatest((i.amount_paise + i.late_fee_paise) - i.paid_paise, 0),
        'pending_paise', coalesce((
          SELECT sum(tm.amount_paise) FROM public.transaction_meta tm
           WHERE tm.linked_type = 'chit_installment' AND tm.linked_id = i.id AND tm.status = 'pending'
        ), 0),
        'due_date', i.due_date, 'status', i.status, 'paid_at', i.paid_at,
        'pending_verification', EXISTS (
          SELECT 1 FROM public.transaction_meta tm
           WHERE tm.linked_type = 'chit_installment' AND tm.linked_id = i.id AND tm.status = 'pending'
        )
      ) ORDER BY c.cycle_no DESC, cm.ticket_no NULLS LAST, m.full_name)
      FROM public.chit_installments i
      JOIN public.chit_cycles c ON c.id = i.cycle_id
      JOIN public.members m ON m.id = i.member_id
      LEFT JOIN public.chit_members cm ON cm.group_id = i.group_id AND cm.member_id = i.member_id
      WHERE i.group_id = p_group_id
    ), '[]'::jsonb),
    'payouts', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', cp.id, 'cycle_id', cp.cycle_id, 'cycle_no', c.cycle_no,
        'member_id', cp.member_id, 'member_name', m.full_name,
        'kind', cp.kind, 'amount_paise', cp.amount_paise,
        'transaction_id', cp.transaction_id,
        'tx_status', tm.status,
        'reference', lt.reference,
        'created_at', cp.created_at
      ) ORDER BY c.cycle_no DESC)
      FROM public.chit_payouts cp
      JOIN public.chit_cycles c ON c.id = cp.cycle_id
      JOIN public.members m ON m.id = cp.member_id
      LEFT JOIN public.transaction_meta tm ON tm.transaction_id = cp.transaction_id
      LEFT JOIN public.ledger_transactions lt ON lt.id = cp.transaction_id
      WHERE c.group_id = p_group_id
    ), '[]'::jsonb)
  );
END
$$;

-- =============================================================================
-- 7. SCOPED KPI & RECONCILED CHIT INFLOW / OUTFLOW SUMMARY
-- =============================================================================

CREATE OR REPLACE FUNCTION public.kpi_chit()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_collected_cur bigint;
  v_expected_cur  bigint;
  v_eligible_cnt  bigint;
BEGIN
  PERFORM public.assert_permission('chit', 'view');

  SELECT coalesce(sum(i.paid_paise), 0),
         coalesce(sum(i.amount_paise + i.late_fee_paise) FILTER (WHERE i.status <> 'waived'), 0)
    INTO v_collected_cur, v_expected_cur
    FROM public.chit_installments i
    JOIN public.chit_cycles c ON c.id = i.cycle_id
    JOIN public.chit_groups g ON g.id = c.group_id AND g.deleted_at IS NULL AND g.status = 'active'
   WHERE c.id = (
     SELECT c_open.id FROM public.chit_cycles c_open
      WHERE c_open.group_id = g.id AND c_open.status IN ('open', 'auction', 'closed')
      ORDER BY c_open.cycle_no ASC
      LIMIT 1
   );

  SELECT count(*) INTO v_eligible_cnt
    FROM public.chit_groups g
    CROSS JOIN LATERAL (
      SELECT c_open.id FROM public.chit_cycles c_open
       WHERE c_open.group_id = g.id AND c_open.status IN ('open', 'auction')
       ORDER BY c_open.cycle_no ASC
       LIMIT 1
    ) cur_c
    CROSS JOIN LATERAL public.chit_eligible_members(cur_c.id) e
   WHERE g.deleted_at IS NULL AND g.status = 'active' AND e.eligible;

  RETURN jsonb_build_object(
    'approved_participants', (
      SELECT count(*) FROM public.member_fund_memberships mfm
      JOIN public.members m ON m.id = mfm.member_id
       WHERE mfm.fund_code = 'chit' AND mfm.status = 'approved'
         AND m.deleted_at IS NULL AND m.status = 'active' AND m.approval_status = 'approved'
    ),
    'active_groups', (SELECT count(*) FROM public.chit_groups WHERE status = 'active' AND deleted_at IS NULL),
    'draft_groups', (SELECT count(*) FROM public.chit_groups WHERE status IN ('draft', 'enrolling') AND deleted_at IS NULL),
    'completed_groups', (SELECT count(*) FROM public.chit_groups WHERE status = 'completed' AND deleted_at IS NULL),
    'members_enrolled', (
      SELECT count(*) FROM public.chit_members cm
      JOIN public.chit_groups g ON g.id = cm.group_id
       WHERE cm.status = 'active' AND g.deleted_at IS NULL AND g.status = 'active'
    ),
    'collected_this_cycle_paise', coalesce(v_collected_cur, 0),
    'expected_this_cycle_paise', coalesce(v_expected_cur, 0),
    'outstanding_this_cycle_paise', greatest(coalesce(v_expected_cur, 0) - coalesce(v_collected_cur, 0), 0),
    'eligible_receivers_count', coalesce(v_eligible_cnt, 0),
    'defaulters', (SELECT count(DISTINCT member_id) FROM public.chit_defaults WHERE status = 'open'),
    'overdue_paise', coalesce((SELECT sum(overdue_paise + late_fee_paise) FROM public.chit_defaults WHERE status = 'open'), 0),
    'fund_chit_balance_paise', coalesce((SELECT public.account_balance(id) FROM public.accounts WHERE code = 'FUND-CHIT'), 0)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.chit_flow_summary(
  p_group_id uuid DEFAULT NULL,
  p_from     date DEFAULT NULL,
  p_to       date DEFAULT NULL,
  p_cycle_no integer DEFAULT NULL,
  p_grain    text DEFAULT 'month'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_grain             text := CASE WHEN lower(coalesce(p_grain, 'month')) = 'day' THEN 'day' ELSE 'month' END;
  v_from_ts           timestamptz := CASE WHEN p_from IS NOT NULL THEN (p_from::timestamp AT TIME ZONE 'Asia/Kolkata') ELSE NULL END;
  v_to_ts             timestamptz := CASE WHEN p_to IS NOT NULL THEN ((p_to + 1)::timestamp AT TIME ZONE 'Asia/Kolkata') ELSE NULL END;
  v_chit_acct_id      uuid;
  v_opening           bigint := 0;
  v_in_external       bigint := 0;
  v_in_wallet         bigint := 0;
  v_outflow           bigint := 0;
  v_reversals         bigint := 0;
  v_pending           bigint := 0;
  v_expected          bigint := 0;
  v_outstanding       bigint := 0;
  v_unattributed      bigint := 0;
  v_series            jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.assert_permission('chit', 'view');
  SELECT id INTO v_chit_acct_id FROM public.accounts WHERE code = 'FUND-CHIT';

  -- Opening balance before p_from (verified posted FUND-CHIT entries in scope)
  IF v_from_ts IS NOT NULL THEN
    SELECT coalesce(sum(le.credit_paise - le.debit_paise), 0)
      INTO v_opening
      FROM public.ledger_entries le
      JOIN public.ledger_transactions lt ON lt.id = le.transaction_id
      LEFT JOIN public.transaction_meta tm ON tm.transaction_id = lt.id
      LEFT JOIN public.chit_cycles cc ON cc.id = tm.chit_cycle_id
     WHERE le.account_id = v_chit_acct_id
       AND lt.occurred_at < v_from_ts
       AND (p_group_id IS NULL OR tm.chit_group_id = p_group_id)
       AND (p_cycle_no IS NULL OR cc.cycle_no = p_cycle_no);
  END IF;

  -- Scoped posted flows (from actual ledger_entries on FUND-CHIT so reversals and normal balances reconcile 100%)
  WITH scoped_entries AS (
    SELECT lt.id AS transaction_id,
           lt.occurred_at,
           tc.code AS category_code,
           tm.direction,
           tm.status AS meta_status,
           tm.chit_group_id,
           cc.cycle_no,
           le.credit_paise,
           le.debit_paise
      FROM public.ledger_entries le
      JOIN public.ledger_transactions lt ON lt.id = le.transaction_id
      LEFT JOIN public.transaction_meta tm ON tm.transaction_id = lt.id
      LEFT JOIN public.transaction_categories tc ON tc.id = tm.category_id
      LEFT JOIN public.chit_cycles cc ON cc.id = tm.chit_cycle_id
     WHERE le.account_id = v_chit_acct_id
       AND (v_from_ts IS NULL OR lt.occurred_at >= v_from_ts)
       AND (v_to_ts IS NULL OR lt.occurred_at < v_to_ts)
       AND (p_group_id IS NULL OR tm.chit_group_id = p_group_id)
       AND (p_cycle_no IS NULL OR cc.cycle_no = p_cycle_no)
  )
  SELECT coalesce(sum(credit_paise) FILTER (WHERE category_code <> 'CHIT_INSTALLMENT_WALLET' AND category_code <> 'REVERSAL'), 0),
         coalesce(sum(credit_paise) FILTER (WHERE category_code = 'CHIT_INSTALLMENT_WALLET'), 0),
         coalesce(sum(debit_paise)  FILTER (WHERE category_code <> 'REVERSAL'), 0),
         coalesce(sum(credit_paise - debit_paise) FILTER (WHERE category_code = 'REVERSAL'), 0)
    INTO v_in_external, v_in_wallet, v_outflow, v_reversals
    FROM scoped_entries;

  -- Pending unposted chit inflows/transfers in scope (strictly separated from posted inflow/closing)
  SELECT coalesce(sum(tm.amount_paise), 0)
    INTO v_pending
    FROM public.transaction_meta tm
    JOIN public.ledger_transactions lt ON lt.id = tm.transaction_id
    JOIN public.transaction_categories tc ON tc.id = tm.category_id
    LEFT JOIN public.chit_cycles cc ON cc.id = tm.chit_cycle_id
   WHERE tm.status = 'pending'
     AND tc.code IN ('CHIT_INSTALLMENT', 'CHIT_INSTALLMENT_WALLET')
     AND (v_from_ts IS NULL OR lt.occurred_at >= v_from_ts)
     AND (v_to_ts IS NULL OR lt.occurred_at < v_to_ts)
     AND (p_group_id IS NULL OR tm.chit_group_id = p_group_id)
     AND (p_cycle_no IS NULL OR cc.cycle_no = p_cycle_no);

  -- Expected & outstanding from chit_installments in scope
  SELECT coalesce(sum(ci.amount_paise + ci.late_fee_paise) FILTER (WHERE ci.status <> 'waived'), 0),
         coalesce(sum(greatest((ci.amount_paise + ci.late_fee_paise) - ci.paid_paise, 0)) FILTER (WHERE ci.status <> 'waived'), 0)
    INTO v_expected, v_outstanding
    FROM public.chit_installments ci
    JOIN public.chit_cycles cc ON cc.id = ci.cycle_id
    JOIN public.chit_groups g ON g.id = ci.group_id AND g.deleted_at IS NULL
   WHERE (p_group_id IS NULL OR ci.group_id = p_group_id)
     AND (p_cycle_no IS NULL OR cc.cycle_no = p_cycle_no)
     AND (p_from IS NULL OR ci.due_date >= p_from)
     AND (p_to IS NULL OR ci.due_date <= p_to);

  -- Flag any legacy FUND-CHIT balance missing group attribution
  SELECT coalesce(sum(le.credit_paise - le.debit_paise), 0)
    INTO v_unattributed
    FROM public.ledger_entries le
    LEFT JOIN public.transaction_meta tm ON tm.transaction_id = le.transaction_id
   WHERE le.account_id = v_chit_acct_id
     AND tm.chit_group_id IS NULL;

  -- Chronological series buckets (IST)
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'bucket', s.b::text,
    'label', CASE WHEN v_grain = 'day' THEN to_char(s.b, 'DD Mon') ELSE to_char(s.b, 'Mon YY') END,
    'inflow_paise', s.in_ext + s.in_wal,
    'external_inflow_paise', s.in_ext,
    'wallet_transfer_paise', s.in_wal,
    'outflow_paise', s.out_amt,
    'reversal_net_paise', s.rev_net,
    'net_paise', (s.in_ext + s.in_wal - s.out_amt + s.rev_net)
  ) ORDER BY s.b), '[]'::jsonb)
  INTO v_series
  FROM (
    SELECT date_trunc(v_grain, lt.occurred_at AT TIME ZONE 'Asia/Kolkata')::date AS b,
           coalesce(sum(le.credit_paise) FILTER (WHERE tc.code <> 'CHIT_INSTALLMENT_WALLET' AND tc.code <> 'REVERSAL'), 0)::bigint AS in_ext,
           coalesce(sum(le.credit_paise) FILTER (WHERE tc.code = 'CHIT_INSTALLMENT_WALLET'), 0)::bigint AS in_wal,
           coalesce(sum(le.debit_paise)  FILTER (WHERE tc.code <> 'REVERSAL'), 0)::bigint AS out_amt,
           coalesce(sum(le.credit_paise - le.debit_paise) FILTER (WHERE tc.code = 'REVERSAL'), 0)::bigint AS rev_net
      FROM public.ledger_entries le
      JOIN public.ledger_transactions lt ON lt.id = le.transaction_id
      LEFT JOIN public.transaction_meta tm ON tm.transaction_id = lt.id
      LEFT JOIN public.transaction_categories tc ON tc.id = tm.category_id
      LEFT JOIN public.chit_cycles cc ON cc.id = tm.chit_cycle_id
     WHERE le.account_id = v_chit_acct_id
       AND (v_from_ts IS NULL OR lt.occurred_at >= v_from_ts)
       AND (v_to_ts IS NULL OR lt.occurred_at < v_to_ts)
       AND (p_group_id IS NULL OR tm.chit_group_id = p_group_id)
       AND (p_cycle_no IS NULL OR cc.cycle_no = p_cycle_no)
     GROUP BY 1
  ) s;

  RETURN jsonb_build_object(
    'opening_balance_paise', v_opening,
    'inflow_external_paise', v_in_external,
    'inflow_wallet_transfer_paise', v_in_wallet,
    'inflow_total_paise', v_in_external + v_in_wallet,
    'outflow_paise', v_outflow,
    'reversals_net_paise', v_reversals,
    'closing_balance_paise', v_opening + v_in_external + v_in_wallet - v_outflow + v_reversals,
    'pending_approval_paise', v_pending,
    'expected_paise', v_expected,
    'outstanding_paise', v_outstanding,
    'unattributed_legacy_paise', v_unattributed,
    'series', v_series
  );
END
$$;

-- =============================================================================
-- 8. MEMBER PORTAL SCOPED READS & WRITES (PRD 3 MEMBERSHIP-AWARE)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.member_dashboard()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid          uuid := public.current_member_id();
  v_wallet       jsonb;
  v_chit_paid    bigint := 0;
  v_zf_total     bigint := 0;
  v_em_total     bigint := 0;
  v_em_out       bigint := 0;
  v_memberships  jsonb := '{}'::jsonb;
BEGIN
  IF v_mid IS NULL THEN
    RAISE EXCEPTION 'No member profile linked to your account' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_object_agg(f.fund_code, jsonb_build_object(
    'status', coalesce(mfm.status, 'not_enrolled'),
    'effective_date', mfm.effective_date,
    'requested_at', mfm.requested_at,
    'reason', mfm.reason
  ))
  INTO v_memberships
  FROM (VALUES ('chit'), ('wallet'), ('emergency'), ('zythuna')) AS f(fund_code)
  LEFT JOIN public.member_fund_memberships mfm
    ON mfm.member_id = v_mid AND mfm.fund_code = f.fund_code;

  SELECT jsonb_build_object(
    'available_paise', coalesce(w.available_paise, 0),
    'pending_paise',   coalesce(w.pending_paise, 0),
    'locked_paise',    coalesce(w.locked_paise, 0),
    'withdrawn_paise', coalesce(w.withdrawn_paise, 0),
    'wallet_status',   coalesce(w.wallet_status, 'active')
  ) INTO v_wallet
  FROM public.wallet_accounts w WHERE w.member_id = v_mid;

  SELECT coalesce(sum(paid_paise), 0) INTO v_chit_paid
    FROM public.chit_installments WHERE member_id = v_mid;
  SELECT coalesce(sum(amount_paise), 0) INTO v_zf_total
    FROM public.zf_contributions WHERE member_id = v_mid AND status = 'verified';
  SELECT coalesce(sum(tm.amount_paise), 0) INTO v_em_total
    FROM public.transaction_meta tm
    JOIN public.transaction_categories c ON c.id = tm.category_id
   WHERE tm.member_id = v_mid AND tm.status = 'completed' AND c.code = 'EMERGENCY_CONTRIBUTION';
  SELECT coalesce(sum(outstanding_paise), 0) INTO v_em_out
    FROM public.emergency_loans WHERE member_id = v_mid AND status = 'active';

  RETURN jsonb_build_object(
    'member_id', v_mid,
    'fund_memberships', coalesce(v_memberships, '{}'::jsonb),
    'wallet', coalesce(v_wallet, jsonb_build_object(
      'available_paise', 0, 'pending_paise', 0, 'locked_paise', 0,
      'withdrawn_paise', 0, 'wallet_status', 'active'
    )),
    'funds', jsonb_build_object(
      'chit_paid_paise', v_chit_paid,
      'zythuna_total_paise', v_zf_total,
      'emergency_contributed_paise', v_em_total,
      'emergency_outstanding_paise', v_em_out
    ),
    'chit_dues', coalesce((SELECT jsonb_agg(row_to_json(d.*)) FROM public.my_chit_dues() d), '[]'::jsonb),
    'recent_transactions', coalesce((
      SELECT jsonb_agg(row_to_json(t.*)) FROM public.wallet_statement(v_mid, 8) t
    ), '[]'::jsonb),
    'unread_notifications', (
      SELECT count(*) FROM public.notifications n
       WHERE n.read_at IS NULL AND (n.member_id = v_mid OR n.profile_id = auth.uid())
    )
  );
END
$$;

CREATE OR REPLACE FUNCTION public.member_my_chit()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid   uuid := public.current_member_id();
  v_mship jsonb;
BEGIN
  IF v_mid IS NULL THEN RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501'; END IF;

  SELECT jsonb_build_object(
    'status', coalesce(mfm.status, 'not_enrolled'),
    'requested_at', mfm.requested_at,
    'approved_at', mfm.approved_at,
    'effective_date', mfm.effective_date,
    'reason', mfm.reason,
    'terms_accepted', coalesce(mfm.terms_accepted, false)
  ) INTO v_mship
  FROM (VALUES ('chit')) AS f(fund_code)
  LEFT JOIN public.member_fund_memberships mfm
    ON mfm.member_id = v_mid AND mfm.fund_code = f.fund_code;

  RETURN jsonb_build_object(
    'membership', v_mship,
    'groups', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'group_id', g.id, 'name', g.name, 'status', g.status, 'ticket_no', cm.ticket_no,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no,
        'monthly_installment_paise', g.monthly_installment_paise, 'total_cycles', g.total_cycles,
        'pot_paise', g.pot_paise, 'due_day', g.due_day, 'receiver_method', g.receiver_method,
        'next_draw_at', (
          SELECT c.scheduled_draw_at FROM public.chit_cycles c
           WHERE c.group_id = g.id AND c.status IN ('open', 'auction')
           ORDER BY c.cycle_no LIMIT 1
        ),
        'next_cycle_no', (
          SELECT c.cycle_no FROM public.chit_cycles c
           WHERE c.group_id = g.id AND c.status IN ('open', 'auction')
           ORDER BY c.cycle_no LIMIT 1
        )
      ) ORDER BY g.created_at DESC)
      FROM public.chit_members cm
      JOIN public.chit_groups g ON g.id = cm.group_id
      WHERE cm.member_id = v_mid AND g.deleted_at IS NULL
    ), '[]'::jsonb),
    'dues', coalesce((SELECT jsonb_agg(row_to_json(d.*)) FROM public.my_chit_dues() d), '[]'::jsonb),
    'payouts', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', cp.id, 'group_name', g.name, 'cycle_no', c.cycle_no,
        'kind', cp.kind, 'amount_paise', cp.amount_paise, 'settled', cp.transaction_id IS NOT NULL,
        'created_at', cp.created_at
      ) ORDER BY cp.created_at DESC)
      FROM public.chit_payouts cp
      JOIN public.chit_cycles c ON c.id = cp.cycle_id
      JOIN public.chit_groups g ON g.id = c.group_id
      WHERE cp.member_id = v_mid
    ), '[]'::jsonb),
    'recent_draws', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', cd.id, 'group_name', g.name, 'cycle_no', c.cycle_no,
        'method', cd.method, 'winner_name', wm.full_name, 'confirmed_at', cd.confirmed_at
      ) ORDER BY cd.confirmed_at DESC)
      FROM public.chit_draws cd
      JOIN public.chit_cycles c ON c.id = cd.cycle_id
      JOIN public.chit_groups g ON g.id = c.group_id
      JOIN public.chit_members cm ON cm.group_id = g.id AND cm.member_id = v_mid
      JOIN public.members wm ON wm.id = cd.winner_member_id
      WHERE cd.status = 'confirmed'
    ), '[]'::jsonb)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.member_my_emergency()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid   uuid := public.current_member_id();
  v_mship jsonb;
BEGIN
  IF v_mid IS NULL THEN RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501'; END IF;

  SELECT jsonb_build_object(
    'status', coalesce(mfm.status, 'not_enrolled'),
    'requested_at', mfm.requested_at,
    'approved_at', mfm.approved_at,
    'effective_date', mfm.effective_date,
    'reason', mfm.reason
  ) INTO v_mship
  FROM (VALUES ('emergency')) AS f(fund_code)
  LEFT JOIN public.member_fund_memberships mfm
    ON mfm.member_id = v_mid AND mfm.fund_code = f.fund_code;

  RETURN jsonb_build_object(
    'membership', v_mship,
    'eligibility', public.check_emergency_eligibility(v_mid, 100000),
    'reasons', coalesce((SELECT jsonb_agg(jsonb_build_object('code', code, 'name', name) ORDER BY name) FROM public.emergency_reasons WHERE is_active), '[]'::jsonb),
    'requests', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', r.id, 'reference', r.reference, 'reason', er.name,
        'amount_requested_paise', r.amount_requested_paise, 'amount_approved_paise', r.amount_approved_paise,
        'term_months', r.term_months, 'stage', r.stage, 'decision_reason', r.decision_reason, 'created_at', r.created_at
      ) ORDER BY r.created_at DESC)
      FROM public.emergency_requests r
      LEFT JOIN public.emergency_reasons er ON er.code = r.reason_code
      WHERE r.member_id = v_mid
    ), '[]'::jsonb),
    'loans', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', l.id, 'principal_paise', l.principal_paise, 'outstanding_paise', l.outstanding_paise,
        'term_months', l.term_months, 'due_date', l.due_date, 'status', l.status, 'disbursed_at', l.disbursed_at
      ) ORDER BY l.created_at DESC)
      FROM public.emergency_loans l WHERE l.member_id = v_mid
    ), '[]'::jsonb)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.member_my_zythuna()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid   uuid := public.current_member_id();
  v_mship jsonb;
BEGIN
  IF v_mid IS NULL THEN RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501'; END IF;

  SELECT jsonb_build_object(
    'status', coalesce(mfm.status, 'not_enrolled'),
    'requested_at', mfm.requested_at,
    'approved_at', mfm.approved_at,
    'effective_date', mfm.effective_date,
    'reason', mfm.reason
  ) INTO v_mship
  FROM (VALUES ('zythuna')) AS f(fund_code)
  LEFT JOIN public.member_fund_memberships mfm
    ON mfm.member_id = v_mid AND mfm.fund_code = f.fund_code;

  RETURN jsonb_build_object(
    'membership', v_mship,
    'total_contributed_paise', coalesce((SELECT sum(amount_paise) FROM public.zf_contributions WHERE member_id = v_mid AND status = 'verified'), 0),
    'corpus_paise', coalesce((SELECT public.account_balance(id) FROM public.accounts WHERE code = 'FUND-ZYTHUNA'), 0),
    'contributions', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', c.id, 'cycle_month', c.cycle_month, 'amount_paise', c.amount_paise,
        'status', c.status, 'reference', lt.reference, 'created_at', c.created_at
      ) ORDER BY c.cycle_month DESC)
      FROM public.zf_contributions c
      LEFT JOIN public.ledger_transactions lt ON lt.id = c.transaction_id
      WHERE c.member_id = v_mid
    ), '[]'::jsonb),
    'distributions', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', dl.id, 'period_month', d.period_month, 'share_paise', dl.share_paise,
        'status', d.status, 'confirmed_at', d.confirmed_at
      ) ORDER BY d.period_month DESC)
      FROM public.zf_distribution_lines dl
      JOIN public.zf_distributions d ON d.id = dl.distribution_id
      WHERE dl.member_id = v_mid
    ), '[]'::jsonb)
  );
END
$$;

-- Enforce wallet access on member topup, and membership approval on Emergency/Zytuna submissions
CREATE OR REPLACE FUNCTION public.member_submit_topup(
  p_amount_paise    bigint,
  p_method          text DEFAULT 'upi',
  p_external_ref    text DEFAULT NULL,
  p_note            text DEFAULT NULL,
  p_idempotency_key uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid    uuid := public.current_member_id();
  v_status text;
BEGIN
  IF v_mid IS NULL THEN RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501'; END IF;
  SELECT status INTO v_status FROM public.member_fund_memberships WHERE member_id = v_mid AND fund_code = 'wallet';
  IF coalesce(v_status, 'not_enrolled') <> 'approved' THEN
    RAISE EXCEPTION 'Wallet access must be enabled by an administrator before submitting top-ups' USING ERRCODE = '42501';
  END IF;
  RETURN public.member_post_pending_event('WALLET_TOPUP', p_amount_paise, p_method, p_external_ref, p_note, p_idempotency_key, 'wallet', v_mid);
END
$$;

CREATE OR REPLACE FUNCTION public.member_submit_zythuna(
  p_cycle_month     date,
  p_amount_paise    bigint,
  p_method          text DEFAULT 'upi',
  p_external_ref    text DEFAULT NULL,
  p_idempotency_key uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid    uuid := public.current_member_id();
  v_month  date := date_trunc('month', coalesce(p_cycle_month, current_date))::date;
  v_status text;
  v_txn    uuid;
BEGIN
  IF v_mid IS NULL THEN RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501'; END IF;
  SELECT status INTO v_status FROM public.member_fund_memberships WHERE member_id = v_mid AND fund_code = 'zythuna';
  IF coalesce(v_status, 'not_enrolled') <> 'approved' THEN
    RAISE EXCEPTION 'Zytuna Fund participation must be approved before submitting contributions' USING ERRCODE = '42501';
  END IF;

  v_txn := public.member_post_pending_event(
    'ZYTHUNA_CONTRIBUTION', p_amount_paise, p_method, p_external_ref,
    'Zytuna contribution ' || to_char(v_month, 'Mon YYYY'), p_idempotency_key, 'zf_contribution', v_mid
  );
  INSERT INTO public.zf_contributions (member_id, cycle_month, amount_paise, transaction_id, status)
  VALUES (v_mid, v_month, p_amount_paise, v_txn, 'pending')
  ON CONFLICT (member_id, cycle_month) DO UPDATE
    SET amount_paise = excluded.amount_paise, transaction_id = excluded.transaction_id, status = 'pending';
  RETURN v_txn;
END
$$;

CREATE OR REPLACE FUNCTION public.member_submit_emergency(
  p_reason_code  text,
  p_amount_paise bigint,
  p_term_months  integer DEFAULT 12,
  p_note         text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_mid    uuid := public.current_member_id();
  v_status text;
  v_elig   jsonb;
  v_id     uuid;
  v_ref    text;
BEGIN
  IF v_mid IS NULL THEN RAISE EXCEPTION 'Member profile required' USING ERRCODE = '42501'; END IF;
  SELECT status INTO v_status FROM public.member_fund_memberships WHERE member_id = v_mid AND fund_code = 'emergency';
  IF coalesce(v_status, 'not_enrolled') <> 'approved' THEN
    RAISE EXCEPTION 'Emergency Fund participation must be approved before requesting assistance' USING ERRCODE = '42501';
  END IF;
  IF p_amount_paise IS NULL OR p_amount_paise <= 0 THEN RAISE EXCEPTION 'Amount must be positive'; END IF;

  v_elig := public.check_emergency_eligibility(v_mid, p_amount_paise);
  v_ref := public.next_reference('ER');

  INSERT INTO public.emergency_requests (
    reference, member_id, reason_code, amount_requested_paise, term_months, stage, eligibility, note, requested_by
  ) VALUES (
    v_ref, v_mid, p_reason_code, p_amount_paise, greatest(1, least(coalesce(p_term_months, 12), 60)),
    'submitted', v_elig, p_note, auth.uid()
  ) RETURNING id INTO v_id;

  PERFORM public.write_audit('emergency.member_submitted', 'emergency_request', v_id, NULL,
    jsonb_build_object('amount_paise', p_amount_paise, 'reason_code', p_reason_code));
  RETURN v_id;
END
$$;

-- =============================================================================
-- 9. EXPLICIT DEFAULT-DENY GRANTS & POST-UPGRADE ASSERTIONS
-- =============================================================================

REVOKE ALL ON FUNCTION
  public.handle_new_user(),
  public.approve_member(uuid),
  public.member_request_fund_participation(text, boolean, text),
  public.member_request_fund_exit(text, text),
  public.member_set_fund_membership(uuid, text, text, date, text),
  public.bulk_fund_membership_preflight(uuid[], text, text, date),
  public.bulk_fund_membership_execute(uuid[], text, text, date, text, text),
  public.member_list(text, text, integer, integer, boolean, text, text),
  public.member_detail_bundle(uuid),
  public.record_money_event(text, uuid, bigint, text, text, text, uuid, text, uuid, timestamptz),
  public.apply_domain_approval(uuid),
  public.approve_money_event(uuid, text),
  public.reverse_transaction(uuid, text, text),
  public.chit_draft_roster_preview(uuid),
  public.chit_schedule_cycles(uuid),
  public.chit_create_scheme_from_registry(text, bigint, smallint, smallint, text, boolean, smallint, date, text, timestamptz, boolean),
  public.chit_sync_draft_roster(uuid),
  public.chit_activate_group(uuid),
  public.chit_delete_group_preview(uuid[]),
  public.chit_delete_group(uuid, text),
  public.chit_bulk_delete_groups(uuid[], text, text),
  public.chit_record_installment(uuid, text, text, uuid, bigint, timestamptz, text),
  public.chit_eligible_members(uuid),
  public.chit_confirm_draw(uuid),
  public.chit_settle_cycle(uuid, text),
  public.chit_public_draw_view(text),
  public.chit_group_detail(uuid),
  public.kpi_chit(),
  public.chit_flow_summary(uuid, date, date, integer, text),
  public.member_dashboard(),
  public.member_my_chit(),
  public.member_my_emergency(),
  public.member_my_zythuna(),
  public.member_submit_topup(bigint, text, text, text, uuid),
  public.member_submit_zythuna(date, bigint, text, text, uuid),
  public.member_submit_emergency(text, bigint, integer, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.approve_member(uuid),
  public.member_request_fund_participation(text, boolean, text),
  public.member_request_fund_exit(text, text),
  public.member_set_fund_membership(uuid, text, text, date, text),
  public.bulk_fund_membership_preflight(uuid[], text, text, date),
  public.bulk_fund_membership_execute(uuid[], text, text, date, text, text),
  public.member_list(text, text, integer, integer, boolean, text, text),
  public.member_detail_bundle(uuid),
  public.record_money_event(text, uuid, bigint, text, text, text, uuid, text, uuid, timestamptz),
  public.approve_money_event(uuid, text),
  public.reverse_transaction(uuid, text, text),
  public.chit_draft_roster_preview(uuid),
  public.chit_schedule_cycles(uuid),
  public.chit_create_scheme_from_registry(text, bigint, smallint, smallint, text, boolean, smallint, date, text, timestamptz, boolean),
  public.chit_sync_draft_roster(uuid),
  public.chit_activate_group(uuid),
  public.chit_delete_group_preview(uuid[]),
  public.chit_delete_group(uuid, text),
  public.chit_bulk_delete_groups(uuid[], text, text),
  public.chit_record_installment(uuid, text, text, uuid, bigint, timestamptz, text),
  public.chit_eligible_members(uuid),
  public.chit_confirm_draw(uuid),
  public.chit_settle_cycle(uuid, text),
  public.chit_public_draw_view(text),
  public.chit_group_detail(uuid),
  public.kpi_chit(),
  public.chit_flow_summary(uuid, date, date, integer, text),
  public.member_dashboard(),
  public.member_my_chit(),
  public.member_my_emergency(),
  public.member_my_zythuna(),
  public.member_submit_topup(bigint, text, text, text, uuid),
  public.member_submit_zythuna(date, bigint, text, text, uuid),
  public.member_submit_emergency(text, bigint, integer, text)
  TO authenticated;

GRANT EXECUTE ON FUNCTION public.chit_public_draw_view(text) TO anon;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO service_role;

-- Record schema version 3.0.0
INSERT INTO public.schema_versions (version, description, applied_by)
VALUES ('3.0.0', 'PRD 3: Member-level financial participation registry, automatic chit scheme roster, partial/wallet collections, group-scoped settlement, safe delete, reconciled flow summary', auth.uid())
ON CONFLICT (version) DO UPDATE
  SET applied_at = now(), description = excluded.description;

INSERT INTO public.platform_settings (key, value, default_value, description, category)
VALUES ('schema_version', '3.0.0', '3.0.0', 'Installed Zytuna schema version', 'general')
ON CONFLICT (key) DO UPDATE SET value = '3.0.0', updated_at = now();

-- Final post-upgrade integrity assertions (roll back entire upgrade if any fails)
DO $$
DECLARE
  v_overloads text;
  v_unbalanced integer;
  v_fn_def text;
BEGIN
  SELECT string_agg(proname || ' (' || cnt || ')', ', ') INTO v_overloads
  FROM (
    SELECT p.proname, count(*) AS cnt
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname IN (
         'member_list', 'chit_record_installment', 'chit_create_group',
         'bulk_transaction_action', 'chit_eligible_members', 'approve_money_event',
         'record_money_event', 'reverse_transaction'
       )
     GROUP BY p.proname
    HAVING count(*) > 1
  ) o;

  IF v_overloads IS NOT NULL THEN
    RAISE EXCEPTION 'Post-upgrade assertion failed: ambiguous RPC overloads detected: %', v_overloads;
  END IF;

  v_fn_def := pg_get_functiondef('public.approve_money_event(uuid, text)'::regprocedure);
  IF v_fn_def ILIKE '%not like%intake%' OR v_fn_def NOT ILIKE '%memo = ''final''%' THEN
    RAISE EXCEPTION 'Post-upgrade assertion failed: DEF-10 memo=''final'' fix missing in approve_money_event';
  END IF;

  SELECT count(*) INTO v_unbalanced
  FROM (
    SELECT transaction_id FROM public.ledger_entries GROUP BY transaction_id HAVING sum(debit_paise) <> sum(credit_paise)
  ) t;
  IF v_unbalanced > 0 THEN
    RAISE EXCEPTION 'Post-upgrade assertion failed: % unbalanced ledger transaction(s)', v_unbalanced;
  END IF;
END $$;



NOTIFY pgrst, 'reload schema';
COMMIT;
