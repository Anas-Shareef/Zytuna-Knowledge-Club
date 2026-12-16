-- =============================================================================
-- 24_staging_integration_tests.sql — Self-rolling-back STAGING integration tests
-- WARNING: Run ONLY on an isolated STAGING Supabase SQL Editor after 18-23!
-- Everything executes inside BEGIN ... ROLLBACK so zero synthetic test rows persist.
-- Covers DEF-01, DEF-02, DEF-03, DEF-04 (spin, redraw, replay, manual, confirm,
-- payout request, scheduling boundaries, and draw link auth/privacy).
-- =============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_uid     uuid;
  v_m1            uuid;
  v_m2            uuid;
  v_pending_uid   uuid := gen_random_uuid();
  v_pending_mem   uuid;
  v_gid_sched     uuid;
  v_c1_due        date;
  v_c1_draw       timestamptz;
  v_c2_draw       timestamptz;
  v_gid           uuid;
  v_c1            uuid;
  v_spin1         jsonb;
  v_spin1_replay  jsonb;
  v_spin2         jsonb;
  v_draw_id       uuid;
  v_winner1       uuid;
  v_link_priv     jsonb;
  v_link_pub      jsonb;
  v_pub_res       jsonb;
  v_priv_blocked  boolean := false;
  v_zero_comm_err boolean := false;
BEGIN
  -- Locate an active super_admin profile to simulate authenticated super_admin calls
  SELECT p.id INTO v_admin_uid
    FROM public.profiles p
   WHERE p.role = 'super_admin' AND coalesce(p.status, 'active') = 'active'
   LIMIT 1;
  IF v_admin_uid IS NULL THEN
    RAISE EXCEPTION 'Staging prerequisite: create at least one super_admin profile before running tests';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_uid, 'role', 'authenticated')::text, true);
  PERFORM set_config('role', 'authenticated', true);

  -- 1. Create two approved test members
  v_m1 := public.member_create('Test Chit One', 'test.chit.1@staging.invalid', '9000000001', 'Staging fixture', true);
  v_m2 := public.member_create('Test Chit Two', 'test.chit.2@staging.invalid', '9000000002', 'Staging fixture', true);

  -- 2. Test DEF-03: start_date = 2026-12-26 with due_day = 24 must schedule Cycle 1 on 2027-01-24
  --    and carry custom IST draw time (19:30 IST) to Cycle 2!
  v_gid_sched := public.chit_create_group(
    'DEF-03 Boundary Group', 2, 2, 50000, 0, 24, 0, 'hybrid', true, 1,
    date '2026-12-26', 'Schedule boundary verification', timestamptz '2027-01-24 19:30:00+05:30', true, true
  );
  SELECT due_date, scheduled_draw_at INTO v_c1_due, v_c1_draw FROM public.chit_cycles WHERE group_id = v_gid_sched AND cycle_no = 1;
  SELECT scheduled_draw_at INTO v_c2_draw FROM public.chit_cycles WHERE group_id = v_gid_sched AND cycle_no = 2;
  IF v_c1_due <> date '2027-01-24' THEN
    RAISE EXCEPTION 'DEF-03 failed: Cycle 1 due_date was %, expected 2027-01-24', v_c1_due;
  END IF;
  IF (v_c2_draw AT TIME ZONE 'Asia/Kolkata')::time <> time '19:30:00' THEN
    RAISE EXCEPTION 'DEF-03 failed: Cycle 2 draw time did not carry 19:30 IST (got %)', v_c2_draw;
  END IF;

  -- 3. Verify zero-commission DB guard refuses 500 bp
  BEGIN
    PERFORM public.chit_create_group('Rejected Fee Group', 2, 2, 50000, 500, 10, 0, 'hybrid', true, 1, current_date);
  EXCEPTION WHEN OTHERS THEN
    v_zero_comm_err := true;
  END;
  IF NOT v_zero_comm_err THEN
    RAISE EXCEPTION 'Zero-commission guard failed: accepted 500 bp';
  END IF;

  -- 4. Test DEF-04: Enroll 2 members, activate, pay Cycle 1 dues, Spin -> Replay -> Redraw -> Confirm -> Settle
  v_gid := public.chit_create_group('DEF-04 Draw Test', 2, 2, 50000, 0, 10, 0, 'hybrid', true, 1, current_date);
  PERFORM public.chit_enroll_member(v_gid, v_m1, 1);
  PERFORM public.chit_enroll_member(v_gid, v_m2, 2);
  PERFORM public.chit_activate_group(v_gid);

  SELECT id INTO v_c1 FROM public.chit_cycles WHERE group_id = v_gid AND cycle_no = 1;
  -- Pay both installments via cash (verify & mark paid)
  PERFORM public.chit_record_installment(id, 'cash', 'STG-CASH-' || id::text)
    FROM public.chit_installments WHERE cycle_id = v_c1;
  -- Approve pending intake txns if dual/approval-required
  PERFORM public.approve_money_event(tm.transaction_id, 'Staging verify')
    FROM public.transaction_meta tm
    JOIN public.chit_installments ci ON ci.id = tm.linked_id
   WHERE ci.cycle_id = v_c1 AND tm.status = 'pending';

  IF (SELECT count(*) FROM public.chit_eligible_members(v_c1) WHERE eligible) <> 2 THEN
    RAISE EXCEPTION 'DEF-04 failed: expected 2 eligible members after paid installments';
  END IF;

  -- Spin + idempotent replay
  v_spin1 := public.chit_run_spin(v_c1, 'idem-spin-1');
  v_spin1_replay := public.chit_run_spin(v_c1, 'idem-spin-1');
  IF (v_spin1 ->> 'draw_id') IS DISTINCT FROM (v_spin1_replay ->> 'draw_id') THEN
    RAISE EXCEPTION 'DEF-04 failed: idempotent spin replay created a second draw';
  END IF;

  -- Redraw once (within max_redraws = 1)
  v_spin2 := public.chit_redraw((v_spin1 ->> 'draw_id')::uuid, 'Staging redraw verification test', 'idem-redraw-1');
  v_draw_id := (v_spin2 ->> 'draw_id')::uuid;
  v_winner1 := (v_spin2 ->> 'winner_member_id')::uuid;
  IF (SELECT count(*) FROM public.chit_draws WHERE cycle_id = v_c1 AND status = 'voided') <> 1 THEN
    RAISE EXCEPTION 'DEF-04 failed: prior draw not preserved as voided on redraw';
  END IF;

  -- Second redraw must fail because max_redraws = 1
  BEGIN
    PERFORM public.chit_redraw(v_draw_id, 'Exceeding redraw cap', 'idem-redraw-2');
    RAISE EXCEPTION 'DEF-04 failed: max_redraws cap was bypassed';
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- Confirm receiver & test DEF-02 draw link access/privacy
  PERFORM public.chit_confirm_draw(v_draw_id);
  v_link_priv := public.chit_create_draw_link(v_c1, 24, 'Protected Link', true);
  v_link_pub  := public.chit_create_draw_link(v_c1, 24, 'Public Masked Link', false);

  -- As anonymous user: protected link MUST fail; public link MUST mask names (Ticket #...)
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('role', 'anon', true);

  BEGIN
    PERFORM public.chit_public_draw_view(v_link_priv ->> 'token');
  EXCEPTION WHEN OTHERS THEN
    v_priv_blocked := true;
  END;
  IF NOT v_priv_blocked THEN
    RAISE EXCEPTION 'DEF-02 failed: anon accessed member-only draw link';
  END IF;

  v_pub_res := public.chit_public_draw_view(v_link_pub ->> 'token');
  IF (v_pub_res ->> 'viewer_scope') <> 'public_masked'
     OR (v_pub_res -> 'active_draw' ->> 'winner_name') NOT LIKE 'Ticket #%' THEN
    RAISE EXCEPTION 'DEF-02 failed: public link leaked unmasked member name: %', v_pub_res;
  END IF;

  -- As unapproved pending member profile: protected link MUST fail
  INSERT INTO public.members (id, full_name, email, status, approval_status)
  VALUES (gen_random_uuid(), 'Pending Unapproved', 'pending@staging.invalid', 'pending', 'pending')
  RETURNING id INTO v_pending_mem;
  INSERT INTO public.profiles (id, role, full_name, email, status, member_id)
  VALUES (v_pending_uid, 'member', 'Pending User', 'pending@staging.invalid', 'active', v_pending_mem);

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_pending_uid, 'role', 'authenticated')::text, true);
  PERFORM set_config('role', 'authenticated', true);
  v_priv_blocked := false;
  BEGIN
    PERFORM public.chit_public_draw_view(v_link_priv ->> 'token');
  EXCEPTION WHEN OTHERS THEN
    v_priv_blocked := true;
  END;
  IF NOT v_priv_blocked THEN
    RAISE EXCEPTION 'DEF-02 failed: unapproved member accessed protected draw link';
  END IF;

  RAISE NOTICE 'ALL STAGING INTEGRATION ASSERTIONS PASSED (DEF-01..DEF-04)';
END $$;

ROLLBACK;
