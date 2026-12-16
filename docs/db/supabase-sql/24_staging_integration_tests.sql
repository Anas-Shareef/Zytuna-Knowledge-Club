-- =============================================================================
-- 24_staging_integration_tests.sql — Self-rolling-back STAGING integration tests
-- WARNING: Run ONLY on an isolated STAGING Supabase SQL Editor AFTER 18-23!
-- Everything runs inside BEGIN ... ROLLBACK so zero synthetic test rows persist.
-- All RPC arguments use explicit exact parameter types matching DB definitions.
-- Every negative test asserts specific SQLSTATE + SQLERRM so unrelated errors
-- (such as 42883 undefined_function) cannot falsely pass.
-- =============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_uid        uuid;
  v_m1               uuid;
  v_m2               uuid;
  v_pending_uid      uuid := gen_random_uuid();
  v_gid_sched        uuid;
  v_c1_due           date;
  v_c1_draw          timestamptz;
  v_c2_draw          timestamptz;
  v_gid              uuid;
  v_c1               uuid;
  v_c2               uuid;
  v_inst             record;
  v_txn              uuid;
  v_spin1            jsonb;
  v_spin1_replay     jsonb;
  v_spin2            jsonb;
  v_draw_id          uuid;
  v_winner1          uuid;
  v_remaining        uuid;
  v_manual_res       jsonb;
  v_settle_res       jsonb;
  v_reconcile_res    jsonb;
  v_link_priv        jsonb;
  v_link_pub         jsonb;
  v_pub_res          jsonb;
  v_zero_comm_err    boolean := false;
  v_redraw_cap_err   boolean := false;
  v_repeat_win_err   boolean := false;
  v_anon_priv_err    boolean := false;
  v_pending_priv_err boolean := false;
BEGIN
  -- Locate an active super_admin profile to simulate authenticated super_admin calls
  SELECT p.id INTO v_admin_uid
    FROM public.profiles p
   WHERE p.role = 'super_admin' AND coalesce(p.status, 'active') = 'active'
   LIMIT 1;
  IF v_admin_uid IS NULL THEN
    RAISE EXCEPTION 'Staging prerequisite missing: create at least one active super_admin profile';
  END IF;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_uid, 'role', 'authenticated')::text, true);
  PERFORM set_config('role', 'authenticated', true);

  -- 1. Create two approved test members: member_create(text, text, text, text, boolean)
  v_m1 := public.member_create(
    'Test Chit One'::text,
    'test.chit.1@staging.invalid'::text,
    '9000000001'::text,
    'Staging fixture'::text,
    true::boolean
  );
  v_m2 := public.member_create(
    'Test Chit Two'::text,
    'test.chit.2@staging.invalid'::text,
    '9000000002'::text,
    'Staging fixture'::text,
    true::boolean
  );

  -- 2. Test DEF-03: start_date = 2026-12-26 with due_day = 24::smallint -> Cycle 1 = 2027-01-24
  --    and carry custom IST draw time (19:30 IST) to Cycle 2.
  v_gid_sched := public.chit_create_group(
    'DEF-03 Boundary Group'::text,
    2::integer,
    2::integer,
    50000::bigint,
    0::integer,
    24::smallint,
    0::smallint,
    'hybrid'::text,
    true::boolean,
    1::smallint,
    date '2026-12-26',
    'Schedule boundary verification'::text,
    timestamptz '2027-01-24 19:30:00+05:30',
    true::boolean,
    true::boolean
  );

  SELECT due_date, scheduled_draw_at INTO v_c1_due, v_c1_draw
    FROM public.chit_cycles WHERE group_id = v_gid_sched AND cycle_no = 1;
  SELECT scheduled_draw_at INTO v_c2_draw
    FROM public.chit_cycles WHERE group_id = v_gid_sched AND cycle_no = 2;

  IF v_c1_due <> date '2027-01-24' THEN
    RAISE EXCEPTION 'DEF-03 failed: Cycle 1 due_date was %, expected 2027-01-24', v_c1_due;
  END IF;
  IF (v_c2_draw AT TIME ZONE 'Asia/Kolkata')::time <> time '19:30:00' THEN
    RAISE EXCEPTION 'DEF-03 failed: Cycle 2 draw time did not carry 19:30 IST (got %)', v_c2_draw;
  END IF;

  -- 3. Negative test: Zero-commission DB guard MUST raise SQLSTATE 23514 specifically about zero commission
  BEGIN
    PERFORM public.chit_create_group(
      'Rejected Fee Group'::text,
      2::integer,
      2::integer,
      50000::bigint,
      500::integer,
      10::smallint,
      0::smallint,
      'hybrid'::text,
      true::boolean,
      1::smallint,
      current_date,
      NULL::text,
      NULL::timestamptz,
      true::boolean,
      true::boolean
    );
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM NOT ILIKE '%zero commission%' THEN
      RAISE EXCEPTION 'Unexpected check_violation in commission test: %', SQLERRM;
    END IF;
    v_zero_comm_err := true;
  END;
  IF NOT v_zero_comm_err THEN
    RAISE EXCEPTION 'Zero-commission guard failed: 500 bp group was accepted';
  END IF;

  -- 4. DEF-04 Full Chit Lifecycle Test (Cycle 1 Spin/Replay/Redraw/Confirm/Settle + Cycle 2 Manual Provisional)
  v_gid := public.chit_create_group(
    'DEF-04 Draw Test'::text,
    2::integer,
    2::integer,
    50000::bigint,
    0::integer,
    10::smallint,
    0::smallint,
    'hybrid'::text,
    true::boolean,
    1::smallint,
    current_date,
    'Staging lifecycle verification'::text,
    NULL::timestamptz,
    true::boolean,
    true::boolean
  );
  PERFORM public.chit_enroll_member(v_gid::uuid, v_m1::uuid, 1::integer);
  PERFORM public.chit_enroll_member(v_gid::uuid, v_m2::uuid, 2::integer);
  PERFORM public.chit_activate_group(v_gid::uuid);

  SELECT id INTO v_c1 FROM public.chit_cycles WHERE group_id = v_gid AND cycle_no = 1;
  SELECT id INTO v_c2 FROM public.chit_cycles WHERE group_id = v_gid AND cycle_no = 2;

  -- Pay Cycle 1 dues via cash (exact 4-arg chit_record_installment)
  FOR v_inst IN SELECT id FROM public.chit_installments WHERE cycle_id = v_c1 ORDER BY id LOOP
    PERFORM public.chit_record_installment(
      v_inst.id::uuid,
      'cash'::text,
      ('STG-CASH-' || v_inst.id::text)::text,
      gen_random_uuid()
    );
  END LOOP;

  -- Approve any pending external intake txns: approve_money_event(uuid, text)
  FOR v_txn IN
    SELECT tm.transaction_id
      FROM public.transaction_meta tm
      JOIN public.chit_installments ci ON ci.id = tm.linked_id
     WHERE ci.cycle_id = v_c1 AND tm.status = 'pending'
     ORDER BY tm.created_at
  LOOP
    PERFORM public.approve_money_event(v_txn::uuid, 'Staging verify'::text);
  END LOOP;

  IF (SELECT count(*) FROM public.chit_eligible_members(v_c1::uuid) WHERE eligible) <> 2 THEN
    RAISE EXCEPTION 'DEF-04 failed: expected 2 eligible members after paid installments';
  END IF;

  -- Spin + idempotent replay
  v_spin1 := public.chit_run_spin(v_c1::uuid, 'idem-spin-1'::text);
  v_spin1_replay := public.chit_run_spin(v_c1::uuid, 'idem-spin-1'::text);
  IF (v_spin1 ->> 'draw_id') IS DISTINCT FROM (v_spin1_replay ->> 'draw_id') THEN
    RAISE EXCEPTION 'DEF-04 failed: idempotent spin replay created a second draw';
  END IF;

  -- Redraw once (within max_redraws = 1)
  v_spin2 := public.chit_redraw(
    (v_spin1 ->> 'draw_id')::uuid,
    'Staging redraw verification test'::text,
    'idem-redraw-1'::text
  );
  v_draw_id := (v_spin2 ->> 'draw_id')::uuid;
  v_winner1 := (v_spin2 ->> 'winner_member_id')::uuid;
  v_remaining := CASE WHEN v_winner1 = v_m1 THEN v_m2 ELSE v_m1 END;

  IF (SELECT count(*) FROM public.chit_draws WHERE cycle_id = v_c1 AND status = 'voided') <> 1 THEN
    RAISE EXCEPTION 'DEF-04 failed: prior draw not preserved as voided on redraw';
  END IF;

  -- Negative test: second redraw MUST fail with 23514 ('Redraw limit%')
  BEGIN
    PERFORM public.chit_redraw(v_draw_id::uuid, 'Exceeding redraw cap'::text, 'idem-redraw-2'::text);
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM NOT ILIKE '%Redraw limit%' THEN
      RAISE EXCEPTION 'Unexpected check_violation in redraw cap test: %', SQLERRM;
    END IF;
    v_redraw_cap_err := true;
  END;
  IF NOT v_redraw_cap_err THEN
    RAISE EXCEPTION 'DEF-04 failed: max_redraws cap was bypassed';
  END IF;

  -- Confirm Cycle 1 winner & request payout via wallet: chit_settle_cycle(uuid, text)
  PERFORM public.chit_confirm_draw(v_draw_id::uuid);
  v_settle_res := public.chit_settle_cycle(v_c1::uuid, 'wallet'::text);
  IF coalesce((v_settle_res ->> 'lines')::integer, 0) <> 1 THEN
    RAISE EXCEPTION 'DEF-04 failed: expected 1 payout line from chit_settle_cycle, got %', v_settle_res;
  END IF;

  -- Cycle 2: generate dues, pay & approve, verify repeat winner blocked even with override, test provisional manual select
  PERFORM public.chit_generate_cycle_dues(v_gid::uuid, v_c2::uuid);
  FOR v_inst IN SELECT id FROM public.chit_installments WHERE cycle_id = v_c2 ORDER BY id LOOP
    PERFORM public.chit_record_installment(
      v_inst.id::uuid,
      'cash'::text,
      ('STG-CASH2-' || v_inst.id::text)::text,
      gen_random_uuid()
    );
  END LOOP;
  FOR v_txn IN
    SELECT tm.transaction_id
      FROM public.transaction_meta tm
      JOIN public.chit_installments ci ON ci.id = tm.linked_id
     WHERE ci.cycle_id = v_c2 AND tm.status = 'pending'
     ORDER BY tm.created_at
  LOOP
    PERFORM public.approve_money_event(v_txn::uuid, 'Staging cycle 2 verify'::text);
  END LOOP;

  BEGIN
    PERFORM public.chit_select_receiver_manual(
      v_c2::uuid,
      v_winner1::uuid,
      'Attempting illegal repeat winner override'::text,
      true::boolean
    );
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM NOT ILIKE '%already received%' THEN
      RAISE EXCEPTION 'Unexpected check_violation in repeat winner guard test: %', SQLERRM;
    END IF;
    v_repeat_win_err := true;
  END;
  IF NOT v_repeat_win_err THEN
    RAISE EXCEPTION 'Repeat-winner protection failed in manual selection';
  END IF;

  v_manual_res := public.chit_select_receiver_manual(
    v_c2::uuid,
    v_remaining::uuid,
    'Cycle 2 valid provisional manual selection'::text,
    false::boolean
  );
  IF (v_manual_res ->> 'status') IS DISTINCT FROM 'drawn' THEN
    RAISE EXCEPTION 'Manual selection must create provisional drawn status (got %)', v_manual_res;
  END IF;
  PERFORM public.chit_confirm_draw((v_manual_res ->> 'draw_id')::uuid);

  -- 5. DEF-02 Draw link access & privacy tests
  v_link_priv := public.chit_create_draw_link(v_c1::uuid, 24::integer, 'Protected Link'::text, true::boolean);
  v_link_pub  := public.chit_create_draw_link(v_c1::uuid, 24::integer, 'Public Masked Link'::text, false::boolean);

  -- As anonymous user: protected link MUST fail with 42501; public link MUST mask names (Ticket #...)
  PERFORM set_config('request.jwt.claims', '{}', true);
  PERFORM set_config('role', 'anon', true);

  BEGIN
    PERFORM public.chit_public_draw_view((v_link_priv ->> 'token')::text);
  EXCEPTION WHEN insufficient_privilege THEN
    IF SQLERRM NOT ILIKE '%Sign in%' THEN
      RAISE EXCEPTION 'Unexpected 42501 error for anon protected draw link: %', SQLERRM;
    END IF;
    v_anon_priv_err := true;
  END;
  IF NOT v_anon_priv_err THEN
    RAISE EXCEPTION 'DEF-02 failed: anon accessed member-only draw link';
  END IF;

  v_pub_res := public.chit_public_draw_view((v_link_pub ->> 'token')::text);
  IF (v_pub_res ->> 'viewer_scope') <> 'public_masked'
     OR (v_pub_res -> 'active_draw' ->> 'winner_name') NOT LIKE 'Ticket #%' THEN
    RAISE EXCEPTION 'DEF-02 failed: public link leaked unmasked member name: %', v_pub_res;
  END IF;

  -- As unapproved / non-active-member authenticated JWT: protected link MUST fail with 42501
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_pending_uid, 'role', 'authenticated')::text, true);
  PERFORM set_config('role', 'authenticated', true);

  BEGIN
    PERFORM public.chit_public_draw_view((v_link_priv ->> 'token')::text);
  EXCEPTION WHEN insufficient_privilege THEN
    IF SQLERRM NOT ILIKE '%active and approved%' THEN
      RAISE EXCEPTION 'Unexpected 42501 error for pending member draw link: %', SQLERRM;
    END IF;
    v_pending_priv_err := true;
  END;
  IF NOT v_pending_priv_err THEN
    RAISE EXCEPTION 'DEF-02 failed: unapproved member accessed protected draw link';
  END IF;

  -- 6. Verify ledger reconciliation remains 100% balanced after all synthetic mutations
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_uid, 'role', 'authenticated')::text, true);
  v_reconcile_res := public.reconcile_ledger();
  IF NOT coalesce((v_reconcile_res ->> 'balanced')::boolean, false) THEN
    RAISE EXCEPTION 'Ledger reconciliation failed during staging tests: %', v_reconcile_res;
  END IF;

  RAISE NOTICE 'ALL STAGING INTEGRATION ASSERTIONS PASSED (DEF-01..DEF-04 + LEDGER RECONCILE)';
END $$;

ROLLBACK;
