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

notify pgrst, 'reload schema';

-- G. Bootstrap the first Super Admin (edit the email, run once, keep commented otherwise)
-- update public.profiles set role = 'super_admin', status = 'active' where email = 'YOU@EXAMPLE.COM';
