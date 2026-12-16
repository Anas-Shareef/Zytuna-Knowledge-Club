-- =============================================================================
-- 22_remaining_modules_bulk.sql — Stage 6 remaining module CRUD, drafts,
-- saved views, notifications lifecycle, settings reset & bulk actions
-- Run in Supabase SQL Editor AFTER 21_chit_upgrade_draws.sql.
-- =============================================================================

BEGIN;

-- 1. Emergency Drafts & Safe Cancel ------------------------------------------
DO $$
DECLARE v_con text;
BEGIN
  SELECT conname INTO v_con
    FROM pg_constraint
   WHERE conrelid = 'public.emergency_requests'::regclass
     AND contype = 'c'
     AND pg_get_constraintdef(oid) ILIKE '%stage%';
  IF v_con IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.emergency_requests DROP CONSTRAINT %I', v_con);
  END IF;
  ALTER TABLE public.emergency_requests
    ADD CONSTRAINT emergency_requests_stage_check
    CHECK (stage IN ('draft', 'submitted', 'review', 'approved', 'disbursed', 'repaying', 'closed', 'rejected', 'cancelled'));
END $$;

CREATE OR REPLACE FUNCTION public.emergency_create_draft(
  p_member_id      uuid,
  p_reason_code    text,
  p_amount_paise   bigint,
  p_term_months    integer DEFAULT 12,
  p_note           text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; v_ref text;
BEGIN
  PERFORM public.assert_permission('emergency', 'create');
  IF coalesce(p_amount_paise, 0) <= 0 THEN RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023'; END IF;
  v_ref := public.next_reference('ZF-EM');
  INSERT INTO public.emergency_requests (reference, member_id, reason_code, amount_requested_paise, term_months, stage, note, requested_by)
  VALUES (v_ref, p_member_id, p_reason_code, p_amount_paise, coalesce(p_term_months, 12), 'draft', nullif(btrim(p_note), ''), auth.uid())
  RETURNING id INTO v_id;

  PERFORM public.write_audit('emergency.draft_created', 'emergency_request', v_id, NULL,
    jsonb_build_object('reference', v_ref, 'amount_paise', p_amount_paise));
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.emergency_update_draft(
  p_request_id     uuid,
  p_reason_code    text DEFAULT NULL,
  p_amount_paise   bigint DEFAULT NULL,
  p_term_months    integer DEFAULT NULL,
  p_note           text DEFAULT NULL,
  p_submit         boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE r public.emergency_requests; v_elig jsonb;
BEGIN
  PERFORM public.assert_permission('emergency', 'edit');
  SELECT * INTO r FROM public.emergency_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Emergency request not found' USING ERRCODE = 'P0002'; END IF;
  IF r.stage <> 'draft' THEN
    RAISE EXCEPTION 'Only unsubmitted draft requests can be edited (stage=%)', r.stage USING ERRCODE = '23514';
  END IF;

  IF p_amount_paise IS NOT NULL AND p_amount_paise <= 0 THEN
    RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023';
  END IF;

  IF coalesce(p_submit, false) THEN
    v_elig := public.check_emergency_eligibility(r.member_id, coalesce(p_amount_paise, r.amount_requested_paise));
  END IF;

  UPDATE public.emergency_requests
     SET reason_code = coalesce(p_reason_code, reason_code),
         amount_requested_paise = coalesce(p_amount_paise, amount_requested_paise),
         term_months = coalesce(p_term_months, term_months),
         note = coalesce(nullif(btrim(p_note), ''), note),
         stage = CASE WHEN coalesce(p_submit, false) THEN 'submitted' ELSE 'draft' END,
         eligibility = coalesce(v_elig, eligibility),
         updated_at = now()
   WHERE id = p_request_id;

  PERFORM public.write_audit(
    CASE WHEN coalesce(p_submit, false) THEN 'emergency.submitted' ELSE 'emergency.draft_updated' END,
    'emergency_request', p_request_id, NULL, NULL
  );
END $$;

CREATE OR REPLACE FUNCTION public.emergency_cancel_request(p_request_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE r public.emergency_requests;
BEGIN
  PERFORM public.assert_permission('emergency', 'delete');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Reason required to cancel emergency request' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO r FROM public.emergency_requests WHERE id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Emergency request not found' USING ERRCODE = 'P0002'; END IF;
  IF r.stage NOT IN ('draft', 'submitted', 'review') OR r.transaction_id IS NOT NULL THEN
    RAISE EXCEPTION 'Only unapproved/undisbursed requests can be cancelled (stage=%)', r.stage USING ERRCODE = '23514';
  END IF;

  UPDATE public.emergency_requests
     SET stage = 'cancelled', decision_reason = btrim(p_reason), decided_by = auth.uid(), decided_at = now(), updated_at = now()
   WHERE id = p_request_id;

  PERFORM public.write_audit('emergency.cancelled', 'emergency_request', p_request_id,
    jsonb_build_object('stage', r.stage), jsonb_build_object('stage', 'cancelled', 'reason', btrim(p_reason)));
END $$;

CREATE OR REPLACE FUNCTION public.bulk_emergency_action(
  p_ids        uuid[],
  p_operation  text,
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
  v_id uuid; v_r public.emergency_requests; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  IF p_operation = 'cancel' THEN PERFORM public.assert_permission('emergency', 'delete');
  ELSE PERFORM public.assert_permission('emergency', 'edit'); END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 rows and provide a reason' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('cancel', 'remind_repay') THEN
    RAISE EXCEPTION 'Unsupported emergency bulk operation %', p_operation USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'emergency' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    BEGIN
      SELECT * INTO v_r FROM public.emergency_requests WHERE id = v_id FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Request not found'; END IF;
      IF p_operation = 'cancel' THEN
        PERFORM public.emergency_cancel_request(v_id, p_reason);
      ELSIF p_operation = 'remind_repay' THEN
        IF v_r.stage NOT IN ('disbursed', 'repaying') THEN
          RAISE EXCEPTION 'No active repayment due for stage %', v_r.stage;
        END IF;
        INSERT INTO public.notifications (member_id, title, body, kind)
        VALUES (v_r.member_id, 'Emergency repayment reminder',
                format('Reminder for emergency case %s: %s', v_r.reference, btrim(p_reason)), 'info');
      END IF;
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', v_r.reference, 'status', 'succeeded', 'message', p_operation);
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', coalesce(v_r.reference, v_id::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'emergency', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 2. Zytuna Safe Cancel & Bulk Actions ---------------------------------------
CREATE OR REPLACE FUNCTION public.zf_cancel_contribution(p_contrib_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE r public.zf_contributions;
BEGIN
  PERFORM public.assert_permission('zythuna', 'delete');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Reason required' USING ERRCODE = '22023'; END IF;
  SELECT * INTO r FROM public.zf_contributions WHERE id = p_contrib_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Contribution not found' USING ERRCODE = 'P0002'; END IF;
  IF r.status <> 'pending' THEN
    RAISE EXCEPTION 'Only unposted pending contributions can be cancelled (status=%)', r.status USING ERRCODE = '23514';
  END IF;
  IF r.transaction_id IS NOT NULL THEN
    PERFORM public.cancel_pending_transaction(r.transaction_id, p_reason);
  END IF;
  UPDATE public.zf_contributions SET status = 'void' WHERE id = p_contrib_id;
  PERFORM public.write_audit('zythuna.contribution_cancelled', 'zf_contribution', p_contrib_id, NULL,
    jsonb_build_object('reason', btrim(p_reason)));
END $$;

CREATE OR REPLACE FUNCTION public.bulk_zythuna_action(
  p_ids uuid[], p_operation text, p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_id uuid; v_r public.zf_contributions; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  IF p_operation = 'cancel_pending' THEN PERFORM public.assert_permission('zythuna', 'delete');
  ELSE PERFORM public.assert_permission('zythuna', 'edit'); END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 rows and enter a reason' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('cancel_pending', 'remind_dues') THEN RAISE EXCEPTION 'Unsupported operation'; END IF;

  v_hash := md5(p_ids::text || p_operation);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'zythuna' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    BEGIN
      SELECT * INTO v_r FROM public.zf_contributions WHERE id = v_id FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Record not found'; END IF;
      IF p_operation = 'cancel_pending' THEN
        PERFORM public.zf_cancel_contribution(v_id, p_reason);
      ELSE
        INSERT INTO public.notifications (member_id, title, body, kind)
        VALUES (v_r.member_id, 'Zytuna contribution reminder', btrim(p_reason), 'info');
      END IF;
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'succeeded', 'message', p_operation);
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'zythuna', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 3. Expenses Drafts, Safe Cancel & Bulk Actions -------------------------------
CREATE OR REPLACE FUNCTION public.expense_create_draft(
  p_requester_id uuid,
  p_category_id  uuid,
  p_amount_paise bigint,
  p_vendor       text DEFAULT NULL,
  p_expense_date date DEFAULT current_date,
  p_fund_module  text DEFAULT 'general',
  p_has_receipt  boolean DEFAULT false,
  p_note         text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; v_ref text := public.next_reference('ZF-EX');
BEGIN
  PERFORM public.assert_permission('expenses', 'create');
  IF coalesce(p_amount_paise, 0) <= 0 THEN RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023'; END IF;
  INSERT INTO public.expenses (reference, requester_id, category_id, vendor, amount_paise, expense_date, fund_module, has_receipt, status, note)
  VALUES (v_ref, p_requester_id, p_category_id, nullif(btrim(p_vendor), ''), p_amount_paise,
          coalesce(p_expense_date, current_date), coalesce(p_fund_module, 'general'),
          coalesce(p_has_receipt, false), 'draft', nullif(btrim(p_note), ''))
  RETURNING id INTO v_id;
  PERFORM public.write_audit('expense.draft_created', 'expense', v_id, NULL, jsonb_build_object('reference', v_ref));
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.expense_update_draft(
  p_expense_id   uuid,
  p_vendor       text DEFAULT NULL,
  p_amount_paise bigint DEFAULT NULL,
  p_fund_module  text DEFAULT NULL,
  p_has_receipt  boolean DEFAULT NULL,
  p_note         text DEFAULT NULL,
  p_submit       boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_exp public.expenses;
  v_req bigint := coalesce(public.setting('receipt_required_above_paise', '100000')::bigint, 0);
  v_amt bigint;
  v_rec boolean;
BEGIN
  PERFORM public.assert_permission('expenses', 'edit');
  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found' USING ERRCODE = 'P0002'; END IF;
  IF v_exp.status <> 'draft' THEN RAISE EXCEPTION 'Only unsubmitted drafts can be edited' USING ERRCODE = '23514'; END IF;

  v_amt := coalesce(p_amount_paise, v_exp.amount_paise);
  v_rec := coalesce(p_has_receipt, v_exp.has_receipt);
  IF v_amt <= 0 THEN RAISE EXCEPTION 'Amount must be positive' USING ERRCODE = '22023'; END IF;
  IF coalesce(p_submit, false) AND v_req > 0 AND v_amt > v_req AND NOT v_rec THEN
    RAISE EXCEPTION 'Receipt required above % paise before submission', v_req USING ERRCODE = '23514';
  END IF;

  UPDATE public.expenses
     SET vendor = coalesce(nullif(btrim(p_vendor), ''), vendor),
         amount_paise = v_amt,
         fund_module = coalesce(p_fund_module, fund_module),
         has_receipt = v_rec,
         note = coalesce(nullif(btrim(p_note), ''), note),
         status = CASE WHEN coalesce(p_submit, false) THEN 'pending' ELSE 'draft' END,
         updated_at = now()
   WHERE id = p_expense_id;
  PERFORM public.write_audit(CASE WHEN coalesce(p_submit, false) THEN 'expense.submitted' ELSE 'expense.draft_updated' END, 'expense', p_expense_id, NULL, NULL);
END $$;

CREATE OR REPLACE FUNCTION public.expense_cancel(p_expense_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_exp public.expenses;
BEGIN
  PERFORM public.assert_permission('expenses', 'delete');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Reason required' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_exp FROM public.expenses WHERE id = p_expense_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found' USING ERRCODE = 'P0002'; END IF;
  IF v_exp.status NOT IN ('draft', 'pending') OR v_exp.transaction_id IS NOT NULL THEN
    RAISE EXCEPTION 'Paid or approved expenses cannot be deleted/cancelled' USING ERRCODE = '23514';
  END IF;
  IF v_exp.status = 'draft' THEN
    UPDATE public.expenses SET deleted_at = now(), status = 'cancelled', decision_reason = btrim(p_reason), updated_at = now() WHERE id = p_expense_id;
  ELSE
    UPDATE public.expenses SET status = 'cancelled', decided_by = auth.uid(), decided_at = now(), decision_reason = btrim(p_reason), updated_at = now() WHERE id = p_expense_id;
  END IF;
  PERFORM public.write_audit('expense.cancelled', 'expense', p_expense_id, jsonb_build_object('status', v_exp.status), jsonb_build_object('reason', btrim(p_reason)));
END $$;

CREATE OR REPLACE FUNCTION public.bulk_expense_action(
  p_ids uuid[], p_operation text, p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_id uuid; v_e public.expenses; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  IF p_operation IN ('delete_draft', 'cancel_submitted') THEN
    PERFORM public.assert_permission('expenses', 'delete');
  ELSE
    RAISE EXCEPTION 'Unsupported operation %', p_operation USING ERRCODE = '22023';
  END IF;
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 rows and provide a reason' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'expenses' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_id IN ARRAY p_ids LOOP
    BEGIN
      SELECT * INTO v_e FROM public.expenses WHERE id = v_id AND deleted_at IS NULL FOR UPDATE;
      IF NOT FOUND THEN RAISE EXCEPTION 'Expense not found'; END IF;
      IF p_operation = 'delete_draft' AND v_e.status <> 'draft' THEN
        RAISE EXCEPTION 'Only unsubmitted drafts can be bulk deleted';
      END IF;
      PERFORM public.expense_cancel(v_id, p_reason);
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', v_e.reference, 'status', 'succeeded', 'message', p_operation);
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'label', coalesce(v_e.reference, v_id::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'expenses', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 4. Wallets Bulk Freeze/Unfreeze & Approvals Bulk Reject ---------------------
CREATE OR REPLACE FUNCTION public.bulk_wallet_freeze(
  p_member_ids uuid[], p_freeze boolean, p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_mid uuid; v_name text; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
  v_op text := CASE WHEN p_freeze THEN 'freeze' ELSE 'unfreeze' END;
BEGIN
  PERFORM public.assert_permission('wallets', 'edit');
  IF coalesce(cardinality(p_member_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Select 1-100 wallets and provide a reason' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_member_ids::text || v_op);
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'wallets' AND operation = v_op AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_mid IN ARRAY p_member_ids LOOP
    BEGIN
      SELECT full_name INTO v_name FROM public.members WHERE id = v_mid;
      IF NOT FOUND THEN RAISE EXCEPTION 'Member not found'; END IF;
      PERFORM public.wallet_toggle_freeze(v_mid, p_freeze, btrim(p_reason));
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_mid, 'label', v_name, 'status', 'succeeded', 'message', v_op || 'd');
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_mid, 'label', coalesce(v_name, v_mid::text), 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'wallets', v_op, auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

CREATE OR REPLACE FUNCTION public.bulk_approval_reject(
  p_tx_ids uuid[], p_reason text, p_request_id text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_existing public.bulk_operation_batches;
  v_tid uuid; v_tm public.transaction_meta; v_results jsonb := '[]'::jsonb;
  v_ok integer := 0; v_fail integer := 0; v_batch_id uuid; v_hash text;
BEGIN
  PERFORM public.assert_permission('approvals', 'approve');
  IF coalesce(cardinality(p_tx_ids), 0) NOT BETWEEN 1 AND 100 OR length(btrim(coalesce(p_reason, ''))) < 5 THEN
    RAISE EXCEPTION 'Select 1-100 pending approvals and provide a rejection reason (min 5 chars)' USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_tx_ids::text || 'reject');
  SELECT * INTO v_existing FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'approvals' AND operation = 'reject' AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  FOREACH v_tid IN ARRAY p_tx_ids LOOP
    BEGIN
      SELECT * INTO v_tm FROM public.transaction_meta WHERE transaction_id = v_tid FOR UPDATE;
      IF NOT FOUND OR v_tm.status <> 'pending' THEN
        RAISE EXCEPTION 'Approval % is not pending', v_tid;
      END IF;
      PERFORM public.reject_money_event(v_tid, btrim(p_reason));
      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_tid, 'status', 'succeeded', 'message', 'Rejected');
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      v_results := v_results || jsonb_build_object('id', v_tid, 'status', 'failed', 'message', SQLERRM);
    END;
  END LOOP;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'approvals', 'reject', auth.uid(), v_hash, btrim(p_reason), v_ok + v_fail, v_ok, v_fail, v_results)
  RETURNING id INTO v_batch_id;
  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END $$;

-- 5. Notification Drafts & Scheduled Campaigns -------------------------------
CREATE TABLE IF NOT EXISTS public.notification_campaigns (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title          text NOT NULL,
  body           text NOT NULL,
  kind           text NOT NULL DEFAULT 'info' CHECK (kind IN ('info', 'warning', 'success', 'error')),
  audience_scope text NOT NULL DEFAULT 'all_active' CHECK (audience_scope IN ('all_active', 'chit_overdue', 'selected_members')),
  member_ids     uuid[],
  scheduled_for  timestamptz,
  status         text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'scheduled', 'dispatched', 'cancelled')),
  sent_count     integer NOT NULL DEFAULT 0,
  created_by     uuid REFERENCES public.profiles (id),
  dispatched_at  timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.notification_campaigns ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notification_campaigns FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.notification_campaign_list()
RETURNS SETOF public.notification_campaigns
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  PERFORM public.assert_permission('notifications', 'view');
  RETURN QUERY SELECT * FROM public.notification_campaigns ORDER BY created_at DESC LIMIT 100;
END $$;

CREATE OR REPLACE FUNCTION public.notification_campaign_upsert(
  p_id             uuid DEFAULT NULL,
  p_title          text DEFAULT '',
  p_body           text DEFAULT '',
  p_kind           text DEFAULT 'info',
  p_audience_scope text DEFAULT 'all_active',
  p_scheduled_for  timestamptz DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; v_status text; v_cur public.notification_campaigns;
BEGIN
  PERFORM public.assert_permission('notifications', 'edit');
  IF length(btrim(coalesce(p_title, ''))) < 2 OR length(btrim(coalesce(p_body, ''))) < 2 THEN
    RAISE EXCEPTION 'Title and body required' USING ERRCODE = '22023';
  END IF;
  v_status := CASE WHEN p_scheduled_for IS NOT NULL THEN 'scheduled' ELSE 'draft' END;

  IF p_id IS NULL THEN
    INSERT INTO public.notification_campaigns (title, body, kind, audience_scope, scheduled_for, status, created_by)
    VALUES (btrim(p_title), btrim(p_body), coalesce(p_kind, 'info'), coalesce(p_audience_scope, 'all_active'), p_scheduled_for, v_status, auth.uid())
    RETURNING id INTO v_id;
  ELSE
    SELECT * INTO v_cur FROM public.notification_campaigns WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Campaign not found' USING ERRCODE = 'P0002'; END IF;
    IF v_cur.status NOT IN ('draft', 'scheduled') THEN
      RAISE EXCEPTION 'Sent or cancelled notifications cannot be edited' USING ERRCODE = '23514';
    END IF;
    UPDATE public.notification_campaigns
       SET title = btrim(p_title), body = btrim(p_body), kind = coalesce(p_kind, kind),
           audience_scope = coalesce(p_audience_scope, audience_scope),
           scheduled_for = p_scheduled_for, status = v_status, updated_at = now()
     WHERE id = p_id;
    v_id := p_id;
  END IF;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.notification_campaign_dispatch(p_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE c public.notification_campaigns; v_sent integer := 0;
BEGIN
  PERFORM public.assert_permission('notifications', 'edit');
  SELECT * INTO c FROM public.notification_campaigns WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Campaign not found' USING ERRCODE = 'P0002'; END IF;
  IF c.status NOT IN ('draft', 'scheduled') THEN
    RAISE EXCEPTION 'Campaign already %', c.status USING ERRCODE = '23514';
  END IF;

  INSERT INTO public.notifications (member_id, title, body, kind)
  SELECT m.id, c.title, c.body, c.kind
    FROM public.members m
   WHERE m.deleted_at IS NULL AND m.status = 'active'
     AND (
       c.audience_scope = 'all_active'
       OR (c.audience_scope = 'chit_overdue' AND EXISTS (
         SELECT 1 FROM public.chit_installments ci WHERE ci.member_id = m.id AND ci.status = 'overdue'
       ))
       OR (c.audience_scope = 'selected_members' AND m.id = ANY(coalesce(c.member_ids, ARRAY[]::uuid[])))
     );
  GET DIAGNOSTICS v_sent = ROW_COUNT;

  UPDATE public.notification_campaigns
     SET status = 'dispatched', sent_count = v_sent, dispatched_at = now(), updated_at = now()
   WHERE id = p_id;

  PERFORM public.write_audit('notifications.campaign_dispatched', 'notification_campaign', p_id, NULL,
    jsonb_build_object('sent_count', v_sent));
  RETURN v_sent;
END $$;

CREATE OR REPLACE FUNCTION public.notification_campaign_action(p_ids uuid[], p_operation text, p_reason text DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid; c public.notification_campaigns; v_cnt integer := 0;
BEGIN
  PERFORM public.assert_permission('notifications', 'edit');
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Select 1-100 items'; END IF;
  FOREACH v_id IN ARRAY p_ids LOOP
    SELECT * INTO c FROM public.notification_campaigns WHERE id = v_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Campaign not found'; END IF;
    IF p_operation = 'delete_draft' THEN
      IF c.status <> 'draft' THEN RAISE EXCEPTION 'Only unsent drafts can be deleted'; END IF;
      DELETE FROM public.notification_campaigns WHERE id = v_id;
    ELSIF p_operation = 'cancel_scheduled' THEN
      IF c.status <> 'scheduled' THEN RAISE EXCEPTION 'Only un-dispatched scheduled campaigns can be cancelled'; END IF;
      UPDATE public.notification_campaigns SET status = 'cancelled', updated_at = now() WHERE id = v_id;
    ELSE
      RAISE EXCEPTION 'Unsupported campaign operation %', p_operation;
    END IF;
    v_cnt := v_cnt + 1;
  END LOOP;
  RETURN v_cnt;
END $$;

-- 6. Saved Analytics & Report Views ------------------------------------------
CREATE OR REPLACE FUNCTION public.saved_view_list(p_page text)
RETURNS SETOF public.saved_views
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT * FROM public.saved_views
   WHERE page = p_page AND (profile_id = auth.uid() OR is_shared)
   ORDER BY created_at DESC;
END $$;

CREATE OR REPLACE FUNCTION public.saved_view_upsert(
  p_page      text,
  p_name      text,
  p_query     jsonb,
  p_is_shared boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '42501'; END IF;
  IF length(btrim(coalesce(p_name, ''))) < 2 THEN RAISE EXCEPTION 'View name required'; END IF;
  INSERT INTO public.saved_views (profile_id, page, name, query, is_shared)
  VALUES (auth.uid(), p_page, btrim(p_name), coalesce(p_query, '{}'::jsonb), coalesce(p_is_shared, false))
  ON CONFLICT (profile_id, page, name) DO UPDATE
    SET query = excluded.query, is_shared = excluded.is_shared
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.saved_view_delete(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  DELETE FROM public.saved_views
   WHERE id = p_id AND (profile_id = auth.uid() OR public.current_role_name() = 'super_admin');
END $$;

-- 7. Settings Categorization & Safe Default Reset ----------------------------
ALTER TABLE public.platform_settings
  ADD COLUMN IF NOT EXISTS category text NOT NULL DEFAULT 'general',
  ADD COLUMN IF NOT EXISTS default_value text,
  ADD COLUMN IF NOT EXISTS effective_from date DEFAULT current_date;

INSERT INTO public.platform_settings (key, value, default_value, description, category) VALUES
  ('club_name', 'Zytuna Knowledge Club', 'Zytuna Knowledge Club', 'Display name of the club on portals & receipts', 'general'),
  ('club_timezone', 'Asia/Kolkata', 'Asia/Kolkata', 'Display timezone for scheduled draws & receipts', 'general'),
  ('membership_auto_approve', 'false', 'false', 'Automatically approve newly submitted member profiles', 'membership'),
  ('chit_default_due_day', '24', '24', 'Default recurring monthly due day (1-28)', 'chit'),
  ('chit_default_grace_days', '0', '0', 'Default grace days before late marking (0-10)', 'chit'),
  ('chit_max_redraws_default', '1', '1', 'Default authorized redraw allowance per cycle', 'chit'),
  ('payment_require_utr', 'true', 'true', 'Require UTR/external ref for UPI/Bank transfers', 'payment'),
  ('dual_control_threshold_paise', '500000', '500000', 'Payouts above this amount require second approver', 'approval'),
  ('receipt_prefix', 'ZKC-RCPT', 'ZKC-RCPT', 'Receipt numbering prefix', 'receipt'),
  ('notif_d3_enabled', 'true', 'true', 'Send automatic chit reminder 3 days before due date', 'notifications'),
  ('session_idle_timeout_mins', '60', '60', 'Admin web idle lock reminder threshold (minutes)', 'security')
ON CONFLICT (key) DO UPDATE SET category = excluded.category, default_value = coalesce(platform_settings.default_value, excluded.default_value);

UPDATE public.platform_settings SET category = 'approval' WHERE key ILIKE '%approval%' OR key ILIKE '%dual%';
UPDATE public.platform_settings SET category = 'finance' WHERE key ILIKE '%receipt%' OR key ILIKE '%emergency%' OR key ILIKE '%finance%';
UPDATE public.platform_settings SET category = 'chit' WHERE key ILIKE 'chit%';

CREATE OR REPLACE FUNCTION public.settings_reset_defaults(p_category text, p_reason text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE v_count integer := 0; v_before jsonb;
BEGIN
  PERFORM public.assert_permission('settings', 'edit');
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN RAISE EXCEPTION 'Reason required' USING ERRCODE = '22023'; END IF;
  SELECT jsonb_object_agg(key, value) INTO v_before FROM public.platform_settings WHERE category = p_category;

  UPDATE public.platform_settings
     SET value = default_value, updated_at = now()
   WHERE category = p_category AND default_value IS NOT NULL AND value IS DISTINCT FROM default_value;
  GET DIAGNOSTICS v_count = ROW_COUNT;

  PERFORM public.write_audit('settings.reset_defaults', 'platform_settings', NULL, v_before,
    jsonb_build_object('category', p_category, 'reset_count', v_count, 'reason', btrim(p_reason)));
  RETURN v_count;
END $$;

-- 8. Grants ------------------------------------------------------------------
REVOKE ALL ON FUNCTION
  public.emergency_create_draft(uuid, text, bigint, integer, text),
  public.emergency_update_draft(uuid, text, bigint, integer, text, boolean),
  public.emergency_cancel_request(uuid, text),
  public.bulk_emergency_action(uuid[], text, text, text),
  public.zf_cancel_contribution(uuid, text),
  public.bulk_zythuna_action(uuid[], text, text, text),
  public.expense_create_draft(uuid, uuid, bigint, text, date, text, boolean, text),
  public.expense_update_draft(uuid, text, bigint, text, boolean, text, boolean),
  public.expense_cancel(uuid, text),
  public.bulk_expense_action(uuid[], text, text, text),
  public.bulk_wallet_freeze(uuid[], boolean, text, text),
  public.bulk_approval_reject(uuid[], text, text),
  public.notification_campaign_list(),
  public.notification_campaign_upsert(uuid, text, text, text, text, timestamptz),
  public.notification_campaign_dispatch(uuid),
  public.notification_campaign_action(uuid[], text, text),
  public.saved_view_list(text),
  public.saved_view_upsert(text, text, jsonb, boolean),
  public.saved_view_delete(uuid),
  public.settings_reset_defaults(text, text)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.emergency_create_draft(uuid, text, bigint, integer, text),
  public.emergency_update_draft(uuid, text, bigint, integer, text, boolean),
  public.emergency_cancel_request(uuid, text),
  public.bulk_emergency_action(uuid[], text, text, text),
  public.zf_cancel_contribution(uuid, text),
  public.bulk_zythuna_action(uuid[], text, text, text),
  public.expense_create_draft(uuid, uuid, bigint, text, date, text, boolean, text),
  public.expense_update_draft(uuid, text, bigint, text, boolean, text, boolean),
  public.expense_cancel(uuid, text),
  public.bulk_expense_action(uuid[], text, text, text),
  public.bulk_wallet_freeze(uuid[], boolean, text, text),
  public.bulk_approval_reject(uuid[], text, text),
  public.notification_campaign_list(),
  public.notification_campaign_upsert(uuid, text, text, text, text, timestamptz),
  public.notification_campaign_dispatch(uuid),
  public.notification_campaign_action(uuid[], text, text),
  public.saved_view_list(text),
  public.saved_view_upsert(text, text, jsonb, boolean),
  public.saved_view_delete(uuid),
  public.settings_reset_defaults(text, text)
TO authenticated;

COMMIT;
