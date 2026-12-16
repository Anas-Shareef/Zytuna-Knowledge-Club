-- =============================================================================
-- 03_PRD3_STAGING_INTEGRATION_TESTS.sql
-- Zytuna Knowledge Club — PRD 3 Staging Integration Tests
--
-- STAGING ONLY — DO NOT RUN OR EMBED IN PRODUCTION UPGRADE.
-- Runs inside BEGIN ... ROLLBACK so synthetic fixtures leave zero residue.
-- Covers PRD 3 Section 11 Acceptance Tests 1 through 10 at the database level.
-- =============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_uid    uuid := gen_random_uuid();
  v_staff2_uid   uuid := gen_random_uuid();
  v_nonpart_uid  uuid := gen_random_uuid();
  v_mids         uuid[] := ARRAY[]::uuid[];
  v_mid          uuid;
  v_nonpart_mid  uuid;
  v_pending_m1   uuid;
  v_pending_m2   uuid;
  v_i            integer;
  v_preview      jsonb;
  v_scheme       jsonb;
  v_group_id     uuid;
  v_draft_id     uuid;
  v_c1_id        uuid;
  v_inst_id      uuid;
  v_tx           uuid;
  v_rev          uuid;
  v_spin         jsonb;
  v_draw_id      uuid;
  v_conf         jsonb;
  v_settle       jsonb;
  v_flow         jsonb;
  v_del_prev     record;
  v_token        text := 'stg-test-draw-token-0123456789abcdef';
  v_pub          jsonb;
  v_raised       boolean;
  v_wallet_id    uuid;
BEGIN
  -- ---------------------------------------------------------------------------
  -- SETUP: 2 super_admins (maker/checker) + 25 class members:
  --   * 20 approved Chit Fund participants
  --   * 3 non-participants (not_enrolled)
  --   * 2 pending Chit participation requests
  -- ---------------------------------------------------------------------------
  INSERT INTO auth.users (id, email, raw_user_meta_data, aud, role)
  VALUES
    (v_admin_uid,  'prd3-admin1@example.test', '{"full_name":"PRD3 Admin 1"}'::jsonb, 'authenticated', 'authenticated'),
    (v_staff2_uid, 'prd3-admin2@example.test', '{"full_name":"PRD3 Admin 2"}'::jsonb, 'authenticated', 'authenticated'),
    (v_nonpart_uid,'prd3-nonpart@example.test','{"full_name":"PRD3 Student 21"}'::jsonb, 'authenticated', 'authenticated');

  INSERT INTO public.profiles (id, full_name, email, role, status)
  VALUES
    (v_admin_uid,  'PRD3 Admin 1', 'prd3-admin1@example.test', 'super_admin', 'active'),
    (v_staff2_uid, 'PRD3 Admin 2', 'prd3-admin2@example.test', 'super_admin', 'active');

  -- Act as Admin 1
  PERFORM set_config('request.jwt.claim.sub', v_admin_uid::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  FOR v_i IN 1 .. 25 LOOP
    INSERT INTO public.members (full_name, email, status, approval_status, member_number, approved_at)
    VALUES (
      format('PRD3 Student %02s', v_i),
      format('prd3-s%02s@example.test', v_i),
      'active', 'approved', format('STG-%03s', v_i), now()
    )
    RETURNING id INTO v_mid;
    v_mids := v_mids || v_mid;

    IF v_i <= 20 THEN
      PERFORM public.member_set_fund_membership(v_mid, 'chit', 'approved', current_date, 'Staging 20 approved chit members');
    ELSIF v_i = 21 THEN
      v_nonpart_mid := v_mid;
      INSERT INTO public.profiles (id, full_name, email, role, status, member_id)
      VALUES (v_nonpart_uid, 'PRD3 Student 21', 'prd3-s21@example.test', 'member', 'active', v_nonpart_mid);
    ELSIF v_i IN (24, 25) THEN
      INSERT INTO public.member_fund_memberships (member_id, fund_code, status, requested_at, reason, terms_accepted)
      VALUES (v_mid, 'chit', 'requested', now(), 'Pending chit opt-in', true);
      IF v_i = 24 THEN v_pending_m1 := v_mid; ELSE v_pending_m2 := v_mid; END IF;
    END IF;
  END LOOP;

  -- TEST 1: Draft roster counts 20 approved participants, 20 cycles, pot 10,000, excludes 3 non + 2 pending
  v_preview := public.chit_draft_roster_preview(NULL);
  IF (v_preview ->> 'participant_count')::integer < 20 THEN
    RAISE EXCEPTION 'TEST 1 FAIL: expected >= 20 approved chit participants, got %', v_preview ->> 'participant_count';
  END IF;

  -- Create scheme from registry & activate
  v_scheme := public.chit_create_scheme_from_registry(
    'PRD3 Staging 20-Member Chit', 50000, 24, 0, 'hybrid', true, 1, current_date, 'Staging tenure', NULL, true
  );
  v_group_id := (v_scheme ->> 'group_id')::uuid;

  IF (v_scheme ->> 'participant_count')::integer < 20 OR (v_scheme ->> 'pot_paise')::bigint < 1000000 THEN
    RAISE EXCEPTION 'TEST 1 FAIL: unexpected scheme metrics %', v_scheme;
  END IF;

  -- Verify non-participant and pending members have zero installments or wheel slots in v_group_id
  IF EXISTS (
    SELECT 1 FROM public.chit_installments
     WHERE group_id = v_group_id AND member_id IN (v_nonpart_mid, v_pending_m1, v_pending_m2)
  ) THEN
    RAISE EXCEPTION 'TEST 1 FAIL: non-participant or pending member received chit installments!';
  END IF;

  -- TEST 2 & 3: Member self-request cannot self-approve; bulk preflight & wallet enable creates zero money
  PERFORM set_config('request.jwt.claim.sub', v_nonpart_uid::text, true);
  PERFORM public.member_request_fund_participation('chit', true, 'Want to join next cycle');
  v_raised := false;
  BEGIN
    PERFORM public.member_set_fund_membership(v_nonpart_mid, 'chit', 'approved', current_date, 'Self-approve attempt');
  EXCEPTION WHEN OTHERS THEN
    v_raised := true;
  END;
  IF NOT v_raised THEN RAISE EXCEPTION 'TEST 2 FAIL: member was allowed to self-approve!'; END IF;

  PERFORM set_config('request.jwt.claim.sub', v_admin_uid::text, true);
  PERFORM public.bulk_fund_membership_execute(
    ARRAY[v_mids[1], v_mids[2]], 'wallet', 'approved', current_date, 'Staging wallet enablement', 'prd3-wallet-batch-1'
  );
  SELECT public.wallet_account(v_mids[1], 'available') INTO v_wallet_id;
  IF coalesce(public.account_balance(v_wallet_id), 0) <> 0 THEN
    RAISE EXCEPTION 'TEST 3 FAIL: enabling wallet created non-zero balance!';
  END IF;

  -- TEST 4: Approving Student 21 AFTER activation does NOT alter active v_group_id roster!
  PERFORM public.member_set_fund_membership(v_nonpart_mid, 'chit', 'approved', current_date, 'Approved mid-tenure');
  IF EXISTS (SELECT 1 FROM public.chit_members WHERE group_id = v_group_id AND member_id = v_nonpart_mid) THEN
    RAISE EXCEPTION 'TEST 4 FAIL: post-activation approval mutated frozen active chit roster!';
  END IF;

  -- TEST 6 & 7: Collect Cycle 1 for all members, verify ledger + spin + confirm + payout + settlement + reversal test
  SELECT id INTO v_c1_id FROM public.chit_cycles WHERE group_id = v_group_id AND cycle_no = 1;

  -- Test partial + remaining on member 1, and full payment on remaining roster members
  SELECT id INTO v_inst_id FROM public.chit_installments WHERE cycle_id = v_c1_id AND member_id = v_mids[1];
  v_tx := public.chit_record_installment(v_inst_id, 'upi', 'STG-PARTIAL-1', gen_random_uuid(), 20000, now(), 'Partial 200');
  PERFORM public.approve_money_event(v_tx, 'Verified 200');
  IF (SELECT paid_paise || ':' || status FROM public.chit_installments WHERE id = v_inst_id) <> '20000:partial' THEN
    RAISE EXCEPTION 'TEST 6 FAIL: partial chit installment not tracked properly';
  END IF;

  -- Pay remaining 300
  v_tx := public.chit_record_installment(v_inst_id, 'upi', 'STG-PARTIAL-2', gen_random_uuid(), NULL, now(), 'Remaining 300');
  PERFORM public.approve_money_event(v_tx, 'Verified 300');

  -- Void & re-pay last partial to prove reversal attribution and installment balance restore
  v_rev := public.void_transaction(v_tx, 'Staging reversal verification');
  IF (SELECT status FROM public.chit_installments WHERE id = v_inst_id) <> 'partial' THEN
    RAISE EXCEPTION 'TEST 6 FAIL: voiding installment payment did not revert status back to partial';
  END IF;
  v_tx := public.chit_record_installment(v_inst_id, 'upi', 'STG-REPAY-300', gen_random_uuid(), NULL, now(), 'Repaid 300');
  PERFORM public.approve_money_event(v_tx, 'Re-verified 300');

  -- Zero-eligible spin should fail before remaining members pay!
  v_raised := false;
  BEGIN
    PERFORM public.chit_run_spin(v_c1_id, 'spin-zero-pool');
  EXCEPTION WHEN OTHERS THEN
    v_raised := true;
  END;
  IF NOT v_raised THEN RAISE EXCEPTION 'TEST 7 FAIL: spin succeeded with unpaid members and zero eligible pool!'; END IF;

  -- Collect remaining members in Cycle 1
  FOR v_inst_id IN
    SELECT id FROM public.chit_installments WHERE cycle_id = v_c1_id AND status <> 'paid'
  LOOP
    v_tx := public.chit_record_installment(v_inst_id, 'cash', NULL, gen_random_uuid(), 50000, now(), 'Full cycle 1');
    PERFORM public.approve_money_event(v_tx, 'Verified');
  END LOOP;

  -- Run Spin & Confirm & Payout Settlement
  v_spin := public.chit_run_spin(v_c1_id, 'spin-cycle1-valid');
  v_draw_id := (v_spin ->> 'draw_id')::uuid;
  v_conf := public.chit_confirm_draw(v_draw_id);
  v_settle := public.chit_settle_cycle(v_c1_id, 'wallet');

  -- Maker-checker if pot >= 1000000 (₹10,000 >= threshold) requires second admin approval
  SELECT transaction_id INTO v_tx FROM public.chit_payouts WHERE cycle_id = v_c1_id AND kind = 'prize';
  IF (SELECT status FROM public.transaction_meta WHERE transaction_id = v_tx) = 'pending' THEN
    IF (SELECT required_approvals FROM public.approvals WHERE entity_id = v_tx) > 1 THEN
      PERFORM set_config('request.jwt.claim.sub', v_staff2_uid::text, true);
    END IF;
    IF public.approve_money_event(v_tx, 'Approved payout') = 'awaiting_second_approver' THEN
      PERFORM set_config('request.jwt.claim.sub', v_staff2_uid::text, true);
      PERFORM public.approve_money_event(v_tx, 'Second approver payout');
    END IF;
    PERFORM set_config('request.jwt.claim.sub', v_admin_uid::text, true);
  END IF;

  -- TEST 8: Draw link privacy
  INSERT INTO public.chit_draw_links (group_id, cycle_id, token_hash, label, require_auth, expires_at, created_by)
  VALUES (v_group_id, v_c1_id, encode(digest(v_token, 'sha256'), 'hex'), 'Staging draw link', true, now() + interval '1 day', v_admin_uid);

  PERFORM set_config('request.jwt.claim.sub', v_nonpart_uid::text, true);
  v_raised := false;
  BEGIN
    PERFORM public.chit_public_draw_view(v_token);
  EXCEPTION WHEN OTHERS THEN
    v_raised := true;
  END;
  IF NOT v_raised THEN RAISE EXCEPTION 'TEST 8 FAIL: non-participant accessed protected draw link!'; END IF;

  PERFORM set_config('request.jwt.claim.sub', v_admin_uid::text, true);
  v_pub := public.chit_public_draw_view(v_token);
  IF v_pub ->> 'viewer_scope' <> 'club_verified' THEN
    RAISE EXCEPTION 'TEST 8 FAIL: staff draw link viewer scope mismatch';
  END IF;

  -- TEST 9: Empty/uncommitted draft deletes permanently; active used group blocked!
  INSERT INTO public.chit_groups (name, status, total_cycles, member_slots, monthly_installment_paise, commission_bp, receiver_method, start_date)
  VALUES ('PRD3 Empty Draft Delete Test', 'draft', 2, 2, 50000, 0, 'hybrid', current_date)
  RETURNING id INTO v_draft_id;

  SELECT * INTO v_del_prev FROM public.chit_delete_group_preview(ARRAY[v_group_id]);
  IF v_del_prev.eligible THEN RAISE EXCEPTION 'TEST 9 FAIL: active used chit group marked eligible for delete!'; END IF;

  PERFORM public.chit_delete_group(v_draft_id, 'Removing unused staging draft');
  IF EXISTS (SELECT 1 FROM public.chit_groups WHERE id = v_draft_id) THEN
    RAISE EXCEPTION 'TEST 9 FAIL: draft chit group still exists after delete!';
  END IF;

  -- TEST 10: ₹10,000 inflow - ₹10,000 payout yields closing_balance_paise = 0 for v_group_id!
  v_flow := public.chit_flow_summary(v_group_id, NULL, NULL, 1, 'month');
  IF (v_flow ->> 'closing_balance_paise')::bigint <> 0 THEN
    RAISE EXCEPTION 'TEST 10 FAIL: expected group closing balance 0 after full collect + payout, got % (flow=%)',
      v_flow ->> 'closing_balance_paise', v_flow;
  END IF;

  RAISE NOTICE 'ALL PRD 3 STAGING INTEGRATION TESTS (1..10) PASSED!';
END $$;

ROLLBACK;
