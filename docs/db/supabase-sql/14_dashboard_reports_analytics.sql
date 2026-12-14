-- =============================================================================
-- 14_dashboard_reports_analytics.sql
-- Run after 01-13.
-- Covers: super_admin_overview(period), fund_balances(), analytics_overview(),
--         reports_catalog(), run_report(). Every total reconciles to the ledger.
-- =============================================================================

-- A. Ledger fund pool balances -------------------------------------------------
create or replace function public.fund_balances()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_chit       bigint := 0;
  v_emergency  bigint := 0;
  v_zythuna    bigint := 0;
  v_bank       bigint := 0;
  v_fee        bigint := 0;
  v_expense    bigint := 0;
  v_wallets    jsonb;
begin
  if public.current_role_name() not in ('super_admin', 'admin', 'reviewer') then
    raise exception 'Permission denied' using errcode = '42501';
  end if;

  select coalesce(public.account_balance(id), 0) into v_chit from public.accounts where code = 'FUND-CHIT';
  select coalesce(public.account_balance(id), 0) into v_emergency from public.accounts where code = 'FUND-EMERGENCY';
  select coalesce(public.account_balance(id), 0) into v_zythuna from public.accounts where code = 'FUND-ZYTHUNA';
  select coalesce(public.account_balance(id), 0) into v_bank from public.accounts where code = 'SYS-BANK';
  select coalesce(public.account_balance(id), 0) into v_fee from public.accounts where code = 'SYS-FEE-INCOME';
  select coalesce(public.account_balance(id), 0) into v_expense from public.accounts where code = 'SYS-EXPENSE';
  v_wallets := public.kpi_wallets();

  return jsonb_build_object(
    'chit_paise',      coalesce(v_chit, 0),
    'emergency_paise', coalesce(v_emergency, 0),
    'zythuna_paise',   coalesce(v_zythuna, 0),
    'bank_paise',      coalesce(v_bank, 0),
    'fee_income_paise',coalesce(v_fee, 0),
    'expense_paise',   coalesce(v_expense, 0),
    'wallet_available_paise', coalesce((v_wallets ->> 'available_paise')::bigint, 0),
    'wallet_pending_paise',   coalesce((v_wallets ->> 'pending_paise')::bigint, 0),
    'wallet_locked_paise',    coalesce((v_wallets ->> 'locked_paise')::bigint, 0),
    'total_pool_paise', coalesce(v_chit, 0) + coalesce(v_emergency, 0) + coalesce(v_zythuna, 0)
                        + coalesce((v_wallets ->> 'available_paise')::bigint, 0)
  );
end $$;

-- B. Super Admin Dashboard overview with real prior-period comparisons ---------
create or replace function public.super_admin_overview(p_period text default '30D')
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_days         integer := case upper(coalesce(p_period, '30D'))
                              when '7D' then 7
                              when '90D' then 90
                              when '12M' then 365
                              else 30
                            end;
  v_now          timestamptz := now();
  v_start        timestamptz;
  v_prev_start   timestamptz;
  v_members_now  bigint;
  v_members_prev bigint;
  v_pending_members bigint;
  v_coll_now     bigint;
  v_coll_prev    bigint;
  v_exp_now      bigint;
  v_exp_prev     bigint;
  v_disb_now     bigint;
  v_wallet_now   bigint;
  v_approvals    jsonb;
  v_funds        jsonb;
  v_series       jsonb;
  v_weekdays     jsonb;
  v_due_count    bigint;
  v_paid_count   bigint;
  v_efficiency   integer;
begin
  if public.current_role_name() not in ('super_admin', 'admin', 'reviewer') then
    raise exception 'Permission denied' using errcode = '42501';
  end if;

  v_start := v_now - make_interval(days => v_days);
  v_prev_start := v_start - make_interval(days => v_days);

  select count(*) into v_members_now
    from public.members where deleted_at is null and approval_status = 'approved';
  select count(*) into v_members_prev
    from public.members where deleted_at is null and approval_status = 'approved' and joined_at < v_start;
  select count(*) into v_pending_members
    from public.members where deleted_at is null and approval_status = 'pending';

  select coalesce(sum(amount_paise), 0) into v_coll_now
    from public.transaction_meta
   where status = 'completed' and direction = 'in' and created_at >= v_start;
  select coalesce(sum(amount_paise), 0) into v_coll_prev
    from public.transaction_meta
   where status = 'completed' and direction = 'in' and created_at >= v_prev_start and created_at < v_start;

  select coalesce(sum(amount_paise), 0) into v_disb_now
    from public.transaction_meta
   where status = 'completed' and direction = 'out' and created_at >= v_start;

  select coalesce(sum(amount_paise), 0) into v_exp_now
    from public.expenses
   where deleted_at is null and status = 'paid' and created_at >= v_start;
  select coalesce(sum(amount_paise), 0) into v_exp_prev
    from public.expenses
   where deleted_at is null and status = 'paid' and created_at >= v_prev_start and created_at < v_start;

  v_funds := public.fund_balances();
  v_wallet_now := coalesce((v_funds ->> 'wallet_available_paise')::bigint, 0)
                + coalesce((v_funds ->> 'wallet_pending_paise')::bigint, 0)
                + coalesce((v_funds ->> 'wallet_locked_paise')::bigint, 0);

  v_approvals := public.kpi_approvals();

  if v_days <= 30 then
    select coalesce(jsonb_agg(jsonb_build_object(
      'bucket', to_char(d::date, 'DD Mon'),
      'inflow_paise', coalesce(s.inflow_paise, 0),
      'outflow_paise', coalesce(s.outflow_paise, 0)
    ) order by d), '[]'::jsonb)
    into v_series
    from generate_series(date_trunc('day', v_start), date_trunc('day', v_now), interval '1 day') d
    left join (
      select date_trunc('day', created_at) as b,
             sum(amount_paise) filter (where direction = 'in') as inflow_paise,
             sum(amount_paise) filter (where direction = 'out') as outflow_paise
        from public.transaction_meta
       where status = 'completed' and created_at >= v_start
       group by 1
    ) s on s.b = d;
  else
    select coalesce(jsonb_agg(jsonb_build_object(
      'bucket', to_char(d::date, 'Mon YY'),
      'inflow_paise', coalesce(s.inflow_paise, 0),
      'outflow_paise', coalesce(s.outflow_paise, 0)
    ) order by d), '[]'::jsonb)
    into v_series
    from generate_series(date_trunc('month', v_start), date_trunc('month', v_now), interval '1 month') d
    left join (
      select date_trunc('month', created_at) as b,
             sum(amount_paise) filter (where direction = 'in') as inflow_paise,
             sum(amount_paise) filter (where direction = 'out') as outflow_paise
        from public.transaction_meta
       where status = 'completed' and created_at >= v_start
       group by 1
    ) s on s.b = d;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'day', w.label,
    'amount', coalesce(t.amount_rupees, 0),
    'count', coalesce(t.tx_count, 0)
  ) order by w.dow), '[]'::jsonb)
  into v_weekdays
  from (values (0,'Sun'),(1,'Mon'),(2,'Tue'),(3,'Wed'),(4,'Thu'),(5,'Fri'),(6,'Sat')) as w(dow, label)
  left join (
    select extract(dow from (created_at at time zone 'Asia/Kolkata'))::int as dow,
           round(sum(amount_paise) / 100.0)::bigint as amount_rupees,
           count(*) as tx_count
      from public.transaction_meta
     where status = 'completed' and created_at >= v_start
     group by 1
  ) t on t.dow = w.dow;

  select count(*), count(*) filter (where status = 'paid')
    into v_due_count, v_paid_count
    from public.chit_installments
   where due_date >= v_start::date;
  v_efficiency := case when v_due_count > 0 then round((v_paid_count::numeric / v_due_count) * 100)::int else 100 end;

  return jsonb_build_object(
    'period', upper(coalesce(p_period, '30D')),
    'members', jsonb_build_object('current', v_members_now, 'previous', v_members_prev, 'pending', v_pending_members),
    'collections', jsonb_build_object('current_paise', v_coll_now, 'previous_paise', v_coll_prev),
    'disbursals', jsonb_build_object('current_paise', v_disb_now),
    'expenses', jsonb_build_object('current_paise', v_exp_now, 'previous_paise', v_exp_prev),
    'wallet_custody_paise', v_wallet_now,
    'approvals', v_approvals,
    'funds', v_funds,
    'series', v_series,
    'weekdays', v_weekdays,
    'collection_efficiency_pct', v_efficiency,
    'efficiency_paid', v_paid_count,
    'efficiency_total', v_due_count
  );
end $$;

-- C. Analytics page RPC --------------------------------------------------------
create or replace function public.analytics_overview(
  p_period text default '30D',
  p_module text default null
)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_days             integer := case upper(coalesce(p_period, '30D'))
                                  when '7D' then 7 when '90D' then 90 when '12M' then 365 else 30 end;
  v_start            timestamptz := now() - make_interval(days => v_days);
  v_active_members   bigint;
  v_contributors     bigint;
  v_lapsed           bigint;
  v_inflow_paise     bigint;
  v_outflow_paise    bigint;
  v_avg_contrib      bigint;
  v_retention_pct    numeric;
  v_modules          jsonb;
  v_series           jsonb;
  v_ops              jsonb;
begin
  if public.current_role_name() not in ('super_admin', 'admin', 'reviewer') then
    raise exception 'Permission denied' using errcode = '42501';
  end if;

  select count(*) into v_active_members
    from public.members where deleted_at is null and approval_status = 'approved';

  select count(distinct member_id), coalesce(sum(amount_paise), 0)
    into v_contributors, v_inflow_paise
    from public.transaction_meta
   where status = 'completed' and direction = 'in'
     and created_at >= v_start
     and (p_module is null or module = p_module);

  select coalesce(sum(amount_paise), 0) into v_outflow_paise
    from public.transaction_meta
   where status = 'completed' and direction = 'out'
     and created_at >= v_start
     and (p_module is null or module = p_module);

  select count(*) into v_lapsed
    from public.members m
   where m.deleted_at is null and m.approval_status = 'approved'
     and not exists (
       select 1 from public.transaction_meta tm
        where tm.member_id = m.id and tm.status = 'completed' and tm.direction = 'in'
          and tm.created_at >= now() - interval '60 days'
     );

  v_avg_contrib := case when v_contributors > 0 then v_inflow_paise / v_contributors else 0 end;
  v_retention_pct := case when v_active_members > 0
    then round(((v_active_members - v_lapsed)::numeric / v_active_members) * 100, 1)
    else 100 end;

  select coalesce(jsonb_agg(jsonb_build_object(
    'module', m.mod_key,
    'label', m.label,
    'members', coalesce(x.mem_count, 0),
    'inflow_paise', coalesce(x.in_paise, 0),
    'outflow_paise', coalesce(x.out_paise, 0),
    'tx_count', coalesce(x.tx_count, 0)
  )), '[]'::jsonb)
  into v_modules
  from (values
    ('chit', 'Chit fund'),
    ('zythuna', 'Zytuna fund'),
    ('wallet', 'Wallets'),
    ('emergency', 'Emergency fund'),
    ('expenses', 'Expenses')
  ) as m(mod_key, label)
  left join (
    select tm.module,
           count(distinct tm.member_id) as mem_count,
           coalesce(sum(tm.amount_paise) filter (where tm.direction = 'in'), 0) as in_paise,
           coalesce(sum(tm.amount_paise) filter (where tm.direction = 'out'), 0) as out_paise,
           count(*) as tx_count
      from public.transaction_meta tm
     where tm.status = 'completed' and tm.created_at >= v_start
     group by tm.module
  ) x on x.module = m.mod_key;

  select coalesce(jsonb_agg(jsonb_build_object(
    'bucket', to_char(bucket, 'Mon YY'),
    'inflow_paise', inflow_paise,
    'outflow_paise', outflow_paise
  ) order by bucket), '[]'::jsonb)
  into v_series
  from public.series_inflow_outflow(p_module, case when v_days <= 30 then 'day' else 'month' end);

  select jsonb_build_object(
    'pending_approvals', (select count(*) from public.transaction_meta where status = 'pending'),
    'avg_approval_hours', coalesce((
      select round(avg(extract(epoch from (decided_at - created_at)) / 3600)::numeric, 1)
        from public.transaction_meta where decided_at is not null and created_at >= v_start
    ), 0),
    'void_count', (select count(*) from public.transaction_meta where status = 'reversed' and created_at >= v_start),
    'overdue_installments', (select count(*) from public.chit_installments where status = 'overdue')
  ) into v_ops;

  return jsonb_build_object(
    'period', upper(coalesce(p_period, '30D')),
    'active_members', v_active_members,
    'contributors', v_contributors,
    'lapsed_members', v_lapsed,
    'retention_pct', v_retention_pct,
    'inflow_paise', v_inflow_paise,
    'outflow_paise', v_outflow_paise,
    'avg_contribution_paise', v_avg_contrib,
    'modules', v_modules,
    'series', v_series,
    'operations', v_ops
  );
end $$;

-- D. Reports catalogue + ledger-reconciled report runner ----------------------
create or replace function public.reports_catalog()
returns jsonb language sql stable security definer set search_path = public, pg_temp
as $$
  select jsonb_build_array(
    jsonb_build_object('code','trial_balance','title','Ledger Trial Balance','module','transactions','description','Account-by-account debit, credit, and net balance reconciled to zero.'),
    jsonb_build_object('code','fund_summary','title','Fund Pool Summary','module','zythuna','description','Live pool balances for Chit, Emergency, Zytuna, and Wallet custody.'),
    jsonb_build_object('code','member_wallets','title','Member Wallet Register','module','wallets','description','Available, pending, locked, and withdrawn balances per member.'),
    jsonb_build_object('code','chit_cycles','title','Chit Cycle & Draw Reconciliation','module','chit','description','Pots, payouts, commissions, dividends, and overdue installments.'),
    jsonb_build_object('code','emergency_loans','title','Emergency Loan Book','module','emergency','description','Active, repaid, and overdue emergency loans and pool liquidity.'),
    jsonb_build_object('code','expense_ledger','title','Expense Budget vs Actual','module','expenses','description','Paid and approved operating expenses compared to category budgets.')
  );
$$;

create or replace function public.run_report(
  p_code   text,
  p_from   date default null,
  p_to     date default null,
  p_module text default null
)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_from   timestamptz := coalesce(p_from::timestamptz, '1970-01-01'::timestamptz);
  v_to     timestamptz := coalesce((p_to + 1)::timestamptz, now() + interval '1 day');
  v_rows   jsonb := '[]'::jsonb;
  v_cols   text[] := '{}';
  v_totals jsonb := '{}'::jsonb;
begin
  perform public.assert_permission('reports', 'view');

  if coalesce(trim(p_code), '') = '' or p_code not in (
    'trial_balance', 'fund_summary', 'member_wallets',
    'chit_cycles', 'emergency_loans', 'expense_ledger'
  ) then
    raise exception 'Unknown report code %', coalesce(p_code, '<empty>') using errcode = '22023';
  end if;

  if p_from is not null and p_to is not null then
    if p_from > p_to then
      raise exception 'Start date must be on or before end date' using errcode = '22023';
    end if;
    if (p_to - p_from) > 1827 then
      raise exception 'Date range cannot exceed 5 years (1827 days)' using errcode = '22023';
    end if;
  end if;

  case p_code
    when 'trial_balance' then
      v_cols := array['Code','Account','Kind','Normal','Debits (₹)','Credits (₹)','Net Balance (₹)'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'code', a.code,
        'account', a.name,
        'kind', a.kind,
        'normal', a.normal_balance,
        'debits_paise', coalesce(sum(e.debit_paise), 0),
        'credits_paise', coalesce(sum(e.credit_paise), 0),
        'balance_paise', case a.normal_balance
          when 'debit' then coalesce(sum(e.debit_paise) - sum(e.credit_paise), 0)
          else coalesce(sum(e.credit_paise) - sum(e.debit_paise), 0) end
      ) order by a.code), '[]'::jsonb)
      into v_rows
      from public.accounts a
      left join public.ledger_entries e on e.account_id = a.id
        and e.created_at >= v_from and e.created_at < v_to
      where a.is_system or p_module is null or a.module = p_module
      group by a.id, a.code, a.name, a.kind, a.normal_balance;

      select jsonb_build_object(
        'debit_total_paise', coalesce(sum(debit_paise), 0),
        'credit_total_paise', coalesce(sum(credit_paise), 0),
        'balanced', coalesce(sum(debit_paise), 0) = coalesce(sum(credit_paise), 0)
      ) into v_totals from public.ledger_entries where created_at >= v_from and created_at < v_to;

    when 'fund_summary' then
      v_cols := array['Fund / Account','Code','Balance (₹)','Completed Txns','Inflow (₹)','Outflow (₹)'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'name', a.name,
        'code', a.code,
        'balance_paise', coalesce(public.account_balance(a.id), 0),
        'tx_count', coalesce(t.cnt, 0),
        'inflow_paise', coalesce(t.in_paise, 0),
        'outflow_paise', coalesce(t.out_paise, 0)
      ) order by a.code), '[]'::jsonb)
      into v_rows
      from public.accounts a
      left join (
        select tm.module,
               count(*) as cnt,
               coalesce(sum(tm.amount_paise) filter (where tm.direction = 'in'), 0) as in_paise,
               coalesce(sum(tm.amount_paise) filter (where tm.direction = 'out'), 0) as out_paise
          from public.transaction_meta tm
         where tm.status = 'completed' and tm.created_at >= v_from and tm.created_at < v_to
         group by tm.module
      ) t on t.module = a.module
      where a.is_system;
      v_totals := public.fund_balances();

    when 'member_wallets' then
      v_cols := array['Member No','Member','Available (₹)','Pending (₹)','Locked (₹)','Withdrawn (₹)','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'member_number', m.member_number,
        'member', w.full_name,
        'available_paise', w.available_paise,
        'pending_paise', w.pending_paise,
        'locked_paise', w.locked_paise,
        'withdrawn_paise', w.withdrawn_paise,
        'status', w.wallet_status
      ) order by w.full_name), '[]'::jsonb)
      into v_rows
      from public.wallet_accounts w
      join public.members m on m.id = w.member_id;
      v_totals := public.kpi_wallets();

    when 'chit_cycles' then
      v_cols := array['Group','Cycle','Due Date','Winner','Pot (₹)','Payout (₹)','Commission (₹)','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'group', g.name,
        'cycle_no', c.cycle_no,
        'due_date', c.due_date,
        'winner', coalesce(wm.full_name, '—'),
        'pot_paise', g.pot_paise,
        'payout_paise', coalesce(c.payout_paise, 0),
        'commission_paise', coalesce(c.commission_paise, 0),
        'status', c.status
      ) order by g.name, c.cycle_no), '[]'::jsonb)
      into v_rows
      from public.chit_cycles c
      join public.chit_groups g on g.id = c.group_id and g.deleted_at is null
      left join public.members wm on wm.id = c.winner_member_id
      where c.due_date >= v_from::date and c.due_date < v_to::date;
      v_totals := public.kpi_chit();

    when 'emergency_loans' then
      v_cols := array['Member','Principal (₹)','Outstanding (₹)','Term (mo)','Due Date','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'member', m.full_name,
        'principal_paise', l.principal_paise,
        'outstanding_paise', l.outstanding_paise,
        'term_months', l.term_months,
        'due_date', l.due_date,
        'status', l.status
      ) order by l.created_at desc), '[]'::jsonb)
      into v_rows
      from public.emergency_loans l
      join public.members m on m.id = l.member_id;
      v_totals := public.kpi_emergency();

    when 'expense_ledger' then
      v_cols := array['Reference','Category','Vendor','Date','Amount (₹)','Status'];
      select coalesce(jsonb_agg(jsonb_build_object(
        'reference', e.reference,
        'category', ec.name,
        'vendor', coalesce(e.vendor, '—'),
        'expense_date', e.expense_date,
        'amount_paise', e.amount_paise,
        'status', e.status
      ) order by e.expense_date desc), '[]'::jsonb)
      into v_rows
      from public.expenses e
      join public.expense_categories ec on ec.id = e.category_id
      where e.deleted_at is null
        and e.expense_date >= v_from::date and e.expense_date < v_to::date;
      v_totals := public.kpi_expenses('month');

    else
      raise exception 'Unknown report code %', p_code using errcode = '22023';
  end case;

  return jsonb_build_object(
    'code', p_code,
    'columns', to_jsonb(v_cols),
    'rows', v_rows,
    'totals', v_totals,
    'generated_at', now()
  );
end $$;

-- Grants (default-deny in block 08) ---------------------------------------------
revoke all on function
  public.fund_balances(),
  public.super_admin_overview(text),
  public.analytics_overview(text, text),
  public.reports_catalog(),
  public.run_report(text, date, date, text)
  from public, anon, authenticated;

grant execute on function
  public.fund_balances(),
  public.super_admin_overview(text),
  public.analytics_overview(text, text),
  public.reports_catalog(),
  public.run_report(text, date, date, text)
  to authenticated;

notify pgrst, 'reload schema';
