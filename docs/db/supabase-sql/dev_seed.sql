-- =============================================================================
-- dev_seed.sql  —  DEVELOPMENT / STAGING ONLY (NEVER RUN IN PRODUCTION)
-- Seeds clearly-labelled sample members, chit group with monthly 24th cycles,
-- installments, and wallet/fund transactions through the real ledger pipeline.
-- Run as postgres / service_role in Supabase SQL Editor AFTER blocks 01-17.
-- =============================================================================

do $$
declare
  v_m1 uuid; v_m2 uuid; v_m3 uuid; v_m4 uuid;
  v_grp uuid; v_c1 uuid; v_c2 uuid;
  v_txn uuid;
  v_cat_topup uuid; v_cat_zf uuid; v_cat_em uuid;
  v_route record;
begin
  -- Guard: skip if demo members already exist
  if exists (select 1 from public.members where email = 'asha.dev@zytuna.example') then
    raise notice 'dev_seed already applied — skipping.';
    return;
  end if;

  insert into public.members (full_name, email, phone, status, approval_status, member_number, approved_at)
  values ('Asha Nair (Dev)', 'asha.dev@zytuna.example', '+91 98000 00001', 'active', 'approved', 'ZKC-9001', now())
  returning id into v_m1;

  insert into public.members (full_name, email, phone, status, approval_status, member_number, approved_at)
  values ('Ravi Menon (Dev)', 'ravi.dev@zytuna.example', '+91 98000 00002', 'active', 'approved', 'ZKC-9002', now())
  returning id into v_m2;

  insert into public.members (full_name, email, phone, status, approval_status, member_number, approved_at)
  values ('Meera Das (Dev)', 'meera.dev@zytuna.example', '+91 98000 00003', 'active', 'approved', 'ZKC-9003', now())
  returning id into v_m3;

  insert into public.members (full_name, email, phone, status, approval_status)
  values ('Amina Rahman (Pending Dev)', 'amina.pending@zytuna.example', '+91 98000 00004', 'active', 'pending')
  returning id into v_m4;

  perform public.ensure_member_wallet(v_m1);
  perform public.ensure_member_wallet(v_m2);
  perform public.ensure_member_wallet(v_m3);

  -- Create a sample 3-member Chit Group due on the 24th with spin draw
  insert into public.chit_groups (
    name, status, total_cycles, member_slots, monthly_installment_paise,
    commission_bp, auction_method, due_day, grace_days, receiver_method,
    require_paid_up, max_redraws, start_date
  ) values (
    'Zytuna Monthly Chit (Dev)', 'active', 6, 3, 50000,
    500, 'lottery', 24, 0, 'spin', true, 1, date_trunc('month', current_date)::date
  ) returning id into v_grp;

  insert into public.chit_members (group_id, member_id, ticket_no, status) values
    (v_grp, v_m1, 1, 'active'),
    (v_grp, v_m2, 2, 'active'),
    (v_grp, v_m3, 3, 'active');

  insert into public.chit_cycles (group_id, cycle_no, due_date, status)
  values (v_grp, 1, (date_trunc('month', current_date) + interval '23 days')::date, 'open')
  returning id into v_c1;

  insert into public.chit_cycles (group_id, cycle_no, due_date, status)
  values (v_grp, 2, (date_trunc('month', current_date) + interval '1 month 23 days')::date, 'open')
  returning id into v_c2;

  insert into public.chit_installments (group_id, cycle_id, member_id, amount_paise, due_date, status)
  values
    (v_grp, v_c1, v_m1, 50000, (date_trunc('month', current_date) + interval '23 days')::date, 'paid'),
    (v_grp, v_c1, v_m2, 50000, (date_trunc('month', current_date) + interval '23 days')::date, 'paid'),
    (v_grp, v_c1, v_m3, 50000, (date_trunc('month', current_date) + interval '23 days')::date, 'pending');

  -- Post balanced ledger entries for sample wallet top-ups & Zytuna contributions
  select id into v_cat_topup from public.transaction_categories where code = 'WALLET_TOPUP';
  select id into v_cat_zf from public.transaction_categories where code = 'ZYTHUNA_CONTRIBUTION';
  select id into v_cat_em from public.transaction_categories where code = 'EMERGENCY_CONTRIBUTION';

  insert into public.ledger_transactions (reference, description)
  values ('ZF-DEV-0001', 'Dev seed wallet top-up') returning id into v_txn;
  insert into public.transaction_meta (transaction_id, category_id, module, member_id, amount_paise, direction, method, status, note)
  values (v_txn, v_cat_topup, 'wallet', v_m1, 500000, 'in', 'upi', 'completed', 'Dev seed top-up');
  perform public.post_leg(v_txn, (select id from public.accounts where code = 'SYS-BANK'), 500000, 'debit', 'final');
  perform public.post_leg(v_txn, public.wallet_account(v_m1, 'available'), 500000, 'credit', 'final');

  insert into public.ledger_transactions (reference, description)
  values ('ZF-DEV-0002', 'Dev seed Zytuna contribution') returning id into v_txn;
  insert into public.transaction_meta (transaction_id, category_id, module, member_id, amount_paise, direction, method, status, note)
  values (v_txn, v_cat_zf, 'zythuna', v_m1, 250000, 'in', 'upi', 'completed', 'Dev seed Zytuna');
  perform public.post_leg(v_txn, (select id from public.accounts where code = 'SYS-BANK'), 250000, 'debit', 'final');
  perform public.post_leg(v_txn, (select id from public.accounts where code = 'FUND-ZYTHUNA'), 250000, 'credit', 'final');
  insert into public.zf_contributions (member_id, cycle_month, amount_paise, transaction_id, status)
  values (v_m1, date_trunc('month', current_date)::date, 250000, v_txn, 'verified');

  insert into public.ledger_transactions (reference, description)
  values ('ZF-DEV-0003', 'Dev seed Emergency contribution') returning id into v_txn;
  insert into public.transaction_meta (transaction_id, category_id, module, member_id, amount_paise, direction, method, status, note)
  values (v_txn, v_cat_em, 'emergency', v_m2, 100000, 'in', 'upi', 'completed', 'Dev seed Emergency');
  perform public.post_leg(v_txn, (select id from public.accounts where code = 'SYS-BANK'), 100000, 'debit', 'final');
  perform public.post_leg(v_txn, (select id from public.accounts where code = 'FUND-EMERGENCY'), 100000, 'credit', 'final');

  insert into public.notifications (member_id, title, body, kind)
  values (v_m1, 'Welcome to Zytuna (Dev)', 'Your dev seed workspace is ready.', 'info');
end $$;
