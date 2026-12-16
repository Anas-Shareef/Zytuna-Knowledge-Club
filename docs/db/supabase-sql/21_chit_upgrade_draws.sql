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

BEGIN;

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

NOTIFY pgrst, 'reload schema';

COMMIT;
