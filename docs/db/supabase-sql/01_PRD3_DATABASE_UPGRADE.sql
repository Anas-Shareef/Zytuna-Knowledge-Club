-- =============================================================================
-- 01_PRD3_DATABASE_UPGRADE.sql
-- Zytuna Knowledge Club — PRD 3 Consolidated Database Upgrade (v3.0.0)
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

BEGIN;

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
  ('chit_default_installment_paise', '50000', '50000', 'Default monthly chit installment in paise (₹500)', 'chit'),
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
    RAISE EXCEPTION 'Please review and accept the Chit Fund terms (₹500/month, due 24th IST, 0%% commission) before requesting participation' USING ERRCODE = '22023';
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
         c.name || ' · ' || (v_meta.amount_paise / 100)::text || ' INR', 'success'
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
    RAISE EXCEPTION 'Roster has % active member(s) but scheme slots are % — sync draft roster or fill remaining slots first',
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
      eligible := false; reason := 'Already archived — historical records remain read-only';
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
      format('%s · Cycle %s %s', v_group.name, v_cycle.cycle_no, v_payout.kind),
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
