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
