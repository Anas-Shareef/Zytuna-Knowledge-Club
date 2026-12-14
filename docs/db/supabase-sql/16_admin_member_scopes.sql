-- =============================================================================
-- 16_admin_member_scopes.sql
-- Run after 01-15.
-- Covers: admin_dashboard(), member_dashboard(), member-scoped read & write RPCs,
--         my_nav_badges(), and member proof upload storage policies.
-- =============================================================================

-- A. Live sidebar / topbar badge counts ----------------------------------------
create or replace function public.my_nav_badges()
returns jsonb language sql stable security definer set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'approvals', case when public.current_role_name() in ('super_admin','admin','reviewer')
      then (select count(*) from public.transaction_meta where status = 'pending')
           + (select count(*) from public.members where deleted_at is null and approval_status = 'pending')
      else 0 end,
    'payments', case when public.current_role_name() in ('super_admin','admin','reviewer')
      then (select count(*) from public.transaction_meta where status = 'pending' and direction = 'in')
      else 0 end,
    'withdrawals', case when public.current_role_name() in ('super_admin','admin','reviewer')
      then (select count(*) from public.withdrawal_requests where status = 'pending')
      else 0 end,
    'notifications', (
      select count(*) from public.notifications n
       where n.read_at is null
         and (
           (public.current_role_name() in ('super_admin','admin') and (n.profile_id = auth.uid() or n.profile_id is null))
           or n.profile_id = auth.uid()
           or n.member_id = public.current_member_id()
         )
    ),
    'schedule', case when public.current_member_id() is not null
      then (select count(*) from public.chit_installments i
             where i.member_id = public.current_member_id() and i.status in ('pending','overdue'))
      else 0 end
  );
$$;

-- B. Admin Console Dashboard ---------------------------------------------------
create or replace function public.admin_dashboard(p_period text default '30D')
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_days          integer := case upper(coalesce(p_period,'30D')) when '7D' then 7 when '90D' then 90 when '12M' then 365 else 30 end;
  v_start         timestamptz := now() - make_interval(days => v_days);
  v_limit_paise   bigint := 0;
  v_used_today    bigint := 0;
begin
  if public.current_role_name() not in ('super_admin','admin','reviewer') then
    raise exception 'Staff access required' using errcode = '42501';
  end if;

  select coalesce(approval_limit_paise, 0) into v_limit_paise from public.profiles where id = auth.uid();
  select coalesce(sum(tm.amount_paise), 0) into v_used_today
    from public.transaction_meta tm
   where tm.decided_by = auth.uid()
     and tm.status = 'completed'
     and tm.decided_at >= date_trunc('day', now() at time zone 'Asia/Kolkata');

  return jsonb_build_object(
    'pending_verifications', (select count(*) from public.transaction_meta where status = 'pending' and direction = 'in'),
    'pending_withdrawals_count', (select count(*) from public.withdrawal_requests where status = 'pending'),
    'pending_withdrawals_paise', coalesce((select sum(amount_paise) from public.withdrawal_requests where status = 'pending'), 0),
    'overdue_dues', (select count(*) from public.chit_installments where status = 'overdue'),
    'pending_members', (select count(*) from public.members where deleted_at is null and approval_status = 'pending'),
    'completed_today', (select count(*) from public.transaction_meta where decided_by = auth.uid() and decided_at >= date_trunc('day', now() at time zone 'Asia/Kolkata')),
    'approval_limit_paise', v_limit_paise,
    'approval_used_today_paise', v_used_today,
    'series', coalesce((
      select jsonb_agg(jsonb_build_object(
        'label', to_char(d::date, 'DD Mon'),
        'primary', coalesce(s.in_paise, 0),
        'secondary', coalesce(s.out_paise, 0)
      ) order by d)
      from generate_series(date_trunc('day', v_start), date_trunc('day', now()), interval '1 day') d
      left join (
        select date_trunc('day', created_at) b,
               sum(amount_paise) filter (where direction = 'in') in_paise,
               sum(amount_paise) filter (where direction = 'out') out_paise
          from public.transaction_meta where status = 'completed' and created_at >= v_start group by 1
      ) s on s.b = d
    ), '[]'::jsonb),
    'queue', coalesce((
      select jsonb_agg(row_to_json(q.*))
      from (
        select tm.transaction_id as id,
               coalesce(m.full_name, 'System') as name,
               c.name || coalesce(' · ' || upper(tm.method), '') as detail,
               tm.amount_paise,
               tm.direction,
               tm.created_at
          from public.transaction_meta tm
          join public.transaction_categories c on c.id = tm.category_id
          left join public.members m on m.id = tm.member_id
         where tm.status = 'pending'
           and coalesce(tm.requested_by, '00000000-0000-0000-0000-000000000000'::uuid) <> auth.uid()
         order by tm.created_at asc
         limit 8
      ) q
    ), '[]'::jsonb)
  );
end $$;

-- C. Member Portal Dashboard & Scoped Reads ------------------------------------
create or replace function public.member_dashboard()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_mid          uuid := public.current_member_id();
  v_wallet       jsonb;
  v_chit_paid    bigint := 0;
  v_zf_total     bigint := 0;
  v_em_total     bigint := 0;
  v_em_out       bigint := 0;
begin
  if v_mid is null then
    raise exception 'No member profile linked to your account' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'available_paise', coalesce(w.available_paise, 0),
    'pending_paise',   coalesce(w.pending_paise, 0),
    'locked_paise',    coalesce(w.locked_paise, 0),
    'withdrawn_paise', coalesce(w.withdrawn_paise, 0),
    'wallet_status',   coalesce(w.wallet_status, 'active')
  ) into v_wallet
  from public.wallet_accounts w where w.member_id = v_mid;

  select coalesce(sum(amount_paise), 0) into v_chit_paid
    from public.chit_installments where member_id = v_mid and status = 'paid';
  select coalesce(sum(amount_paise), 0) into v_zf_total
    from public.zf_contributions where member_id = v_mid and status = 'verified';
  select coalesce(sum(tm.amount_paise), 0) into v_em_total
    from public.transaction_meta tm
    join public.transaction_categories c on c.id = tm.category_id
   where tm.member_id = v_mid and tm.status = 'completed' and c.code = 'EMERGENCY_CONTRIBUTION';
  select coalesce(sum(outstanding_paise), 0) into v_em_out
    from public.emergency_loans where member_id = v_mid and status = 'active';

  return jsonb_build_object(
    'member_id', v_mid,
    'wallet', coalesce(v_wallet, jsonb_build_object('available_paise',0,'pending_paise',0,'locked_paise',0,'withdrawn_paise',0,'wallet_status','active')),
    'funds', jsonb_build_object(
      'chit_paid_paise', v_chit_paid,
      'zythuna_total_paise', v_zf_total,
      'emergency_contributed_paise', v_em_total,
      'emergency_outstanding_paise', v_em_out
    ),
    'chit_dues', coalesce((select jsonb_agg(row_to_json(d.*)) from public.my_chit_dues() d), '[]'::jsonb),
    'recent_transactions', coalesce((
      select jsonb_agg(row_to_json(t.*)) from public.wallet_statement(v_mid, 8) t
    ), '[]'::jsonb),
    'unread_notifications', (
      select count(*) from public.notifications n
       where n.read_at is null and (n.member_id = v_mid or n.profile_id = auth.uid())
    )
  );
end $$;

create or replace function public.member_my_chit()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object(
        'group_id', g.id, 'name', g.name, 'status', g.status, 'ticket_no', cm.ticket_no,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no,
        'monthly_installment_paise', g.monthly_installment_paise, 'total_cycles', g.total_cycles,
        'pot_paise', g.pot_paise, 'due_day', g.due_day, 'receiver_method', g.receiver_method
      ) order by g.created_at desc)
      from public.chit_members cm join public.chit_groups g on g.id = cm.group_id
      where cm.member_id = v_mid and g.deleted_at is null
    ), '[]'::jsonb),
    'dues', coalesce((select jsonb_agg(row_to_json(d.*)) from public.my_chit_dues() d), '[]'::jsonb),
    'payouts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cp.id, 'group_name', g.name, 'cycle_no', c.cycle_no,
        'kind', cp.kind, 'amount_paise', cp.amount_paise, 'settled', cp.transaction_id is not null,
        'created_at', cp.created_at
      ) order by cp.created_at desc)
      from public.chit_payouts cp
      join public.chit_cycles c on c.id = cp.cycle_id
      join public.chit_groups g on g.id = c.group_id
      where cp.member_id = v_mid
    ), '[]'::jsonb),
    'recent_draws', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cd.id, 'group_name', g.name, 'cycle_no', c.cycle_no,
        'method', cd.method, 'winner_name', wm.full_name, 'confirmed_at', cd.confirmed_at
      ) order by cd.confirmed_at desc)
      from public.chit_draws cd
      join public.chit_cycles c on c.id = cd.cycle_id
      join public.chit_groups g on g.id = c.group_id
      join public.chit_members cm on cm.group_id = g.id and cm.member_id = v_mid
      join public.members wm on wm.id = cd.winner_member_id
      where cd.status = 'confirmed'
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.member_my_emergency()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'eligibility', public.check_emergency_eligibility(v_mid, 100000),
    'reasons', coalesce((select jsonb_agg(jsonb_build_object('code', code, 'name', name) order by name) from public.emergency_reasons where is_active), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id, 'reference', r.reference, 'reason', er.name,
        'amount_requested_paise', r.amount_requested_paise, 'amount_approved_paise', r.amount_approved_paise,
        'term_months', r.term_months, 'stage', r.stage, 'decision_reason', r.decision_reason, 'created_at', r.created_at
      ) order by r.created_at desc)
      from public.emergency_requests r
      left join public.emergency_reasons er on er.code = r.reason_code
      where r.member_id = v_mid
    ), '[]'::jsonb),
    'loans', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', l.id, 'principal_paise', l.principal_paise, 'outstanding_paise', l.outstanding_paise,
        'term_months', l.term_months, 'due_date', l.due_date, 'status', l.status, 'disbursed_at', l.disbursed_at
      ) order by l.created_at desc)
      from public.emergency_loans l where l.member_id = v_mid
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.member_my_zythuna()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  return jsonb_build_object(
    'total_contributed_paise', coalesce((select sum(amount_paise) from public.zf_contributions where member_id = v_mid and status = 'verified'), 0),
    'corpus_paise', coalesce((select public.account_balance(id) from public.accounts where code = 'FUND-ZYTHUNA'), 0),
    'contributions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'cycle_month', c.cycle_month, 'amount_paise', c.amount_paise,
        'status', c.status, 'reference', lt.reference, 'created_at', c.created_at
      ) order by c.cycle_month desc)
      from public.zf_contributions c
      left join public.ledger_transactions lt on lt.id = c.transaction_id
      where c.member_id = v_mid
    ), '[]'::jsonb),
    'distributions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', dl.id, 'period_month', d.period_month, 'share_paise', dl.share_paise,
        'status', d.status, 'confirmed_at', d.confirmed_at
      ) order by d.period_month desc)
      from public.zf_distribution_lines dl
      join public.zf_distributions d on d.id = dl.distribution_id
      where dl.member_id = v_mid
    ), '[]'::jsonb)
  );
end $$;

-- D. Member Self-Service Writes (always pending approval, scoped to caller) ---
create or replace function public.member_post_pending_event(
  p_category_code   text,
  p_amount_paise    bigint,
  p_method          text,
  p_external_ref    text,
  p_note            text,
  p_idempotency_key uuid,
  p_linked_type     text default null,
  p_linked_id       uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_mid      uuid := public.current_member_id();
  v_cat      public.transaction_categories;
  v_route    public.category_routing;
  v_txn      uuid;
  v_existing uuid;
  v_ref      text;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  if not exists (
    select 1 from public.members
     where id = v_mid and deleted_at is null and status = 'active' and approval_status = 'approved'
  ) then
    raise exception 'Your membership must be approved and active before submitting financial requests' using errcode = '42501';
  end if;
  if exists (select 1 from public.wallet_status where member_id = v_mid and status = 'frozen') then
    raise exception 'Your wallet is currently frozen' using errcode = '42501';
  end if;
  if p_amount_paise is null or p_amount_paise <= 0 then
    raise exception 'Amount must be greater than zero' using errcode = '22023';
  end if;

  if p_idempotency_key is not null then
    select transaction_id into v_existing from public.transaction_meta where idempotency_key = p_idempotency_key;
    if v_existing is not null then return v_existing; end if;
  end if;

  select * into v_cat from public.transaction_categories where code = p_category_code and is_active;
  if not found then raise exception 'Unknown category %', p_category_code; end if;
  select * into v_route from public.category_routing where category_id = v_cat.id;

  if p_external_ref is not null and trim(p_external_ref) <> ''
     and coalesce(public.setting('duplicate_utr','block'),'block') = 'block' then
    if exists (select 1 from public.transaction_meta where external_ref = trim(p_external_ref) and method = p_method) then
      raise exception 'This UTR / reference has already been submitted' using errcode = '23505';
    end if;
  end if;

  v_ref := public.next_reference('ZF');

  insert into public.ledger_transactions (reference, occurred_at, description, created_by)
  values (v_ref, now(), coalesce(nullif(trim(p_note),''), v_cat.name), auth.uid())
  returning id into v_txn;

  insert into public.transaction_meta (
    transaction_id, category_id, module, member_id, amount_paise, direction, method,
    external_ref, status, note, linked_type, linked_id, idempotency_key, requested_by
  ) values (
    v_txn, v_cat.id, v_cat.module, v_mid, p_amount_paise, v_cat.direction, p_method,
    nullif(trim(p_external_ref),''), 'pending', nullif(trim(p_note),''), p_linked_type, p_linked_id, p_idempotency_key, auth.uid()
  );

  perform public.post_routed_legs(v_txn, v_route, v_mid, p_amount_paise, 'intake');

  if v_cat.code = 'WALLET_WITHDRAWAL' then
    insert into public.withdrawal_requests (transaction_id, member_id, amount_paise, requested_by)
    values (v_txn, v_mid, p_amount_paise, auth.uid()) on conflict (transaction_id) do nothing;
  else
    insert into public.payment_requests (
      transaction_id, category_id, member_id, amount_paise, method, external_ref,
      note, domain_type, domain_id, requested_by
    ) values (
      v_txn, v_cat.id, v_mid, p_amount_paise, p_method, nullif(trim(p_external_ref),''),
      nullif(trim(p_note),''), p_linked_type, p_linked_id, auth.uid()
    ) on conflict (transaction_id) do nothing;
  end if;

  insert into public.approvals (entity_type, entity_id, status, requested_by, required_approvals)
  values ('transaction', v_txn, 'pending', auth.uid(), public.required_approvals_for(p_amount_paise))
  on conflict do nothing;

  perform public.write_audit('member.money_submitted', 'transaction', v_txn, null,
    jsonb_build_object('category', v_cat.code, 'amount_paise', p_amount_paise));
  return v_txn;
end $$;

create or replace function public.member_submit_topup(
  p_amount_paise    bigint,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_note            text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
begin
  return public.member_post_pending_event('WALLET_TOPUP', p_amount_paise, p_method, p_external_ref, p_note, p_idempotency_key, 'wallet', public.current_member_id());
end $$;

create or replace function public.member_withdraw(
  p_amount_paise    bigint,
  p_method          text default 'bank',
  p_note            text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id(); v_avail bigint;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  v_avail := public.account_balance(public.wallet_account(v_mid, 'available'));
  if v_avail < p_amount_paise then
    raise exception 'Available balance (₹%) is less than requested withdrawal', trim_scale(v_avail / 100.0) using errcode = '22023';
  end if;
  return public.member_post_pending_event('WALLET_WITHDRAWAL', p_amount_paise, p_method, null, p_note, p_idempotency_key, 'withdrawal', v_mid);
end $$;

create or replace function public.member_pay_chit_installment(
  p_installment_id  uuid,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_inst public.chit_installments;
begin
  select * into v_inst from public.chit_installments
   where id = p_installment_id and member_id = public.current_member_id();
  if not found then raise exception 'Installment not found for your account' using errcode = '42501'; end if;
  if v_inst.status in ('paid','waived') then raise exception 'Installment is already %', v_inst.status; end if;
  return public.member_post_pending_event(
    'CHIT_INSTALLMENT', v_inst.amount_paise + v_inst.late_fee_paise, p_method, p_external_ref,
    format('Chit installment due %s', v_inst.due_date), p_idempotency_key, 'chit_installment', v_inst.id
  );
end $$;

create or replace function public.member_submit_zythuna(
  p_cycle_month     date,
  p_amount_paise    bigint,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_mid   uuid := public.current_member_id();
  v_month date := date_trunc('month', coalesce(p_cycle_month, current_date))::date;
  v_txn   uuid;
begin
  v_txn := public.member_post_pending_event(
    'ZYTHUNA_CONTRIBUTION', p_amount_paise, p_method, p_external_ref,
    'Zytuna contribution ' || to_char(v_month, 'Mon YYYY'), p_idempotency_key, 'zf_contribution', v_mid
  );
  insert into public.zf_contributions (member_id, cycle_month, amount_paise, transaction_id, status)
  values (v_mid, v_month, p_amount_paise, v_txn, 'pending')
  on conflict (member_id, cycle_month) do update
    set amount_paise = excluded.amount_paise, transaction_id = excluded.transaction_id, status = 'pending';
  return v_txn;
end $$;

create or replace function public.member_submit_emergency(
  p_reason_code  text,
  p_amount_paise bigint,
  p_term_months  integer default 12,
  p_note         text default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_mid  uuid := public.current_member_id();
  v_elig jsonb;
  v_id   uuid;
  v_ref  text;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  if p_amount_paise is null or p_amount_paise <= 0 then raise exception 'Amount must be positive'; end if;
  v_elig := public.check_emergency_eligibility(v_mid, p_amount_paise);
  v_ref := public.next_reference('ER');

  insert into public.emergency_requests (
    reference, member_id, reason_code, amount_requested_paise, term_months, stage, eligibility, note, requested_by
  ) values (
    v_ref, v_mid, p_reason_code, p_amount_paise, greatest(1, least(coalesce(p_term_months, 12), 60)),
    'submitted', v_elig, p_note, auth.uid()
  ) returning id into v_id;

  perform public.write_audit('emergency.member_submitted', 'emergency_request', v_id, null,
    jsonb_build_object('amount_paise', p_amount_paise, 'reason_code', p_reason_code));
  return v_id;
end $$;

create or replace function public.member_repay_emergency(
  p_loan_id         uuid,
  p_amount_paise    bigint,
  p_method          text default 'upi',
  p_external_ref    text default null,
  p_idempotency_key uuid default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_loan public.emergency_loans;
begin
  select * into v_loan from public.emergency_loans
   where id = p_loan_id and member_id = public.current_member_id() and status = 'active';
  if not found then raise exception 'Active loan not found for your account' using errcode = '42501'; end if;
  return public.member_post_pending_event(
    'EMERGENCY_REPAYMENT', least(p_amount_paise, v_loan.outstanding_paise), p_method, p_external_ref,
    'Emergency loan repayment', p_idempotency_key, 'emergency_loan', v_loan.id
  );
end $$;

-- E. Member Profile & Bank Accounts --------------------------------------------
create or replace function public.member_bank_account_upsert(
  p_id            uuid default null,
  p_bank_name     text default null,
  p_account_last4 text default null,
  p_ifsc          text default null,
  p_is_primary    boolean default false
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id(); v_id uuid;
begin
  if v_mid is null then raise exception 'Member profile required' using errcode = '42501'; end if;
  if coalesce(trim(p_bank_name),'') = '' then raise exception 'Bank name is required'; end if;
  if coalesce(p_account_last4,'') !~ '^[0-9]{4}$' then raise exception 'Enter last 4 digits of account number'; end if;

  if p_is_primary then
    update public.member_bank_accounts set is_primary = false where member_id = v_mid and deleted_at is null;
  end if;

  if p_id is not null then
    update public.member_bank_accounts
       set bank_name = trim(p_bank_name), account_last4 = p_account_last4,
           ifsc = nullif(upper(trim(p_ifsc)),''), is_primary = p_is_primary
     where id = p_id and member_id = v_mid and deleted_at is null
     returning id into v_id;
  end if;

  if v_id is null then
    insert into public.member_bank_accounts (member_id, bank_name, account_last4, ifsc, is_primary)
    values (v_mid, trim(p_bank_name), p_account_last4, nullif(upper(trim(p_ifsc)),''), p_is_primary)
    returning id into v_id;
  end if;

  return v_id;
end $$;

create or replace function public.member_bank_account_remove(p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  update public.member_bank_accounts
     set deleted_at = now()
   where id = p_id and member_id = public.current_member_id();
end $$;

create or replace function public.member_update_profile(p_full_name text, p_phone text)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_mid uuid := public.current_member_id();
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  update public.profiles
     set full_name = coalesce(nullif(trim(p_full_name),''), full_name),
         phone = nullif(trim(p_phone),''),
         updated_at = now()
   where id = auth.uid();

  if v_mid is not null then
    update public.members
       set full_name = coalesce(nullif(trim(p_full_name),''), full_name),
           phone = nullif(trim(p_phone),''),
           updated_at = now()
     where id = v_mid;
  end if;
end $$;

-- Member proof upload policies in Storage (scoped to auth.uid() folder)
drop policy if exists member_upload_own_proofs on storage.objects;
create policy member_upload_own_proofs on storage.objects
  for insert to authenticated
  with check (
    bucket_id in ('payment-proofs', 'emergency-docs')
    and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists member_read_own_proofs on storage.objects;
create policy member_read_own_proofs on storage.objects
  for select to authenticated
  using (
    bucket_id in ('payment-proofs', 'emergency-docs')
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- Grants -----------------------------------------------------------------------
revoke all on function
  public.my_nav_badges(),
  public.admin_dashboard(text),
  public.member_dashboard(),
  public.member_my_chit(),
  public.member_my_emergency(),
  public.member_my_zythuna(),
  public.member_post_pending_event(text, bigint, text, text, text, uuid, text, uuid),
  public.member_submit_topup(bigint, text, text, text, uuid),
  public.member_withdraw(bigint, text, text, uuid),
  public.member_pay_chit_installment(uuid, text, text, uuid),
  public.member_submit_zythuna(date, bigint, text, text, uuid),
  public.member_submit_emergency(text, bigint, integer, text),
  public.member_repay_emergency(uuid, bigint, text, text, uuid),
  public.member_bank_account_upsert(uuid, text, text, text, boolean),
  public.member_bank_account_remove(uuid),
  public.member_update_profile(text, text)
  from public, anon, authenticated;

grant execute on function
  public.my_nav_badges(),
  public.admin_dashboard(text),
  public.member_dashboard(),
  public.member_my_chit(),
  public.member_my_emergency(),
  public.member_my_zythuna(),
  public.member_submit_topup(bigint, text, text, text, uuid),
  public.member_withdraw(bigint, text, text, uuid),
  public.member_pay_chit_installment(uuid, text, text, uuid),
  public.member_submit_zythuna(date, bigint, text, text, uuid),
  public.member_submit_emergency(text, bigint, integer, text),
  public.member_repay_emergency(uuid, bigint, text, text, uuid),
  public.member_bank_account_upsert(uuid, text, text, text, boolean),
  public.member_bank_account_remove(uuid),
  public.member_update_profile(text, text)
  to authenticated;

notify pgrst, 'reload schema';
