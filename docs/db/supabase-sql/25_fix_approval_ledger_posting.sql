-- =============================================================================
-- 25_fix_approval_ledger_posting.sql — DEF-10 Hotfix Migration
-- Safe for both fresh DBs after 20 and already-migrated staging/production DBs.
-- Fixes:
--   1. approve_money_event(): replaces buggy `(memo IS NULL OR memo NOT LIKE '% intake')`
--      with `memo = 'final'` so exact `'intake'` entries NEVER masquerade as final
--      postings and skip final credit/debit legs (CHIT_INSTALLMENT, WALLET_TOPUP,
--      WALLET_WITHDRAWAL, EMERGENCY_CONTRIBUTION, EMERGENCY_REPAYMENT,
--      ZYTHUNA_CONTRIBUTION).
--   2. Adds read-only super_admin diagnostic RPC `audit_completed_missing_final_legs()`
--      to inspect any historical completed transactions missing final postings.
-- Does NOT alter historical ledger_entries or artificially modify fund balances.
-- =============================================================================

BEGIN;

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

  -- DEF-10 FIX: post_routed_legs records exact memo = 'intake' and memo = 'final'.
  -- Check memo = 'final' (NOT LIKE '% intake' previously matched exact 'intake'!).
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
  SELECT v_meta.member_id, 'Payment completed', c.name || ' · ' || (v_meta.amount_paise / 100)::text || ' INR', 'success'
    FROM public.transaction_categories c
   WHERE c.id = v_meta.category_id AND v_meta.member_id IS NOT NULL;

  RETURN 'completed';
END
$$;

-- Read-only diagnostic RPC listing any completed transactions missing final postings
-- (excluding transactions already remediated via linked_type = 'def10_remediation').
CREATE OR REPLACE FUNCTION public.audit_completed_missing_final_legs()
RETURNS TABLE (
  transaction_id    uuid,
  reference         text,
  category_code     text,
  module            text,
  member_id         uuid,
  amount_paise      bigint,
  final_debit_kind  text,
  final_credit_kind text,
  intake_legs_count bigint,
  final_legs_count  bigint,
  decided_at        timestamptz,
  created_at        timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  PERFORM public.assert_super_admin();

  RETURN QUERY
  SELECT tm.transaction_id,
         lt.reference,
         tc.code AS category_code,
         tm.module,
         tm.member_id,
         tm.amount_paise,
         cr.final_debit_kind,
         cr.final_credit_kind,
         (SELECT count(*) FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'intake') AS intake_legs_count,
         (SELECT count(*) FROM public.ledger_entries le WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final') AS final_legs_count,
         tm.decided_at,
         tm.created_at
    FROM public.transaction_meta tm
    JOIN public.ledger_transactions lt ON lt.id = tm.transaction_id
    JOIN public.transaction_categories tc ON tc.id = tm.category_id
    JOIN public.category_routing cr ON cr.category_id = tc.id
   WHERE tm.status = 'completed'
     AND tc.code NOT IN ('ADJUSTMENT', 'REVERSAL')
     AND cr.final_debit_kind IS NOT NULL
     AND cr.final_credit_kind IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM public.ledger_entries le
        WHERE le.transaction_id = tm.transaction_id AND le.memo = 'final'
     )
     AND NOT EXISTS (
       SELECT 1 FROM public.transaction_meta rm
        WHERE rm.linked_type = 'def10_remediation'
          AND rm.linked_id = tm.transaction_id
          AND rm.status = 'completed'
     )
   ORDER BY tm.created_at;
END
$$;

REVOKE ALL ON FUNCTION public.approve_money_event(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_money_event(uuid, text) TO authenticated;

REVOKE ALL ON FUNCTION public.audit_completed_missing_final_legs() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.audit_completed_missing_final_legs() TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
