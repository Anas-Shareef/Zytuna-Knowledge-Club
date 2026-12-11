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
