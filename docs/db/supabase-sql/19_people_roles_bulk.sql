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

BEGIN;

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

NOTIFY pgrst, 'reload schema';

COMMIT;
