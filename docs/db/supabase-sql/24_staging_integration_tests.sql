-- =============================================================================
-- 24_staging_integration_tests.sql — Self-rolling-back STAGING integration tests
-- WARNING: Run ONLY on an isolated STAGING Supabase SQL Editor AFTER 18-23 + 25!
-- Prerequisites: run `25_fix_approval_ledger_posting.sql` (and if staging FUND-CHIT
-- has a pre-existing DEF-10 negative balance, run 26 + approved 27 first).
-- Everything runs inside BEGIN ... ROLLBACK so zero synthetic test rows persist.
-- =============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_uid           uuid;
  v_fn_def              text;
  v_fund_chit_id        uuid;
  v_fund_chit_before    bigint;
  v_fund_chit_after     bigint;
  v_m1                  uuid;
  v_m2                  uuid;
  v_m3_topup_txn        uuid;
  v_m1_avail_acct       uuid;
  v_m1_avail_before     bigint;
  v_m1_avail_after      bigint;
  v_winner_avail_acct   uuid;
  v_winner_avail_before bigint;
  v_winner_avail_after  bigint;
  v_pending_uid         uuid := gen_random_uuid();
  v_gid_sched           uuid;
  v_c1_due              date;
  v_c1_draw             timestamptz;
  v_c2_draw             timestamptz;
  v_gid                 uuid;
  v_c1                  uuid;
  v_c2                  uuid;
  v_inst                record;
  v_txn                 uuid;
  v_sample_chit_txn     uuid;
  v_payout_txn          uuid;
  v_legs_before_retry   integer;
  v_legs_after_retry    integer;
  v_spin1               jsonb;
  v_spin1_replay        jsonb;
  v_spin2               jsonb;
  v_draw_id             uuid;
  v_winner1             uuid;
  v_remaining           uuid;
  v_manual_res          jsonb;
  v_settle_res          jsonb;
  v_payout_approve_res  text;
  v_reconcile_res       jsonb;
  v_link_priv           jsonb;
  v_link_pub            jsonb;
  v_pub_res             jsonb;
  v_zero_comm_err       boolean := false;
  v_retry_err           boolean := false;
  v_redraw_cap_err      boolean := false;
  v_repeat_win_err      boolean := false;
  v_anon_priv_err       boolean := false;
  v_pending_priv_err    boolean := false;
BEGIN
  -- 0. Verify DEF-10 fix is installed in approve_money_event
  v_fn_def := pg_get_functiondef('public.approve_money_event(uuid, text)'::regprocedure);
  IF v_fn_def ILIKE '%not like%intake%' OR v_fn_def NOT ILIKE '%memo = ''final''%' THEN
    RAISE EXCEPTION 'DEF-10 prerequisite failed: run 25_fix_approval_ledger_posting.sql before running test suite 24';
  END IF;

  SELECT id INTO v_fund_chit_id FROM public.accounts WHERE code = 'FUND-CHIT';
  IF v_fund_chit_id IS NULL THEN
    RAISE EXCEPTION 'Account FUND-CHIT not found';
  END IF;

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

  -- 2. Verify WALLET_TOPUP intake + approval posts final legs and credits wallet_available
  v_m1_avail_acct := public.wallet_account(v_m1, 'available');
  v_m1_avail_before := public.account_balance(v_m1_avail_acct);

  v_m3_topup_txn := public.record_money_event(
    'WALLET_TOPUP'::text,
    v_m1::uuid,
    25000::bigint,
    'cash'::text,
    ('STG-TOPUP-' || gen_random_uuid()::text)::text,
    'DEF-10 wallet topup verify'::text,
    gen_random_uuid(),
    NULL::text,
    NULL::uuid,
    NULL::timestamptz
  );
  IF public.approve_money_event(v_m3_topup_txn::uuid, 'Staging topup approve'::text) <> 'completed' THEN
    RAISE EXCEPTION 'Expected single approval for 25000 paise wallet topup';
  END IF;

  IF (SELECT count(*) FROM public.ledger_entries WHERE transaction_id = v_m3_topup_txn AND memo = 'final') <> 2 THEN
    RAISE EXCEPTION 'DEF-10 regression on WALLET_TOPUP: final ledger entries missing after approval';
  END IF;
  v_m1_avail_after := public.account_balance(v_m1_avail_acct);
  IF v_m1_avail_after - v_m1_avail_before <> 25000 THEN
    RAISE EXCEPTION 'WALLET_TOPUP credit mismatch: expected +25000 paise, got %', (v_m1_avail_after - v_m1_avail_before);
  END IF;

  -- Idempotency retry test on already-completed approval: must fail without adding ledger rows
  SELECT count(*) INTO v_legs_before_retry FROM public.ledger_entries WHERE transaction_id = v_m3_topup_txn;
  BEGIN
    PERFORM public.approve_money_event(v_m3_topup_txn::uuid, 'Duplicate approval retry'::text);
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM NOT ILIKE '%not pending%' THEN
      RAISE EXCEPTION 'Unexpected error on approval retry: %', SQLERRM;
    END IF;
    v_retry_err := true;
  END;
  IF NOT v_retry_err THEN
    RAISE EXCEPTION 'Approval retry did not reject completed transaction';
  END IF;
  SELECT count(*) INTO v_legs_after_retry FROM public.ledger_entries WHERE transaction_id = v_m3_topup_txn;
  IF v_legs_after_retry <> v_legs_before_retry THEN
    RAISE EXCEPTION 'Approval retry mutated ledger entries (% -> %)', v_legs_before_retry, v_legs_after_retry;
  END IF;

  -- 3. Test DEF-03: start_date = 2026-12-26 with due_day = 24::smallint -> Cycle 1 = 2027-01-24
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

  -- 4. Negative test: Zero-commission DB guard MUST raise SQLSTATE 23514 specifically about zero commission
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

  -- 5. DEF-04 & DEF-10 Full Chit Lifecycle Test (Cycle 1 Collect +500*2 -> +1,000 INR FUND-CHIT -> Spin/Redraw/Confirm -> Payout & Wallet Credit)
  v_fund_chit_before := public.account_balance(v_fund_chit_id);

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

  -- Approve pending intake txns & verify EACH completed txn has final ledger entries!
  FOR v_txn IN
    SELECT tm.transaction_id
      FROM public.transaction_meta tm
      JOIN public.chit_installments ci ON ci.id = tm.linked_id
     WHERE ci.cycle_id = v_c1 AND tm.status = 'pending'
     ORDER BY tm.created_at
  LOOP
    PERFORM public.approve_money_event(v_txn::uuid, 'Staging verify'::text);
    v_sample_chit_txn := v_txn;
    IF (SELECT count(*) FROM public.ledger_entries WHERE transaction_id = v_txn AND memo = 'final') <> 2 THEN
      RAISE EXCEPTION 'DEF-10 regression on CHIT_INSTALLMENT %: missing final ledger entries', v_txn;
    END IF;
    IF (SELECT count(*) FROM public.ledger_entries WHERE transaction_id = v_txn AND memo = 'intake') <> 2 THEN
      RAISE EXCEPTION 'Expected 2 intake legs on CHIT_INSTALLMENT %', v_txn;
    END IF;
  END LOOP;

  -- Exact ₹1,000 (100000 paise) increase assertion on FUND-CHIT!
  v_fund_chit_after := public.account_balance(v_fund_chit_id);
  IF v_fund_chit_after - v_fund_chit_before <> 100000 THEN
    RAISE EXCEPTION 'DEF-10 failed: two ₹500 installments increased FUND-CHIT by % paise instead of 100000',
      (v_fund_chit_after - v_fund_chit_before);
  END IF;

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

  -- Confirm Cycle 1 winner
  PERFORM public.chit_confirm_draw(v_draw_id::uuid);

  -- Check whether staging DB already had a negative pre-existing FUND-CHIT balance before test!
  IF v_fund_chit_after < 100000 THEN
    RAISE EXCEPTION 'Pre-existing staging FUND-CHIT deficit detected (% paise before test -> % paise after +100000 collection). Run 26_reconcile_missing_final_postings_report.sql and approved 27_remediate_missing_final_postings.sql on staging before running payout settlement.',
      v_fund_chit_before, v_fund_chit_after;
  END IF;

  -- Measure winner wallet balance BEFORE payout settlement
  v_winner_avail_acct := public.wallet_account(v_winner1, 'available');
  v_winner_avail_before := public.account_balance(v_winner_avail_acct);

  v_settle_res := public.chit_settle_cycle(v_c1::uuid, 'wallet'::text);
  IF coalesce((v_settle_res ->> 'lines')::integer, 0) <> 1 THEN
    RAISE EXCEPTION 'DEF-04 failed: expected 1 payout line from chit_settle_cycle, got %', v_settle_res;
  END IF;

  -- Approve the created CHIT_PRIZE_PAYOUT transaction and verify winner wallet credit + cycle settled!
  SELECT cp.transaction_id INTO v_payout_txn
    FROM public.chit_payouts cp
   WHERE cp.cycle_id = v_c1 AND cp.kind = 'prize';
  IF v_payout_txn IS NULL THEN
    RAISE EXCEPTION 'Expected chit_payouts.transaction_id to be set after chit_settle_cycle';
  END IF;

  IF EXISTS (SELECT 1 FROM public.transaction_meta WHERE transaction_id = v_payout_txn AND status = 'pending') THEN
    v_payout_approve_res := public.approve_money_event(v_payout_txn::uuid, 'Staging payout approval'::text);
    IF v_payout_approve_res <> 'completed' THEN
      RAISE EXCEPTION 'Expected payout approval to complete, got %', v_payout_approve_res;
    END IF;
  END IF;

  IF (SELECT count(*) FROM public.ledger_entries WHERE transaction_id = v_payout_txn AND memo = 'final') <> 2 THEN
    RAISE EXCEPTION 'CHIT_PRIZE_PAYOUT % missing final ledger entries', v_payout_txn;
  END IF;

  v_winner_avail_after := public.account_balance(v_winner_avail_acct);
  IF v_winner_avail_after - v_winner_avail_before <> 100000 THEN
    RAISE EXCEPTION 'Winner wallet credit mismatch: expected +100000 paise, got %',
      (v_winner_avail_after - v_winner_avail_before);
  END IF;

  IF (SELECT status FROM public.chit_cycles WHERE id = v_c1) <> 'settled' THEN
    RAISE EXCEPTION 'Cycle 1 did not transition to settled after payout approval';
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

  -- 6. DEF-02 Draw link access & privacy tests
  v_link_priv := public.chit_create_draw_link(v_c1::uuid, 24::integer, 'Protected Link'::text, true::boolean);
  v_link_pub  := public.chit_create_draw_link(v_c1::uuid, 24::integer, 'Public Masked Link'::text, false::boolean);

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

  -- 7. Verify ledger reconciliation remains 100% balanced after all synthetic mutations
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_uid, 'role', 'authenticated')::text, true);
  v_reconcile_res := public.reconcile_ledger();
  IF NOT coalesce((v_reconcile_res ->> 'balanced')::boolean, false) THEN
    RAISE EXCEPTION 'Ledger reconciliation failed during staging tests: %', v_reconcile_res;
  END IF;

  RAISE NOTICE 'ALL STAGING INTEGRATION ASSERTIONS PASSED (DEF-01..DEF-04 + DEF-10 + PAYOUT + LEDGER RECONCILE)';
END $$;

ROLLBACK;
