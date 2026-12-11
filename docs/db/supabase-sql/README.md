# Supabase installation order

Run these files in the **Supabase SQL Editor**, one complete file at a time, in this exact order. For each file click **New query**, clear the editor, paste the entire file (from its first comment through its last semicolon), then click **Run**. Never paste or run an isolated fragment from the middle of a function.

1. `01_core_categories_requests.sql`
2. `02_wallets_chit_emergency.sql`
3. `03_zythuna_expenses_money_engine.sql`
4. `04_kpis_rls_storage.sql`
5. `05_rls_reads_domain_actions.sql`
6. `06_enable_realtime.sql`
7. `07_api_grants_rls.sql`

Do not append the verification queries to an installation block. Do not run the verification queries until all seven blocks have completed successfully. The `reconcile_ledger()` RPC is created by block 3.

Block 7 is the API access fix. It adds the `GRANT`s PostgREST needs and keeps row visibility with RLS; a read that fails with `42501 permission denied for table ...` (a 403 in the browser) is a missing grant, not a missing policy. Run block 7 last, and re-run it after re-running block 2 because `create or replace view` resets the wallet view's `security_invoker` option.

After all blocks succeed, run:

```sql
select public.reconcile_ledger();
select public.kpi_transactions('today');
select public.kpi_wallets();
select public.kpi_approvals();
select grantee, privilege_type
  from information_schema.role_table_grants
 where table_schema = 'public' and table_name = 'chit_groups'
 order by grantee, privilege_type;
```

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

Use the security-definer RPC functions (for example `record_money_event`, `chit_record_installment`, `zf_record_contribution`, `emergency_disburse`, and `expense_pay`) from the app to record money. Do not insert/update/delete ledger tables directly.
