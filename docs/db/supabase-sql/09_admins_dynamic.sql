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
