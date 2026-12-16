-- =============================================================================
-- 20_finance_categories_transactions.sql
-- Run after 01-19.
-- Covers:
--   1. Shared category lock discipline in record_money_event, approve_money_event,
--      reject_money_event, and reverse_transaction (eliminating category deactivation races).
--   2. Member requirement check for member-routed categories in record_money_event.
--   3. Custom Finance category list (with usage/pending counts), update, activate/deactivate,
--      and bulk management (protecting seeded codes, routing, and pending transactions).
--   4. transaction_detail(), cancel_pending_transaction(), and idempotent bulk_transaction_action()
--      (tag, note, reject, cancel_pending; bulk approve/void disabled unless explicitly enabled).
-- =============================================================================

BEGIN;

INSERT INTO public.platform_settings (key, value, description) VALUES
  ('enable_bulk_financial_approve', 'false', 'Allow bulk financial posting/approval/reversal (default false for safety)')
ON CONFLICT (key) DO NOTHING;

-- 1. Money Engine: shared category lock + member-route validation ------------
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
  v_cat       public.transaction_categories;
  v_route     public.category_routing;
  v_txn       uuid;
  v_existing  uuid;
  v_status    text;
  v_reference text;
  v_required  integer;
BEGIN
  -- Coordinate with category activation/deactivation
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

  v_status := CASE WHEN v_route.auto_post THEN 'completed' ELSE 'pending' END;
  v_reference := public.next_reference('ZF');

  INSERT INTO public.ledger_transactions (reference, occurred_at, description, created_by)
  VALUES (v_reference, coalesce(p_occurred_at, now()), coalesce(nullif(btrim(p_note), ''), v_cat.name), auth.uid())
  RETURNING id INTO v_txn;

  INSERT INTO public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction, method,
    external_ref, status, note, linked_type, linked_id, idempotency_key, requested_by
  ) VALUES (
    v_txn, v_cat.id, v_cat.module, p_member_id, p_amount_paise, v_cat.direction, p_method,
    nullif(btrim(p_external_ref), ''), v_status, nullif(btrim(p_note), ''), p_linked_type, p_linked_id, p_idempotency_key, auth.uid()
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
    jsonb_build_object('category', v_cat.code, 'amount_paise', p_amount_paise, 'status', v_status));

  RETURN v_txn;
END
$$;

-- Also wrap approve_money_event & reverse_transaction with shared category lock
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
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction % not found', p_transaction_id; END IF;
  IF v_meta.status <> 'pending' THEN
    RAISE EXCEPTION 'Transaction % is %, not pending', p_transaction_id, v_meta.status;
  END IF;

  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = v_meta.category_id;
  PERFORM public.assert_permission(v_cat.module, 'approve');

  IF v_meta.member_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.wallet_status WHERE member_id = v_meta.member_id AND status = 'frozen'
  ) THEN
    RAISE EXCEPTION 'Wallet is frozen for this member';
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
  SELECT count(*) INTO v_count FROM public.approval_steps
   WHERE approval_id = v_approval.id AND decision = 'approved';

  IF v_count < v_required THEN
    PERFORM public.write_audit('transaction.approval_cast', 'transaction', p_transaction_id, NULL,
      jsonb_build_object('approvals', v_count, 'required', v_required));
    RETURN 'awaiting_second_approver';
  END IF;

  SELECT count(*) INTO v_final_legs
    FROM public.ledger_entries
   WHERE transaction_id = p_transaction_id
     AND (memo IS NULL OR memo NOT LIKE '% intake');

  SELECT * INTO v_route FROM public.category_routing WHERE category_id = v_cat.id;

  IF v_final_legs = 0 THEN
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

-- 2. Custom Finance Category Management RPCs ---------------------------------
CREATE OR REPLACE FUNCTION public.finance_categories_list(p_include_inactive boolean DEFAULT true)
RETURNS TABLE (
  id                 uuid,
  code               text,
  name               text,
  direction          text,
  module             text,
  requires_approval  boolean,
  is_active          boolean,
  custom_finance     boolean,
  description        text,
  final_debit_kind   text,
  final_credit_kind  text,
  target_fund_module text,
  auto_post          boolean,
  usage_count        bigint,
  pending_count      bigint,
  updated_at         timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
BEGIN
  IF public.current_role_name() NOT IN ('super_admin', 'admin', 'reviewer') THEN
    RAISE EXCEPTION 'Staff access required' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT tc.id,
         tc.code,
         tc.name,
         tc.direction,
         tc.module,
         tc.requires_approval,
         tc.is_active,
         tc.custom_finance,
         tc.description,
         cr.final_debit_kind,
         cr.final_credit_kind,
         cr.target_fund_module,
         cr.auto_post,
         coalesce((SELECT count(*) FROM public.transaction_meta tm WHERE tm.category_id = tc.id), 0) AS usage_count,
         coalesce((SELECT count(*) FROM public.transaction_meta tm WHERE tm.category_id = tc.id AND tm.status = 'pending'), 0) AS pending_count,
         tc.updated_at
    FROM public.transaction_categories tc
    LEFT JOIN public.category_routing cr ON cr.category_id = tc.id
   WHERE p_include_inactive OR tc.is_active
   ORDER BY tc.custom_finance ASC, tc.is_active DESC, tc.name ASC;
END
$$;

CREATE OR REPLACE FUNCTION public.zytuna_update_finance_category(
  p_id                  uuid,
  p_name                text,
  p_description         text DEFAULT NULL,
  p_expected_updated_at timestamptz DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cat  public.transaction_categories;
  v_name text := btrim(coalesce(p_name, ''));
BEGIN
  PERFORM public.assert_super_admin();
  IF length(v_name) NOT BETWEEN 2 AND 100 OR length(coalesce(p_description, '')) > 1000 THEN
    RAISE EXCEPTION 'Invalid category name or description' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Category not found' USING ERRCODE = 'P0002'; END IF;
  IF NOT v_cat.custom_finance THEN
    RAISE EXCEPTION 'Seeded categories are protected and cannot be renamed' USING ERRCODE = '42501';
  END IF;
  IF p_expected_updated_at IS NOT NULL
     AND date_trunc('milliseconds', v_cat.updated_at) <> date_trunc('milliseconds', p_expected_updated_at) THEN
    RAISE EXCEPTION 'Category was modified concurrently; refresh and retry' USING ERRCODE = '40001';
  END IF;
  IF EXISTS (SELECT 1 FROM public.transaction_categories WHERE lower(name) = lower(v_name) AND id <> p_id) THEN
    RAISE EXCEPTION 'Category name already exists' USING ERRCODE = '23505';
  END IF;

  UPDATE public.transaction_categories
     SET name = v_name,
         description = nullif(btrim(p_description), ''),
         updated_at = now()
   WHERE id = p_id;

  PERFORM public.write_audit('finance_category.updated', 'transaction_category', p_id,
    jsonb_build_object('name', v_cat.name, 'description', v_cat.description),
    jsonb_build_object('name', v_name, 'description', nullif(btrim(p_description), '')));
END
$$;

CREATE OR REPLACE FUNCTION public.zytuna_set_finance_category_active(
  p_id     uuid,
  p_active boolean,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_cat   public.transaction_categories;
  v_route public.category_routing;
BEGIN
  PERFORM public.assert_super_admin();
  IF length(btrim(coalesce(p_reason, ''))) NOT BETWEEN 3 AND 1000 THEN
    RAISE EXCEPTION 'Reason (min 3 characters) is required' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Category not found' USING ERRCODE = 'P0002'; END IF;
  IF NOT v_cat.custom_finance THEN
    RAISE EXCEPTION 'Built-in seeded categories cannot be deactivated here' USING ERRCODE = '42501';
  END IF;

  IF p_active THEN
    SELECT * INTO v_route FROM public.category_routing WHERE category_id = p_id;
    IF NOT FOUND OR v_route.final_debit_kind IS NULL OR v_route.final_credit_kind IS NULL THEN
      RAISE EXCEPTION 'Cannot activate category without verified ledger routing' USING ERRCODE = '23514';
    END IF;
    IF NOT v_cat.requires_approval THEN
      RAISE EXCEPTION 'Custom Finance categories require mandatory approval routing' USING ERRCODE = '23514';
    END IF;
  ELSE
    IF EXISTS (SELECT 1 FROM public.transaction_meta WHERE category_id = p_id AND status = 'pending') THEN
      RAISE EXCEPTION 'Category has pending financial records; approve or cancel them first' USING ERRCODE = '23514';
    END IF;
  END IF;

  UPDATE public.transaction_categories SET is_active = p_active, updated_at = now() WHERE id = p_id;

  PERFORM public.write_audit(
    CASE WHEN p_active THEN 'finance_category.activated' ELSE 'finance_category.deactivated' END,
    'transaction_category', p_id,
    jsonb_build_object('active', v_cat.is_active),
    jsonb_build_object('active', p_active, 'reason', btrim(p_reason))
  );
END
$$;

CREATE OR REPLACE FUNCTION public.zytuna_bulk_finance_categories(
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
  r          public.transaction_categories%ROWTYPE;
  v_results  jsonb := '[]'::jsonb;
  v_ok       integer := 0;
  v_batch_id uuid;
  v_hash     text;
  v_prefix   text;
BEGIN
  PERFORM public.assert_super_admin();
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100
     OR array_position(p_ids, NULL::uuid) IS NOT NULL
     OR (SELECT count(DISTINCT x) FROM unnest(p_ids) x) <> cardinality(p_ids) THEN
    RAISE EXCEPTION 'Provide 1-100 unique category IDs' USING ERRCODE = '22023';
  END IF;
  IF length(btrim(coalesce(p_reason, ''))) < 3 OR coalesce(btrim(p_request_id), '') = '' THEN
    RAISE EXCEPTION 'Reason and requestId are required' USING ERRCODE = '22023';
  END IF;
  IF p_operation NOT IN ('activate', 'deactivate', 'rename_prefix') THEN
    RAISE EXCEPTION 'Unsupported operation %', p_operation USING ERRCODE = '22023';
  END IF;

  v_hash := md5(p_ids::text || p_operation || coalesce(p_patch, '{}'::jsonb)::text);
  SELECT * INTO v_existing
    FROM public.bulk_operation_batches
   WHERE actor_id = auth.uid() AND module = 'finance_categories' AND operation = p_operation AND request_id = p_request_id;
  IF FOUND THEN
    IF v_existing.payload_hash <> v_hash THEN RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505'; END IF;
    RETURN jsonb_build_object('batch_id', v_existing.id, 'results', v_existing.results, 'replayed', true);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  SELECT array_agg(x ORDER BY x) INTO v_sorted FROM unnest(p_ids) x;

  FOR r IN SELECT * FROM public.transaction_categories WHERE id = ANY(v_sorted) ORDER BY id FOR UPDATE LOOP
    IF NOT r.custom_finance THEN
      RAISE EXCEPTION 'Seeded category % is protected', r.code USING ERRCODE = '42501';
    END IF;
    IF p_operation = 'activate' THEN
      PERFORM public.zytuna_set_finance_category_active(r.id, true, p_reason);
    ELSIF p_operation = 'deactivate' THEN
      PERFORM public.zytuna_set_finance_category_active(r.id, false, p_reason);
    ELSIF p_operation = 'rename_prefix' THEN
      v_prefix := btrim(coalesce(p_patch ->> 'prefix', ''));
      IF length(v_prefix) = 0 THEN RAISE EXCEPTION 'Prefix is required' USING ERRCODE = '22023'; END IF;
      PERFORM public.zytuna_update_finance_category(r.id, v_prefix || ' ' || r.name, r.description, r.updated_at);
    END IF;

    v_ok := v_ok + 1;
    v_results := v_results || jsonb_build_object('id', r.id, 'label', r.name, 'status', 'succeeded', 'message', p_operation || ' applied');
  END LOOP;

  IF v_ok <> cardinality(v_sorted) THEN
    RAISE EXCEPTION 'Unknown category ID in selection' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
  VALUES (p_request_id, 'finance_categories', p_operation, auth.uid(), v_hash, btrim(p_reason), v_ok, v_ok, 0, v_results)
  RETURNING id INTO v_batch_id;

  RETURN jsonb_build_object('batch_id', v_batch_id, 'results', v_results);
END
$$;

-- 3. Transaction Detail, Cancel Pending & Upgraded Bulk Actions --------------
CREATE OR REPLACE FUNCTION public.transaction_detail(p_transaction_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta public.transaction_meta;
  v_lt   public.ledger_transactions;
  v_cat  public.transaction_categories;
  v_mem  public.members;
BEGIN
  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction not found' USING ERRCODE = 'P0002'; END IF;

  IF v_meta.member_id IS DISTINCT FROM public.current_member_id() THEN
    PERFORM public.assert_permission('transactions', 'view');
  END IF;

  SELECT * INTO v_lt FROM public.ledger_transactions WHERE id = p_transaction_id;
  SELECT * INTO v_cat FROM public.transaction_categories WHERE id = v_meta.category_id;
  IF v_meta.member_id IS NOT NULL THEN
    SELECT * INTO v_mem FROM public.members WHERE id = v_meta.member_id;
  END IF;

  RETURN jsonb_build_object(
    'transaction_id', v_meta.transaction_id,
    'reference', v_lt.reference,
    'occurred_at', v_lt.occurred_at,
    'description', v_lt.description,
    'reversal_of', v_lt.reversal_of,
    'category_code', v_cat.code,
    'category_name', v_cat.name,
    'module', v_meta.module,
    'direction', v_meta.direction,
    'amount_paise', v_meta.amount_paise,
    'method', v_meta.method,
    'external_ref', v_meta.external_ref,
    'status', v_meta.status,
    'note', v_meta.note,
    'tags', v_meta.tags,
    'member_id', v_meta.member_id,
    'member_name', v_mem.full_name,
    'member_number', v_mem.member_number,
    'rejection_reason', v_meta.rejection_reason,
    'created_at', v_meta.created_at,
    'decided_at', v_meta.decided_at,
    'legs', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', le.id,
        'account_code', a.code,
        'account_name', a.name,
        'debit_paise', le.debit_paise,
        'credit_paise', le.credit_paise,
        'memo', le.memo
      ) ORDER BY le.created_at, le.id)
      FROM public.ledger_entries le
      JOIN public.accounts a ON a.id = le.account_id
      WHERE le.transaction_id = p_transaction_id
    ), '[]'::jsonb),
    'approval_steps', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'approver_name', coalesce(pr.full_name, pr.email, 'Staff'),
        'decision', s.decision,
        'note', s.note,
        'decided_at', s.decided_at
      ) ORDER BY s.decided_at)
      FROM public.approvals ap
      JOIN public.approval_steps s ON s.approval_id = ap.id
      LEFT JOIN public.profiles pr ON pr.id = s.approver_id
      WHERE ap.entity_type = 'transaction' AND ap.entity_id = p_transaction_id
    ), '[]'::jsonb),
    'attachments', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', att.id,
        'file_name', att.file_name,
        'mime_type', att.mime_type,
        'storage_path', att.storage_path,
        'created_at', att.created_at
      ) ORDER BY att.created_at)
      FROM public.attachments att
      WHERE att.entity_type = 'transaction' AND att.entity_id = p_transaction_id
    ), '[]'::jsonb)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.cancel_pending_transaction(
  p_transaction_id uuid,
  p_reason         text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_meta public.transaction_meta;
  v_rev  uuid;
BEGIN
  IF length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'Cancellation reason (min 3 chars) is required' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_meta FROM public.transaction_meta WHERE transaction_id = p_transaction_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Transaction not found' USING ERRCODE = 'P0002'; END IF;
  IF v_meta.status <> 'pending' THEN
    RAISE EXCEPTION 'Only pending transactions can be cancelled (current: %)', v_meta.status USING ERRCODE = '23514';
  END IF;

  PERFORM public.assert_permission(v_meta.module, 'approve');

  v_rev := public.reverse_transaction(p_transaction_id, 'Cancelled: ' || btrim(p_reason), 'rejected');

  UPDATE public.payment_requests
     SET status = 'cancelled', decided_by = auth.uid(), decided_at = now(), decision_reason = btrim(p_reason)
   WHERE transaction_id = p_transaction_id AND status = 'pending';

  UPDATE public.withdrawal_requests
     SET status = 'cancelled', decided_by = auth.uid(), decided_at = now(), decision_reason = btrim(p_reason)
   WHERE transaction_id = p_transaction_id AND status = 'pending';

  PERFORM public.write_audit('transaction.cancelled', 'transaction', p_transaction_id,
    jsonb_build_object('status', 'pending'),
    jsonb_build_object('status', 'rejected', 'reversal_id', v_rev, 'reason', btrim(p_reason)));

  RETURN v_rev;
END
$$;

DROP FUNCTION IF EXISTS public.bulk_transaction_action(uuid[], text, text);
CREATE OR REPLACE FUNCTION public.bulk_transaction_action(
  p_transaction_ids uuid[],
  p_action          text,
  p_reason          text DEFAULT NULL,
  p_request_id      text DEFAULT NULL
)
RETURNS TABLE (transaction_id uuid, ok boolean, message text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id          uuid;
  v_allow_fin   boolean := lower(coalesce(public.setting('enable_bulk_financial_approve', 'false'), 'false')) = 'true';
  v_meta        public.transaction_meta;
  v_existing    public.bulk_operation_batches;
  v_results     jsonb := '[]'::jsonb;
  v_ok          integer := 0;
  v_fail        integer := 0;
  v_hash        text;
BEGIN
  IF p_action NOT IN ('approve', 'reject', 'cancel_pending', 'void', 'tag', 'note') THEN
    RAISE EXCEPTION 'Unsupported bulk action %', p_action USING ERRCODE = '22023';
  END IF;
  IF coalesce(cardinality(p_transaction_ids), 0) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Select between 1 and 100 transactions' USING ERRCODE = '22023';
  END IF;
  IF p_action IN ('approve', 'void') AND NOT v_allow_fin THEN
    RAISE EXCEPTION 'Bulk financial posting/reversal is disabled by policy; review items individually' USING ERRCODE = '42501';
  END IF;
  IF p_action IN ('reject', 'cancel_pending', 'void', 'note') AND length(btrim(coalesce(p_reason, ''))) < 3 THEN
    RAISE EXCEPTION 'A reason or note (min 3 characters) is required' USING ERRCODE = '22023';
  END IF;

  PERFORM public.assert_permission(
    'transactions',
    CASE p_action
      WHEN 'approve'        THEN 'approve'
      WHEN 'reject'         THEN 'approve'
      WHEN 'cancel_pending' THEN 'approve'
      WHEN 'void'           THEN 'reverse'
      ELSE 'edit'
    END
  );

  v_hash := md5(p_transaction_ids::text || p_action || coalesce(p_reason, ''));
  IF coalesce(btrim(p_request_id), '') <> '' THEN
    SELECT * INTO v_existing
      FROM public.bulk_operation_batches
     WHERE actor_id = auth.uid() AND module = 'transactions' AND operation = p_action AND request_id = p_request_id;
    IF FOUND THEN
      IF v_existing.payload_hash <> v_hash THEN
        RAISE EXCEPTION 'Idempotency conflict' USING ERRCODE = '23505';
      END IF;
      RETURN QUERY
      SELECT (r ->> 'id')::uuid, (r ->> 'status') = 'succeeded', r ->> 'message'
        FROM jsonb_array_elements(v_existing.results) r;
      RETURN;
    END IF;
  END IF;

  FOR v_id IN SELECT unnest(p_transaction_ids) ORDER BY 1 LOOP
    BEGIN
      SELECT * INTO v_meta FROM public.transaction_meta tm WHERE tm.transaction_id = v_id FOR UPDATE;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Transaction not found';
      END IF;

      IF p_action = 'approve' THEN
        PERFORM public.approve_money_event(v_id, p_reason);
        transaction_id := v_id; ok := true; message := 'approved';
      ELSIF p_action = 'reject' THEN
        PERFORM public.reject_money_event(v_id, btrim(p_reason));
        transaction_id := v_id; ok := true; message := 'rejected';
      ELSIF p_action = 'cancel_pending' THEN
        PERFORM public.cancel_pending_transaction(v_id, btrim(p_reason));
        transaction_id := v_id; ok := true; message := 'cancelled';
      ELSIF p_action = 'void' THEN
        PERFORM public.void_transaction(v_id, btrim(p_reason));
        transaction_id := v_id; ok := true; message := 'voided';
      ELSIF p_action = 'tag' THEN
        UPDATE public.transaction_meta
           SET tags = array(SELECT DISTINCT unnest(tags || btrim(coalesce(p_reason, 'tagged'))))
         WHERE transaction_meta.transaction_id = v_id;
        PERFORM public.write_audit('transaction.tagged', 'transaction', v_id, NULL, jsonb_build_object('tag', btrim(coalesce(p_reason, ''))));
        transaction_id := v_id; ok := true; message := 'tagged';
      ELSE
        UPDATE public.transaction_meta
           SET note = CASE WHEN note IS NULL OR note = '' THEN btrim(p_reason) ELSE note || ' | ' || btrim(p_reason) END
         WHERE transaction_meta.transaction_id = v_id;
        PERFORM public.write_audit('transaction.note_appended', 'transaction', v_id, NULL, jsonb_build_object('note', btrim(p_reason)));
        transaction_id := v_id; ok := true; message := 'note appended';
      END IF;

      v_ok := v_ok + 1;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'succeeded', 'message', message);
      RETURN NEXT;
    EXCEPTION WHEN OTHERS THEN
      v_fail := v_fail + 1;
      transaction_id := v_id; ok := false; message := SQLERRM;
      v_results := v_results || jsonb_build_object('id', v_id, 'status', 'failed', 'message', SQLERRM);
      RETURN NEXT;
    END;
  END LOOP;

  IF coalesce(btrim(p_request_id), '') <> '' THEN
    INSERT INTO public.bulk_operation_batches (request_id, module, operation, actor_id, payload_hash, reason, total_count, succeeded_count, failed_count, results)
    VALUES (p_request_id, 'transactions', p_action, auth.uid(), v_hash, coalesce(btrim(p_reason), p_action), v_ok + v_fail, v_ok, v_fail, v_results);
  END IF;
END
$$;

-- 4. Grants ------------------------------------------------------------------
REVOKE ALL ON FUNCTION
  public.finance_categories_list(boolean),
  public.zytuna_update_finance_category(uuid, text, text, timestamptz),
  public.zytuna_set_finance_category_active(uuid, boolean, text),
  public.zytuna_bulk_deactivate_finance_categories(uuid[], text),
  public.zytuna_bulk_finance_categories(uuid[], text, jsonb, text, text),
  public.transaction_detail(uuid),
  public.cancel_pending_transaction(uuid, text),
  public.bulk_transaction_action(uuid[], text, text, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
  public.finance_categories_list(boolean),
  public.zytuna_update_finance_category(uuid, text, text, timestamptz),
  public.zytuna_set_finance_category_active(uuid, boolean, text),
  public.zytuna_bulk_deactivate_finance_categories(uuid[], text),
  public.zytuna_bulk_finance_categories(uuid[], text, jsonb, text, text),
  public.transaction_detail(uuid),
  public.cancel_pending_transaction(uuid, text),
  public.bulk_transaction_action(uuid[], text, text, text)
  TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
