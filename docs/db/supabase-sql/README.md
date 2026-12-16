# Zytuna Database Installation & PRD 3 Upgrade Guide

## PRD 3 Consolidated Database Strategy (v3.0.0 — Recommended)

| Scenario | File(s) to Run | Notes |
| :--- | :--- | :--- |
| **Fresh empty Supabase DB** | [`00_COMPLETE_SCHEMA.sql`](./00_COMPLETE_SCHEMA.sql) → [`02_DATABASE_VERIFICATION.sql`](./02_DATABASE_VERIFICATION.sql) | **NEVER** run `00_COMPLETE_SCHEMA.sql` against an existing production database (enforced by top-level preflight guard). |
| **Existing database upgrade (after 01–17, with or without 18–27)** | [`01_PRD3_DATABASE_UPGRADE.sql`](./01_PRD3_DATABASE_UPGRADE.sql) → [`02_DATABASE_VERIFICATION.sql`](./02_DATABASE_VERIFICATION.sql) | Single transactional (`BEGIN ... COMMIT`), versioned (`3.0.0`), idempotent upgrade. Consolidates `DEF-01..03`, `DEF-10`, member financial registry, automatic chit roster/cycles, partial/wallet collections, group-scoped payout settlement, safe hard-delete of unused drafts, and reconciled flow reporting. |
| **Staging integration tests (synthetic fixtures)** | [`staging/03_PRD3_STAGING_INTEGRATION_TESTS.sql`](./staging/03_PRD3_STAGING_INTEGRATION_TESTS.sql) | Runs inside `BEGIN; ... ROLLBACK;` on **staging only**; covers PRD 3 Acceptance Tests 1–10. Never execute on production. |

---

# Legacy Modular Installation Order (01–17 Preserved History)

Run these files in the **Supabase SQL Editor**, one complete file at a time, in this exact order. For each file click **New query**, clear the editor, paste the entire file (from its first comment through its last semicolon), then click **Run**. Never paste or run an isolated fragment from the middle of a function.

1. `01_core_categories_requests.sql`
2. `02_wallets_chit_emergency.sql`
3. `03_zythuna_expenses_money_engine.sql`
4. `04_kpis_rls_storage.sql`
5. `05_rls_reads_domain_actions.sql`
6. `06_enable_realtime.sql`
7. `07_api_grants_rls.sql`
8. `08_access_hardening.sql`
9. `09_admins_dynamic.sql`
10. `10_admin_accounts.sql`
11. `11_auth_context_roles_member_flow.sql`
12. `13_chit_schedule_draws_push.sql`
13. `14_dashboard_reports_analytics.sql`
14. `15_notifications_settings_audit.sql`
15. `16_admin_member_scopes.sql`
16. `17_roles_overview.sql`

(`12_data_census.sql` is a read-only check you can run at any time; `dev_seed.sql` is strictly for dev/staging projects.)

Do not append the verification queries to an installation block. Do not run the verification queries until all ten blocks have completed successfully. The `reconcile_ledger()` RPC is created by block 3.

## Block 7 — the 403 fix

Block 7 adds the `GRANT`s PostgREST needs and keeps row visibility with RLS; a read that fails with `42501 permission denied for table ...` (a 403 in the browser) is a missing grant, not a missing policy. Run block 7 after block 6, and re-run it after re-running block 2 because `create or replace view` resets the wallet view's `security_invoker` option.

Block 7 is deliberately open: `select` on every table and `execute` on every function for every signed-in user. It is correct only while RLS is right on every table and every `SECURITY DEFINER` function validates the caller.

## Block 8 — access hardening (runs before block 9)

Block 8 turns block 7's blanket grants into explicit allow-lists:

- one `select` grant per table, each line naming the table, who reads it and the policy that filters rows;
- one `execute` grant per public RPC, grouped by purpose;
- internal helpers (`post_leg`, `post_routed_legs`, `ensure_member_wallet`, `account_balance`, `wallet_account`, `account_for_kind`, `next_reference`, `setting`, `required_approvals_for`, `write_audit`, …) are closed to the browser. They still work inside `SECURITY DEFINER` functions;
- default privileges are revoked, so a **new table or function is unreachable until it is added to block 8 on purpose**;
- missing caller checks are added to `approval_queue`, `series_inflow_outflow`, `wallet_statement` and `check_emergency_eligibility`.

Re-run block 8 after re-running **any** earlier block. Blocks 2, 4 and 5 redefine objects that block 8 replaced or restricted (wallet view, approval queue, money series, statement). Block 8 ends with a `WARNING` that lists any table without an API read grant — that warning means a migration added a table and nobody gave it an access decision yet.

**Re-run 08, then 09, then 10 whenever you re-run 08.** Block 9 adds `permission_catalog`, `admin_permissions` and `admin_invitations` with their own grants and RPCs, and block 10 adds account creation; block 8's default-deny would otherwise leave the new objects unreachable.

## Block 9 — Admins page (runs before block 10)

Block 9 is the database half of the Super Admin › Admins page:

- `profiles` gains `email`, `status` (`invited` / `active` / `suspended`), `avatar_url`, `suspended_at`, `suspended_reason`, `last_seen_at`;
- `permission_catalog` is one controlled list of `module.action` keys; `admin_permissions` and `role_permissions` both reference it, so a typo cannot become a permission;
- `admin_permissions` is authoritative for role `admin`; `role_permissions` rows for `admin` are only the default template for invitations and promotions. Existing admins are backfilled from that template when block 9 runs, so nobody loses access on install;
- `admin_invitations` exists for a future email-invite flow, but the page does not use it and block 10 closes its RPCs;
- `current_role_name()` now returns `member` unless the profile is `active`, so suspending someone closes every existing RLS policy on their next request;
- a trigger refuses to delete or demote the last Super Admin;
- every write RPC calls `assert_super_admin()` and writes one `audit_logs` row.

### What block 9 deliberately does not do

- **No separate `user_roles` table.** `profiles.role` remains the single role store, because every policy in blocks 4, 5 and 7 already reads it through `current_role_name()`. A second table would let the two disagree.
- **No email delivery.** Block 10 ends the invitation flow entirely: accounts are created directly.
- **No Supabase Auth ban on suspend.** The database stops all reads and writes immediately. The optional `set-user-ban` Edge Function is documented, not shipped, because it cannot be deployed from this repo.
- **No Realtime subscription and no CSV export.** Both are PRD priority P2; the list refreshes on demand and after every mutation.

### Verification for block 9

```sql
-- as a Super Admin
select * from public.admin_list();
select public.admin_stats();
select * from public.admin_permission_catalog() limit 5;

-- as an admin who is not a Super Admin: expect 42501
select * from public.admin_list();

-- self-protection: expect an error
select public.admin_set_status(auth.uid(), 'suspended', 'test');

-- every admin action must leave exactly one audit row
select action, actor_id, entity_type, created_at
  from public.audit_logs
 where action like 'admin.%'
 order by created_at desc
 limit 10;
```

## Block 10 — creating admin accounts (always last)

The Admins page creates accounts instead of inviting them: email, name, temporary
password and permissions, and the account can sign in immediately.

Creating an Auth user normally needs the service-role key or the Admin API, and the
service-role key must never reach the browser. `admin_create_account()` therefore
does the whole job inside Postgres, in one transaction, as a Super Admin only:

1. `assert_super_admin()`;
2. insert the `auth.users` row with a bcrypt password (`pgcrypto`, cost 10) and a
   confirmed email, reusing the `instance_id` already used by the project;
3. insert the matching `auth.identities` row for the `email` provider;
4. upsert `public.profiles` as `admin` / `active` and replace `admin_permissions`;
5. write one `audit_logs` row (`admin.create_account`).

Block 10 also **revokes** the block 9 invitation RPCs (`admin_invite`,
`admin_revoke_invitation`, `admin_resend_invitation`, `admin_pending_invitations`,
`accept_admin_invitation`) because nothing calls them any more. The tables stay, so
the flow can be re-granted if email invitations ever come back. Prefer
`docs/edge-functions/optional-functions.md` if you would rather use Supabase's Admin API.

**Trade-off, stated plainly:** writing to `auth.users` from SQL is not the
officially recommended path (supabase-js `auth.admin.createUser` is). It is what
keeps the service-role key out of the browser and avoids a deploy step. If a
version of GoTrue rejects the insert, the function fails loudly and rolls back —
no half-created account — and the Admin API path in the Edge Function doc is the
fallback.

### Verification for block 10

```sql
-- as a Super Admin, with a throwaway password
select public.admin_create_account(
  'test.admin@example.com', 'Test Admin', 'Temp-Passw0rd-123',
  array['members.view', 'reports.view']
);

select id, email, email_confirmed_at, aud, role, left(encrypted_password, 7)
  from auth.users where lower(email) = 'test.admin@example.com';
-- expect email_confirmed_at set and left(...) = '$2a$10$'

-- sign in as that account, then clean up
delete from auth.users where lower(email) = 'test.admin@example.com';
```

## Verification

```sql
select public.reconcile_ledger();
select public.kpi_transactions('today');
select public.kpi_wallets();
select public.kpi_approvals();
select grantee, privilege_type
  from information_schema.role_table_grants
 where table_schema = 'public' and table_name = 'chit_groups'
 order by grantee, privilege_type;

-- expect zero rows: anon must have no table grants
select table_name, privilege_type
  from information_schema.role_table_grants
 where table_schema = 'public' and grantee = 'anon';

-- expect 46 rows: 42 tables + the wallet_accounts view + the 3 tables from block 9
select count(*) as readable_relations
  from information_schema.role_table_grants
 where table_schema = 'public'
   and grantee = 'authenticated'
   and privilege_type = 'SELECT';
```

## First Super Admin

For production, create the first user under **Authentication → Users**, then set that user as the Super Admin from the SQL Editor.

First copy the real UUID — never paste the placeholder text, because Postgres cannot cast it to `uuid` (error `22P02`):

```sql
select id, email, created_at from auth.users order by created_at;
```

Then paste that UUID into the insert:

```sql
insert into public.profiles (id, role, full_name)
values ('00000000-0000-0000-0000-000000000000', 'super_admin', 'Super Admin')
on conflict (id) do update
set role = excluded.role,
    full_name = excluded.full_name;
```

Replace the zeroed UUID with the `id` from the first query. The insert fails with a foreign-key error if the user does not exist in **Authentication → Users**.

Run this **after** block 9, so the `email` and `status` columns exist:

```sql
insert into public.profiles (id, role, full_name, email, status)
select u.id, 'super_admin', 'Super Admin', u.email, 'active'
  from auth.users u
 where u.email = 'you@example.com'
on conflict (id) do update
set role = 'super_admin',
    status = 'active',
    email = excluded.email;
```

The `protect_last_super_admin` trigger from block 9 refuses any later attempt to delete or demote the only Super Admin.

## Writing money

Use the security-definer RPC functions (for example `record_money_event`, `chit_record_installment`, `zf_record_contribution`, `emergency_disburse`, and `expense_pay`) from the app to record money. Do not insert/update/delete ledger tables directly; block 8 removes those grants from `authenticated` entirely.

## Super Admin & Finance v2 Upgrade Sequence (`18`–`23`)

After running base blocks `01`–`17`, inspect your live schema first with read-only preflight `00_read_only_preflight.sql`, take a verified database backup, and execute the v2 additive migrations sequentially (full file per run) on staging first, then production:

1. `00_read_only_preflight.sql` — Read-only schema, privilege, chit commission, and ledger balance check.
2. `18_upgrade_foundation.sql` — Schema foundations (`custom_finance`, `chit_groups.description`, `chit_cycles.scheduled_draw_at`), `'hybrid'` receiver method allowance, zero-commission new-chit trigger guard, and initial staged Finance category helpers.
3. `19_people_roles_bulk.sql` — All-16-module permission catalog expansion, idempotent `bulk_operation_batches` table, concurrent `protect_last_super_admin` lock, custom role templates CRUD, member archive/restore/unused-delete & preflight/execute bulk RPCs, admin lifecycle & bulk RPCs.
4. `20_finance_categories_transactions.sql` — Shared advisory lock discipline between Finance categories and `record_money_event`/`approve_money_event`, member-required enforcement, category edit/activation/bulk RPCs, `transaction_detail`, `cancel_pending_transaction`, and safe `bulk_transaction_action`.
5. `21_chit_upgrade_draws.sql` — Zero-commission enforced `chit_create_group` (`hybrid`/`spin`/`manual`), `chit_edit_group`, `chit_activate_group`, pre-activation `chit_remove_member`, `chit_archive_group`, eligibility & Cycle/Actor-scoped draw replay fix, provisional manual receiver selection + repeat-winner guard, `chit_confirm_draw`, maker-checker `chit_settle_cycle`, `chit_draw_links` & `chit_public_draw_view` sanitized read projection, `chit_bulk_enroll_members`, and `chit_bulk_group_action`.
6. `22_remaining_modules_bulk.sql` — Emergency draft/cancel/bulk RPCs, Zytuna safe cancel/bulk RPCs, Expense draft CRUD/cancel/bulk RPCs, Wallets bulk freeze/unfreeze, Approvals bulk reject (with bulk approve disabled), `notification_campaigns` draft/schedule/dispatch/cancel/delete, `saved_views` CRUD, categorized settings with approved-default reset.
7. `23_verify_all.sql` — Read-only verification of RLS, policies, expected vs unexpected `anon`/`authenticated` grants (`DEF-01`), `approve_money_event` `DEF-10` fix presence, trigger presence, and zero unbalanced ledger transactions.
8. `25_fix_approval_ledger_posting.sql` — **Critical `DEF-10` Hotfix**: fixes `approve_money_event` final-posting detection (`memo = 'final'`) so exact `'intake'` postings never skip `'final'` ledger legs on approved inflows (`WALLET_TOPUP`, `WALLET_WITHDRAWAL`, `CHIT_INSTALLMENT`, `EMERGENCY_CONTRIBUTION`, `EMERGENCY_REPAYMENT`, `ZYTHUNA_CONTRIBUTION`), and installs `audit_completed_missing_final_legs()`.
9. `26_reconcile_missing_final_postings_report.sql` — Read-only diagnostic report listing current fund balances and any completed transactions missing `memo = 'final'` entries.
10. `27_remediate_missing_final_postings.sql` — Installs audited `remediate_missing_final_postings(uuid[], text)` (does **not** run backfill automatically; owner reviews report `26` and passes approved transaction IDs explicitly).
11. `24_staging_integration_tests.sql` — **Staging only** (`BEGIN ... ROLLBACK`): automated SQL assertions for `DEF-02`, `DEF-03`, `DEF-04`, `DEF-10` (+₹1,000 `FUND-CHIT` delta, approval retry idempotency, `WALLET_TOPUP`, and `CHIT_PRIZE_PAYOUT` wallet settlement).

See [ROLLBACK_AND_VERIFY.md](./ROLLBACK_AND_VERIFY.md) for backup and additive rollback procedures.
