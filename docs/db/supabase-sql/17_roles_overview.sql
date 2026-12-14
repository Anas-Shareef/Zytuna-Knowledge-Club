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

notify pgrst, 'reload schema';
