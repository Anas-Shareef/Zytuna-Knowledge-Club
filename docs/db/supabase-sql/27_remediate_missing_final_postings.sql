-- =============================================================================
-- 27_remediate_missing_final_postings.sql — Audited Historical Backfill Function
-- Safe by design:
--   * Installing this migration ONLY creates the `remediate_missing_final_postings`
--     function (super_admin only). It mutates ZERO historical records by itself!
--   * Never alters or deletes any existing ledger_transactions / ledger_entries.
--   * Only executes backfill AFTER you inspect 26_reconcile_missing_final_postings_report.sql
--     and explicitly invoke the function with reviewed transaction_ids & reason.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.remediate_missing_final_postings(
  p_transaction_ids       uuid[],
  p_owner_approval_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_tid       uuid;
  v_meta      public.transaction_meta;
  v_orig_ref  text;
  v_cat       public.transaction_categories;
  v_route     public.category_routing;
  v_adj_cat   uuid;
  v_rem_txn   uuid;
  v_rem_ref   text;
  v_fixed     integer := 0;
  v_results   jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.assert_super_admin();

  IF coalesce(cardinality(p_transaction_ids), 0) = 0 THEN
    RAISE EXCEPTION 'Provide at least one reviewed transaction_id' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_owner_approval_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Explicit owner approval reason (min 10 chars) is required' USING ERRCODE = '22023';
  END IF;

  SELECT id INTO v_adj_cat FROM public.transaction_categories WHERE code = 'ADJUSTMENT';
  IF v_adj_cat IS NULL THEN
    RAISE EXCEPTION 'ADJUSTMENT category missing' USING ERRCODE = 'P0002';
  END IF;

  FOREACH v_tid IN ARRAY p_transaction_ids LOOP
    SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = v_tid FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Transaction % not found', v_tid USING ERRCODE = 'P0002';
    END IF;
    IF v_meta.status <> 'completed' THEN
      RAISE EXCEPTION 'Transaction % status is %, expected completed', v_tid, v_meta.status USING ERRCODE = '23514';
    END IF;

    SELECT reference INTO v_orig_ref FROM public.ledger_transactions WHERE id = v_tid;
    SELECT * INTO v_cat FROM public.transaction_categories WHERE id = v_meta.category_id;
    SELECT * INTO v_route FROM public.category_routing WHERE category_id = v_cat.id;

    IF v_cat.code IN ('ADJUSTMENT', 'REVERSAL') THEN
      RAISE EXCEPTION 'Cannot remediate % category transaction %', v_cat.code, v_tid USING ERRCODE = '23514';
    END IF;
    IF v_route.final_debit_kind IS NULL OR v_route.final_credit_kind IS NULL THEN
      RAISE EXCEPTION 'Category % has no final route configured', v_cat.code USING ERRCODE = '23514';
    END IF;
    IF EXISTS (SELECT 1 FROM public.ledger_entries WHERE transaction_id = v_tid AND memo = 'final') THEN
      RAISE EXCEPTION 'Transaction % already has final ledger entries', v_tid USING ERRCODE = '23505';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.transaction_meta
       WHERE linked_type = 'def10_remediation' AND linked_id = v_tid AND status = 'completed'
    ) THEN
      RAISE EXCEPTION 'Transaction % was already remediated', v_tid USING ERRCODE = '23505';
    END IF;

    -- Append a NEW balanced immutable ledger transaction for the missing final legs
    v_rem_ref := public.next_reference('ZF-RM');
    INSERT INTO public.ledger_transactions (reference, occurred_at, description, created_by)
    VALUES (
      v_rem_ref,
      now(),
      format('DEF-10 Remediation of %s (%s): %s', coalesce(v_orig_ref, v_tid::text), v_cat.code, btrim(p_owner_approval_reason)),
      auth.uid()
    )
    RETURNING id INTO v_rem_txn;

    INSERT INTO public.transaction_meta (
      transaction_id, category_id, module, member_id, amount_paise, direction, method,
      status, note, linked_type, linked_id, requested_by, decided_by, decided_at
    ) VALUES (
      v_rem_txn, v_adj_cat, v_meta.module, v_meta.member_id, v_meta.amount_paise, 'internal', v_meta.method,
      'completed', btrim(p_owner_approval_reason), 'def10_remediation', v_tid, auth.uid(), auth.uid(), now()
    );

    PERFORM public.post_routed_legs(v_rem_txn, v_route, v_meta.member_id, v_meta.amount_paise, 'final');
    PERFORM public.assert_balanced(v_rem_txn);

    PERFORM public.write_audit(
      'def10.final_posting_remediated',
      'transaction',
      v_tid,
      jsonb_build_object('missing_final', true, 'orig_ref', v_orig_ref, 'category', v_cat.code),
      jsonb_build_object('remediation_tx', v_rem_txn, 'remediation_ref', v_rem_ref,
                         'amount_paise', v_meta.amount_paise, 'reason', btrim(p_owner_approval_reason))
    );

    v_fixed := v_fixed + 1;
    v_results := v_results || jsonb_build_object(
      'original_tx_id', v_tid,
      'original_ref', v_orig_ref,
      'remediation_tx_id', v_rem_txn,
      'remediation_ref', v_rem_ref,
      'category', v_cat.code,
      'amount_paise', v_meta.amount_paise
    );
  END LOOP;

  RETURN jsonb_build_object('remediated_count', v_fixed, 'items', v_results);
END
$$;

REVOKE ALL ON FUNCTION public.remediate_missing_final_postings(uuid[], text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.remediate_missing_final_postings(uuid[], text) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;

-- =============================================================================
-- MANUAL EXECUTION STEP (ONLY AFTER REVIEWING REPORT 26 AND OWNER APPROVAL):
-- Uncomment and supply exact reviewed transaction UUIDs from Step 3 of Script 26:
--
-- SELECT public.remediate_missing_final_postings(
--   ARRAY[
--     '00000000-0000-0000-0000-000000000000'::uuid
--   ],
--   'Owner approved DEF-10 missing final posting backfill after report 26 inspection'
-- );
-- =============================================================================
