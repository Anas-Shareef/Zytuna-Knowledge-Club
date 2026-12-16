-- =============================================================================
-- 18_upgrade_foundation.sql
-- Run after 01-17.
-- Foundation upgrade:
--   1. Custom Finance category metadata columns (custom_finance, description).
--   2. Chit group description/archive metadata + cycle scheduled_draw_at.
--   3. Zero-commission & slot/cycle guard on new chit groups (preserving legacy groups).
--   4. Update chit_create_group default commission to 0 bp immediately so guard is consistent.
--   5. Staged custom Finance category creation (zytuna_create_finance_category) and
--      internal bulk deactivation helper (granted after lock integration in 20).
-- =============================================================================

BEGIN;

-- 1. Schema additions ---------------------------------------------------------
ALTER TABLE public.transaction_categories
  ADD COLUMN IF NOT EXISTS custom_finance boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS description text;

ALTER TABLE public.chit_groups
  ADD COLUMN IF NOT EXISTS description text,
  ADD COLUMN IF NOT EXISTS archived_at timestamptz;

ALTER TABLE public.chit_cycles
  ADD COLUMN IF NOT EXISTS scheduled_draw_at timestamptz;

-- 2. Zero-commission & slot-cycle parity guard for new chit groups ------------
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

-- Expand receiver_method constraint to permit 'hybrid' alongside legacy 'auction','spin','manual'
DO $$
DECLARE
  v_cname text;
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
END
$$;

-- Align chit_create_group default to 0 bp before activating the trigger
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
  p_start_date                date DEFAULT current_date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_method text := lower(btrim(coalesce(p_receiver_method, 'hybrid')));
BEGIN
  PERFORM public.assert_permission('chit', 'create');
  IF coalesce(btrim(p_name), '') = '' THEN
    RAISE EXCEPTION 'Group name is required' USING ERRCODE = '22023';
  END IF;
  IF coalesce(p_commission_bp, 0) <> 0 THEN
    RAISE EXCEPTION 'New chit groups must have zero commission' USING ERRCODE = '23514';
  END IF;
  IF p_total_cycles IS DISTINCT FROM p_member_slots THEN
    RAISE EXCEPTION 'Total cycles must equal member slots' USING ERRCODE = '23514';
  END IF;
  IF v_method NOT IN ('spin', 'manual', 'hybrid') THEN
    RAISE EXCEPTION 'Receiver method must be spin, manual, or hybrid' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.chit_groups (
    name, status, total_cycles, member_slots, monthly_installment_paise,
    commission_bp, auction_method, due_day, grace_days, receiver_method,
    require_paid_up, max_redraws, start_date, created_by
  ) VALUES (
    btrim(p_name),
    'enrolling',
    p_total_cycles,
    p_member_slots,
    p_monthly_installment_paise,
    0,
    'lottery',
    p_due_day,
    p_grace_days,
    v_method,
    p_require_paid_up,
    p_max_redraws,
    p_start_date,
    auth.uid()
  )
  RETURNING id INTO v_id;

  IF p_start_date IS NOT NULL THEN
    PERFORM public.chit_schedule_cycles(v_id);
  END IF;

  PERFORM public.write_audit('chit.group_created', 'chit_group', v_id, NULL,
    jsonb_build_object('name', btrim(p_name), 'receiver_method', v_method, 'due_day', p_due_day, 'commission_bp', 0));
  RETURN v_id;
END
$$;

DROP TRIGGER IF EXISTS zytuna_guard_new_chit_commission ON public.chit_groups;
CREATE TRIGGER zytuna_guard_new_chit_commission
  BEFORE INSERT OR UPDATE OF commission_bp, total_cycles, member_slots, receiver_method
  ON public.chit_groups
  FOR EACH ROW
  EXECUTE FUNCTION public.zytuna_guard_new_chit_commission();

REVOKE ALL ON FUNCTION public.zytuna_guard_new_chit_commission() FROM PUBLIC, anon, authenticated;

-- 3. Staged custom Finance category creation ----------------------------------
CREATE OR REPLACE FUNCTION public.zytuna_create_finance_category(
  p_code        text,
  p_name        text,
  p_direction   text,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  v_id     uuid;
  v_code   text;
  v_name   text;
  v_module text;
BEGIN
  PERFORM public.assert_super_admin();
  v_code := upper(btrim(coalesce(p_code, '')));
  v_name := btrim(coalesce(p_name, ''));
  IF v_code !~ '^FIN_[A-Z0-9_]{3,48}$'
     OR length(v_name) NOT BETWEEN 2 AND 100
     OR p_direction IS NULL OR p_direction NOT IN ('in', 'out')
     OR length(coalesce(p_description, '')) > 1000 THEN
    RAISE EXCEPTION 'Invalid Finance category fields' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  IF EXISTS (SELECT 1 FROM public.transaction_categories WHERE code = v_code) THEN
    RAISE EXCEPTION 'Category code already exists' USING ERRCODE = '23505';
  END IF;
  IF EXISTS (SELECT 1 FROM public.transaction_categories WHERE lower(name) = lower(v_name)) THEN
    RAISE EXCEPTION 'Category name already exists' USING ERRCODE = '23505';
  END IF;

  v_module := CASE WHEN p_direction = 'in' THEN 'system' ELSE 'expenses' END;
  INSERT INTO public.transaction_categories (
    code, name, direction, module, requires_approval, is_active, custom_finance, description
  ) VALUES (
    v_code, v_name, p_direction, v_module, true, false, true, nullif(btrim(p_description), '')
  )
  RETURNING id INTO v_id;

  INSERT INTO public.category_routing (
    category_id, final_debit_kind, final_credit_kind, target_fund_module, auto_post
  ) VALUES (
    v_id,
    CASE WHEN p_direction = 'in' THEN 'bank' ELSE 'expense' END,
    CASE WHEN p_direction = 'in' THEN 'fee_income' ELSE 'bank' END,
    v_module,
    false
  );

  PERFORM public.write_audit('finance_category.staged', 'transaction_category', v_id, NULL,
    jsonb_build_object('code', v_code, 'name', v_name, 'direction', p_direction, 'active', false));
  RETURN v_id;
END
$$;

REVOKE ALL ON FUNCTION public.zytuna_create_finance_category(text, text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.zytuna_create_finance_category(text, text, text, text) TO authenticated;

-- Internal bulk deactivation helper (exposed after money-engine shared lock integration in 20)
CREATE OR REPLACE FUNCTION public.zytuna_bulk_deactivate_finance_categories(
  p_ids    uuid[],
  p_reason text
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  r       public.transaction_categories%ROWTYPE;
  v_count integer := 0;
BEGIN
  PERFORM public.assert_super_admin();
  IF coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 100
     OR array_position(p_ids, NULL::uuid) IS NOT NULL
     OR (SELECT count(DISTINCT x) FROM unnest(p_ids) AS t(x)) <> cardinality(p_ids)
     OR length(btrim(coalesce(p_reason, ''))) NOT BETWEEN 5 AND 1000 THEN
    RAISE EXCEPTION 'Invalid selection or reason' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('zytuna-finance-categories', 0));
  FOR r IN
    SELECT * FROM public.transaction_categories WHERE id = ANY(p_ids) ORDER BY id FOR UPDATE
  LOOP
    IF NOT r.custom_finance OR NOT r.is_active THEN
      RAISE EXCEPTION 'Only active custom Finance categories can be deactivated' USING ERRCODE = '23514';
    END IF;
    IF EXISTS (SELECT 1 FROM public.transaction_meta WHERE category_id = r.id AND status = 'pending') THEN
      RAISE EXCEPTION 'Category has pending financial records' USING ERRCODE = '23514';
    END IF;
    UPDATE public.transaction_categories SET is_active = false, updated_at = now() WHERE id = r.id;
    PERFORM public.write_audit('finance_category.deactivated', 'transaction_category', r.id,
      jsonb_build_object('active', true), jsonb_build_object('active', false, 'reason', btrim(p_reason)));
    v_count := v_count + 1;
  END LOOP;

  IF v_count <> cardinality(p_ids) THEN
    RAISE EXCEPTION 'Unknown category in selection' USING ERRCODE = '22023';
  END IF;
  RETURN v_count;
END
$$;

REVOKE ALL ON FUNCTION public.zytuna_bulk_deactivate_finance_categories(uuid[], text) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
