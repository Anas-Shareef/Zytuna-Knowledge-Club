-- =============================================================================
-- 13_chit_schedule_draws_push.sql
-- Run after 01-12; then re-run 08 only if its final WARNING lists new objects.
-- Covers: fixed monthly due_day (24th), grace_days, receiver_method (spin/manual/auction),
--         my_chit_dues() countdown RPC, chit_daily_job(), chit_draws (CSPRNG spin + manual),
--         Financial Manager role template, push_subscriptions + notification_prefs.
-- =============================================================================

-- A. Chit rules: fixed monthly due day, grace, receiver method ----------------
alter table public.chit_groups
  add column if not exists due_day          smallint not null default 24,
  add column if not exists grace_days       smallint not null default 0,
  add column if not exists receiver_method  text     not null default 'manual',
  add column if not exists require_paid_up  boolean  not null default true,
  add column if not exists max_redraws      smallint not null default 1;

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'chit_groups_due_day_check') then
    alter table public.chit_groups add constraint chit_groups_due_day_check check (due_day between 1 and 28);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'chit_groups_grace_check') then
    alter table public.chit_groups add constraint chit_groups_grace_check check (grace_days between 0 and 10);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'chit_groups_receiver_method_check') then
    alter table public.chit_groups add constraint chit_groups_receiver_method_check
      check (receiver_method in ('auction','spin','manual'));
  end if;
end $$;

-- Expand action check constraints on permission_catalog & role_permissions for chit draw actions
do $$
declare
  v_cname text;
begin
  select conname into v_cname
    from pg_constraint
   where conrelid = 'public.permission_catalog'::regclass
     and contype = 'c'
     and pg_get_constraintdef(oid) like '%action%';
  if v_cname is not null then
    execute format('alter table public.permission_catalog drop constraint %I', v_cname);
  end if;
  alter table public.permission_catalog
    add constraint permission_catalog_action_check
    check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export', 'reverse', 'draw', 'select', 'redraw', 'override'));

  select conname into v_cname
    from pg_constraint
   where conrelid = 'public.role_permissions'::regclass
     and contype = 'c'
     and pg_get_constraintdef(oid) like '%action%';
  if v_cname is not null then
    execute format('alter table public.role_permissions drop constraint %I', v_cname);
  end if;
  alter table public.role_permissions
    add constraint role_permissions_action_check
    check (action in ('view', 'create', 'edit', 'approve', 'delete', 'export', 'reverse', 'draw', 'select', 'redraw', 'override'));
end $$;

-- New permissions + "Financial Manager" template ------------------------------
insert into public.permission_catalog (module, action, label, sort_order) values
  ('chit','draw',     'Run chit spin draw',              43),
  ('chit','select',   'Select chit receiver manually',   44),
  ('chit','redraw',   'Redraw a provisional spin',       45),
  ('chit','override', 'Override chit eligibility',       46)
on conflict (module, action) do nothing;

create table if not exists public.admin_role_templates (
  code text primary key,
  name text not null,
  permissions text[] not null
);

alter table public.admin_role_templates enable row level security;
drop policy if exists ref_read_templates on public.admin_role_templates;
create policy ref_read_templates on public.admin_role_templates
  for select to authenticated using (true);
revoke all on public.admin_role_templates from public, anon, authenticated;
grant select on public.admin_role_templates to authenticated;

insert into public.admin_role_templates (code, name, permissions) values
  ('financial_manager', 'Financial Manager', array[
    'chit.view','chit.create','chit.approve','chit.draw','chit.select','chit.redraw','chit.override',
    'wallets.view','wallets.approve','transactions.view','transactions.approve','transactions.export',
    'expenses.view','expenses.approve','members.view','approvals.view','approvals.approve'])
on conflict (code) do update set permissions = excluded.permissions;

create or replace function public.admin_apply_template(p_user uuid, p_code text)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_perms text[]; v_n integer;
begin
  perform public.assert_super_admin();
  if (select role from public.profiles where id = p_user) is distinct from 'admin' then
    raise exception 'Template can only be applied to an Admin account';
  end if;
  select permissions into v_perms from public.admin_role_templates where code = p_code;
  if v_perms is null then raise exception 'Unknown template %', p_code; end if;
  insert into public.admin_permissions (user_id, module, action, granted_by)
  select p_user, split_part(k,'.',1), split_part(k,'.',2), auth.uid()
    from unnest(v_perms) k
   where exists (select 1 from public.permission_catalog c
                  where c.module = split_part(k,'.',1) and c.action = split_part(k,'.',2))
  on conflict (user_id, module, action) do nothing;
  get diagnostics v_n = row_count;
  perform public.write_audit('admin.template_applied','profile',p_user,null,
          jsonb_build_object('template',p_code,'added',v_n));
  return v_n;
end $$;

-- B. Monthly schedule: cycles due on due_day; member countdown ----------------
create or replace function public.chit_create_group(
  p_name                      text,
  p_total_cycles              integer,
  p_member_slots              integer,
  p_monthly_installment_paise bigint,
  p_commission_bp             integer default 500,
  p_due_day                   smallint default 24,
  p_grace_days                smallint default 0,
  p_receiver_method           text default 'spin',
  p_require_paid_up           boolean default true,
  p_max_redraws               smallint default 1,
  p_start_date                date default current_date
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_id uuid;
begin
  perform public.assert_permission('chit','create');
  if coalesce(trim(p_name), '') = '' then
    raise exception 'Group name is required' using errcode = '22023';
  end if;

  insert into public.chit_groups (
    name, status, total_cycles, member_slots, monthly_installment_paise,
    commission_bp, auction_method, due_day, grace_days, receiver_method,
    require_paid_up, max_redraws, start_date, created_by
  ) values (
    trim(p_name),
    'enrolling',
    p_total_cycles,
    p_member_slots,
    p_monthly_installment_paise,
    p_commission_bp,
    case when p_receiver_method = 'auction' then 'highest_discount' else 'lottery' end,
    p_due_day,
    p_grace_days,
    p_receiver_method,
    p_require_paid_up,
    p_max_redraws,
    p_start_date,
    auth.uid()
  ) returning id into v_id;

  if p_start_date is not null then
    perform public.chit_schedule_cycles(v_id);
  end if;

  perform public.write_audit('chit.group_created', 'chit_group', v_id, null,
    jsonb_build_object('name', trim(p_name), 'receiver_method', p_receiver_method, 'due_day', p_due_day));
  return v_id;
end $$;

create or replace function public.chit_enroll_member(
  p_group_id  uuid,
  p_member_id uuid,
  p_ticket_no integer default null
)
returns uuid language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_group  public.chit_groups;
  v_ticket integer;
  v_count  integer;
  v_id     uuid;
begin
  perform public.assert_permission('chit', 'create');
  select * into v_group from public.chit_groups where id = p_group_id and deleted_at is null;
  if not found then raise exception 'Chit group not found'; end if;

  select count(*) into v_count from public.chit_members where group_id = p_group_id and status = 'active';
  if v_count >= v_group.member_slots then
    raise exception 'All % slots in this chit group are filled', v_group.member_slots;
  end if;

  v_ticket := coalesce(p_ticket_no, (select coalesce(max(ticket_no), 0) + 1 from public.chit_members where group_id = p_group_id));

  insert into public.chit_members (group_id, member_id, ticket_no, status)
  values (p_group_id, p_member_id, v_ticket, 'active')
  returning id into v_id;

  if v_count + 1 >= v_group.member_slots and v_group.status in ('draft', 'enrolling') then
    update public.chit_groups set status = 'active', updated_at = now() where id = p_group_id;
  end if;

  perform public.write_audit('chit.member_enrolled', 'chit_group', p_group_id, null,
    jsonb_build_object('member_id', p_member_id, 'ticket_no', v_ticket));
  return v_id;
end $$;

create or replace function public.chit_schedule_cycles(p_group_id uuid)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare g public.chit_groups; v_n integer;
begin
  perform public.assert_permission('chit','create');
  select * into g from public.chit_groups where id = p_group_id and deleted_at is null;
  if not found then raise exception 'Chit group not found'; end if;
  if g.start_date is null then raise exception 'Set the group start date first'; end if;
  insert into public.chit_cycles (group_id, cycle_no, due_date)
  select g.id, n,
         (date_trunc('month', g.start_date) + make_interval(months => n - 1)
                                            + make_interval(days => g.due_day - 1))::date
    from generate_series(1, g.total_cycles) n
  on conflict (group_id, cycle_no) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- Member-facing dues with deadline instant (end of due day, India time) and state.
create or replace function public.my_chit_dues()
returns table (
  installment_id uuid,
  group_id       uuid,
  group_name     text,
  cycle_no       integer,
  amount_paise   bigint,
  late_fee_paise bigint,
  due_date       date,
  due_at         timestamptz,
  paid_at        timestamptz,
  reference      text,
  state          text,
  seconds_left   bigint
)
language sql stable security definer set search_path = public, pg_temp
as $$
  select i.id,
         g.id,
         g.name,
         c.cycle_no,
         i.amount_paise,
         i.late_fee_paise,
         i.due_date,
         d.due_at,
         i.paid_at,
         coalesce(lt.reference, pending_lt.reference) as reference,
         case when i.status = 'paid'   then 'paid'
              when i.status = 'waived' then 'waived'
              when pending_tm.transaction_id is not null then 'pending_verification'
              when now() > d.due_at + make_interval(days => g.grace_days) then 'expired'
              when i.due_date = (now() at time zone 'Asia/Kolkata')::date then 'due_today'
              else 'upcoming' end as state,
         greatest(floor(extract(epoch from (d.due_at - now())))::bigint, 0) as seconds_left
    from public.chit_installments i
    join public.chit_cycles c on c.id = i.cycle_id
    join public.chit_groups g on g.id = i.group_id and g.deleted_at is null
    left join public.ledger_transactions lt on lt.id = i.transaction_id
    left join lateral (
      select tm.transaction_id
        from public.transaction_meta tm
       where tm.linked_type = 'chit_installment'
         and tm.linked_id = i.id
         and tm.status = 'pending'
       order by tm.created_at desc
       limit 1
    ) pending_tm on true
    left join public.ledger_transactions pending_lt on pending_lt.id = pending_tm.transaction_id
    cross join lateral (select (((i.due_date + 1)::timestamp at time zone 'Asia/Kolkata') - interval '1 second') as due_at) d
   where i.member_id = public.current_member_id()
   order by i.due_date, g.name;
$$;

-- C. Daily job: mark overdue, send reminders (3 days, 1 day, due day, expired) -
create table if not exists public.chit_reminder_log (
  installment_id uuid not null references public.chit_installments (id) on delete cascade,
  kind text not null check (kind in ('d3','d1','d0','expired')),
  sent_at timestamptz not null default now(),
  primary key (installment_id, kind)
);
alter table public.chit_reminder_log enable row level security;
drop policy if exists staff_read_reminder_log on public.chit_reminder_log;
create policy staff_read_reminder_log on public.chit_reminder_log
  for select to authenticated using (public.current_role_name() in ('super_admin','admin'));
revoke all on public.chit_reminder_log from public, anon, authenticated;
grant select on public.chit_reminder_log to authenticated;

create or replace function public.chit_daily_job()
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_overdue integer; v_sent integer;
begin
  update public.chit_installments i set status = 'overdue', updated_at = now()
    from public.chit_groups g
   where g.id = i.group_id and i.status = 'pending'
     and now() > (((i.due_date + 1)::timestamp at time zone 'Asia/Kolkata') - interval '1 second')
                 + make_interval(days => g.grace_days);
  get diagnostics v_overdue = row_count;

  with cand as (
    select i.id, i.member_id, g.name gname, i.amount_paise, i.due_date,
           case when i.status = 'overdue' then 'expired'
                when i.due_date - (now() at time zone 'Asia/Kolkata')::date = 3 then 'd3'
                when i.due_date - (now() at time zone 'Asia/Kolkata')::date = 1 then 'd1'
                when i.due_date - (now() at time zone 'Asia/Kolkata')::date = 0 then 'd0' end kind
      from public.chit_installments i join public.chit_groups g on g.id = i.group_id
     where i.status in ('pending','overdue')
  ), fresh as (
    insert into public.chit_reminder_log (installment_id, kind)
    select id, kind from cand where kind is not null
    on conflict do nothing returning installment_id, kind
  )
  insert into public.notifications (member_id, title, body, kind)
  select c.member_id,
         case f.kind when 'expired' then 'Chit payment expired'
                     when 'd0' then 'Chit payment due today' else 'Chit payment reminder' end,
         format('%s: ₹%s %s (due %s).', c.gname, trim_scale(c.amount_paise / 100.0),
                case f.kind when 'expired' then 'was not paid by the due date'
                            when 'd0' then 'is due today' when 'd1' then 'is due tomorrow'
                            else 'is due in 3 days' end, to_char(c.due_date, 'DD Mon')),
         case f.kind when 'expired' then 'error' when 'd0' then 'warning' else 'info' end
    from fresh f join cand c on c.id = f.installment_id;
  get diagnostics v_sent = row_count;
  return jsonb_build_object('marked_overdue', v_overdue, 'notifications', v_sent);
end $$;
-- Schedule at 09:00 India time (03:30 UTC). Enable pg_cron in Dashboard > Database > Extensions first:
-- select cron.schedule('chit-daily', '30 3 * * *', $$select public.chit_daily_job()$$);

-- D. Draws: spin (random pool) and manual selection ---------------------------
create table if not exists public.chit_draws (
  id uuid primary key default gen_random_uuid(),
  cycle_id uuid not null references public.chit_cycles (id) on delete restrict,
  method text not null check (method in ('spin','manual')),
  status text not null default 'drawn' check (status in ('drawn','confirmed','voided')),
  winner_member_id uuid not null references public.members (id),
  eligible_snapshot jsonb,
  random_hash text,
  reason text,
  was_override boolean not null default false,
  idempotency_key text unique,
  drawn_by uuid references public.profiles (id),
  confirmed_by uuid references public.profiles (id),
  confirmed_at timestamptz,
  voided_reason text,
  created_at timestamptz not null default now()
);
create unique index if not exists chit_draws_one_active_per_cycle
  on public.chit_draws (cycle_id) where status in ('drawn','confirmed');
alter table public.chit_draws enable row level security;
drop policy if exists chit_draws_read on public.chit_draws;
create policy chit_draws_read on public.chit_draws for select to authenticated using (
  public.has_permission('chit','view')
  or (status = 'confirmed' and exists (
        select 1 from public.chit_cycles c join public.chit_members cm on cm.group_id = c.group_id
         where c.id = chit_draws.cycle_id and cm.member_id = public.current_member_id())));
revoke all on public.chit_draws from public, anon, authenticated;
grant select on public.chit_draws to authenticated;

create or replace function public.chit_notify_group(p_group_id uuid, p_title text, p_body text, p_kind text default 'info')
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.notifications (member_id, title, body, kind)
  select cm.member_id, p_title, p_body, p_kind from public.chit_members cm
   where cm.group_id = p_group_id and cm.status = 'active';
$$;

create or replace function public.chit_eligible_members(p_cycle_id uuid)
returns table (member_id uuid, ticket_no integer, full_name text, eligible boolean, reason text)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
#variable_conflict use_column
begin
  perform public.assert_permission('chit','view');
  return query
  select cm.member_id, cm.ticket_no, m.full_name,
         (not cm.is_prized and (not g.require_paid_up or coalesce(u.unpaid,0) = 0)),
         case when cm.is_prized then 'Already received'
              when g.require_paid_up and coalesce(u.unpaid,0) > 0 then u.unpaid || ' installment(s) unpaid' end
    from public.chit_cycles c
    join public.chit_groups g on g.id = c.group_id
    join public.chit_members cm on cm.group_id = g.id and cm.status = 'active'
    join public.members m on m.id = cm.member_id
    left join lateral (
      select count(*) unpaid from public.chit_installments i
        join public.chit_cycles c2 on c2.id = i.cycle_id
       where i.member_id = cm.member_id and i.group_id = g.id
         and c2.cycle_no <= c.cycle_no and i.status in ('pending','overdue')) u on true
   where c.id = p_cycle_id
   order by cm.ticket_no;
end $$;

create or replace function public.chit_group_detail(p_group_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_group jsonb;
begin
  perform public.assert_permission('chit', 'view');
  select to_jsonb(g.*) into v_group from public.chit_groups g where g.id = p_group_id and g.deleted_at is null;
  if v_group is null then raise exception 'Chit group not found'; end if;

  return jsonb_build_object(
    'group', v_group,
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', cm.id, 'member_id', cm.member_id, 'ticket_no', cm.ticket_no,
        'full_name', m.full_name, 'member_number', m.member_number,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no, 'status', cm.status
      ) order by cm.ticket_no)
      from public.chit_members cm
      join public.members m on m.id = cm.member_id
      where cm.group_id = p_group_id
    ), '[]'::jsonb),
    'cycles', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'cycle_no', c.cycle_no, 'due_date', c.due_date, 'status', c.status,
        'winner_member_id', c.winner_member_id,
        'winner_name', wm.full_name,
        'payout_paise', c.payout_paise, 'commission_paise', c.commission_paise,
        'closed_at', c.closed_at, 'settled_at', c.settled_at,
        'active_draw', (
          select jsonb_build_object(
            'id', d.id, 'method', d.method, 'status', d.status,
            'winner_member_id', d.winner_member_id, 'winner_name', dm.full_name,
            'eligible_snapshot', d.eligible_snapshot, 'random_hash', d.random_hash,
            'reason', d.reason, 'was_override', d.was_override, 'created_at', d.created_at
          )
          from public.chit_draws d
          join public.members dm on dm.id = d.winner_member_id
          where d.cycle_id = c.id and d.status in ('drawn', 'confirmed')
          limit 1
        ),
        'draw_history', coalesce((
          select jsonb_agg(jsonb_build_object(
            'id', dh.id, 'method', dh.method, 'status', dh.status,
            'winner_name', dhm.full_name, 'reason', dh.reason,
            'voided_reason', dh.voided_reason, 'was_override', dh.was_override,
            'random_hash', dh.random_hash, 'created_at', dh.created_at
          ) order by dh.created_at desc)
          from public.chit_draws dh
          join public.members dhm on dhm.id = dh.winner_member_id
          where dh.cycle_id = c.id
        ), '[]'::jsonb)
      ) order by c.cycle_no)
      from public.chit_cycles c
      left join public.members wm on wm.id = c.winner_member_id
      where c.group_id = p_group_id
    ), '[]'::jsonb),
    'installments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', i.id, 'cycle_id', i.cycle_id, 'cycle_no', c.cycle_no,
        'member_id', i.member_id, 'member_name', m.full_name,
        'amount_paise', i.amount_paise, 'late_fee_paise', i.late_fee_paise,
        'due_date', i.due_date, 'status', i.status, 'paid_at', i.paid_at
      ) order by c.cycle_no desc, m.full_name)
      from public.chit_installments i
      join public.chit_cycles c on c.id = i.cycle_id
      join public.members m on m.id = i.member_id
      where i.group_id = p_group_id
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.chit_spin_internal(p_cycle_id uuid, p_idem text)
returns jsonb language plpgsql security definer set search_path = public, extensions, pg_temp
as $$
declare v_ids uuid[]; v_elig jsonb; v_n integer; v_lim bigint; v_r bigint; v_b bytea;
        v_idx integer; v_win uuid; v_draw uuid; v_name text; v_tk integer; v_cycle public.chit_cycles;
begin
  select * into v_cycle from public.chit_cycles where id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if v_cycle.status not in ('open','auction') then raise exception 'This cycle is not open for a draw'; end if;
  select array_agg(e.member_id order by e.ticket_no),
         jsonb_agg(jsonb_build_object('member_id', e.member_id, 'ticket_no', e.ticket_no, 'name', e.full_name) order by e.ticket_no)
    into v_ids, v_elig from public.chit_eligible_members(p_cycle_id) e where e.eligible;
  v_n := coalesce(array_length(v_ids,1),0);
  if v_n = 0 then raise exception 'No eligible members for this draw'; end if;
  v_lim := (4294967296 / v_n) * v_n;                 -- rejection sampling: no modulo bias
  loop
    v_b := gen_random_bytes(4);
    v_r := ('x' || encode(v_b,'hex'))::bit(32)::bigint;
    exit when v_r < v_lim;
  end loop;
  v_idx := (v_r % v_n)::integer + 1;
  v_win := v_ids[v_idx];
  select e->>'name', (e->>'ticket_no')::integer into v_name, v_tk
    from jsonb_array_elements(v_elig) e where (e->>'member_id')::uuid = v_win;
  insert into public.chit_draws (cycle_id, method, winner_member_id, eligible_snapshot, random_hash, idempotency_key, drawn_by)
  values (p_cycle_id, 'spin', v_win, v_elig, encode(digest(v_b,'sha256'),'hex'), p_idem, auth.uid())
  returning id into v_draw;
  perform public.write_audit('chit.spin_drawn','chit_cycle',p_cycle_id,null,
          jsonb_build_object('draw_id',v_draw,'eligible',v_n));
  return jsonb_build_object('draw_id',v_draw,'winner_member_id',v_win,'winner_name',v_name,
                            'ticket_no',v_tk,'eligible',v_elig,'status','drawn');
end $$;

create or replace function public.chit_run_spin(p_cycle_id uuid, p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_prev public.chit_draws; v_g public.chit_groups;
begin
  perform public.assert_permission('chit','draw');
  select * into v_prev from public.chit_draws where idempotency_key = p_idempotency_key;
  if found then
    return jsonb_build_object('draw_id',v_prev.id,'winner_member_id',v_prev.winner_member_id,
           'eligible',v_prev.eligible_snapshot,'status',v_prev.status,'replayed',true);
  end if;
  select g.* into v_g from public.chit_cycles c join public.chit_groups g on g.id = c.group_id where c.id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if v_g.receiver_method <> 'spin' then raise exception 'This group is set to "%" selection, not spin', v_g.receiver_method; end if;
  if exists (select 1 from public.chit_draws where cycle_id = p_cycle_id and status in ('drawn','confirmed')) then
    raise exception 'A draw already exists for this cycle. Confirm it, or request a redraw.';
  end if;
  return public.chit_spin_internal(p_cycle_id, p_idempotency_key);
end $$;

create or replace function public.chit_confirm_draw(p_draw_id uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare d public.chit_draws; g public.chit_groups; v_comm bigint; v_res jsonb; v_name text;
begin
  perform public.assert_permission('chit','draw');
  select * into d from public.chit_draws where id = p_draw_id for update;
  if not found or d.status <> 'drawn' then raise exception 'Only a provisional draw can be confirmed'; end if;
  select g2.* into g from public.chit_cycles c join public.chit_groups g2 on g2.id = c.group_id where c.id = d.cycle_id;
  v_comm := (g.pot_paise * g.commission_bp) / 10000;
  v_res := public.chit_declare_winner(d.cycle_id, d.winner_member_id, v_comm);
  update public.chit_draws set status='confirmed', confirmed_by=auth.uid(), confirmed_at=now() where id = d.id;
  select full_name into v_name from public.members where id = d.winner_member_id;
  perform public.chit_notify_group(g.id, 'Chit receiver selected', v_name || ' is the receiver for this month in ' || g.name || '.', 'success');
  perform public.write_audit('chit.draw_confirmed','chit_cycle',d.cycle_id,null,jsonb_build_object('draw_id',d.id));
  return v_res;
end $$;

create or replace function public.chit_redraw(p_draw_id uuid, p_reason text, p_idempotency_key text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare d public.chit_draws; g public.chit_groups; v_used integer;
begin
  perform public.assert_permission('chit','redraw');
  if length(coalesce(trim(p_reason),'')) < 5 then raise exception 'Give a reason for the redraw'; end if;
  select * into d from public.chit_draws where id = p_draw_id for update;
  if not found or d.status <> 'drawn' then raise exception 'Only a provisional (unconfirmed) draw can be redrawn'; end if;
  select g2.* into g from public.chit_cycles c join public.chit_groups g2 on g2.id = c.group_id where c.id = d.cycle_id;
  select count(*) into v_used from public.chit_draws where cycle_id = d.cycle_id and status = 'voided';
  if v_used >= g.max_redraws then raise exception 'Redraw limit (%) reached', g.max_redraws; end if;
  update public.chit_draws set status='voided', voided_reason=p_reason where id = d.id;
  perform public.write_audit('chit.redraw','chit_cycle',d.cycle_id,null,jsonb_build_object('voided',d.id,'reason',p_reason));
  return public.chit_spin_internal(d.cycle_id, p_idempotency_key);
end $$;

create or replace function public.chit_select_receiver_manual(
  p_cycle_id uuid, p_member_id uuid, p_reason text, p_override boolean default false)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare g public.chit_groups; e record; v_comm bigint; v_res jsonb; v_draw uuid;
begin
  perform public.assert_permission('chit','select');
  if length(coalesce(trim(p_reason),'')) < 10 then raise exception 'Write a clear reason (at least 10 characters)'; end if;
  select g2.* into g from public.chit_cycles c join public.chit_groups g2 on g2.id = c.group_id where c.id = p_cycle_id;
  if not found then raise exception 'Cycle not found'; end if;
  if exists (select 1 from public.chit_draws where cycle_id = p_cycle_id and status in ('drawn','confirmed')) then
    raise exception 'A receiver is already selected for this cycle';
  end if;
  select * into e from public.chit_eligible_members(p_cycle_id) x where x.member_id = p_member_id;
  if not found then raise exception 'That member is not in this chit group'; end if;
  if not e.eligible then
    if not p_override then raise exception 'Not eligible: %. Use override to continue.', e.reason; end if;
    perform public.assert_permission('chit','override');
  end if;
  v_comm := (g.pot_paise * g.commission_bp) / 10000;
  insert into public.chit_draws (cycle_id, method, status, winner_member_id, reason, was_override, drawn_by, confirmed_by, confirmed_at)
  values (p_cycle_id, 'manual', 'confirmed', p_member_id, p_reason, not e.eligible, auth.uid(), auth.uid(), now())
  returning id into v_draw;
  v_res := public.chit_declare_winner(p_cycle_id, p_member_id, v_comm);
  perform public.chit_notify_group(g.id, 'Chit receiver selected',
          e.full_name || ' was selected as receiver for this month in ' || g.name || '.', 'success');
  perform public.write_audit('chit.manual_receiver','chit_cycle',p_cycle_id,null,
          jsonb_build_object('draw_id',v_draw,'member',p_member_id,'override',not e.eligible,'reason',p_reason));
  return v_res || jsonb_build_object('draw_id', v_draw);
end $$;

-- E. Push notifications: devices and preferences ------------------------------
create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles (id) on delete cascade,
  endpoint text not null unique, p256dh text not null, auth_key text not null,
  user_agent text, created_at timestamptz not null default now(),
  last_success_at timestamptz, last_error text, revoked_at timestamptz
);
create index if not exists push_subscriptions_profile_idx on public.push_subscriptions (profile_id) where revoked_at is null;
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from public, anon, authenticated;

create table if not exists public.notification_prefs (
  profile_id uuid primary key references public.profiles (id) on delete cascade,
  push_enabled boolean not null default true
);
alter table public.notification_prefs enable row level security;
revoke all on public.notification_prefs from public, anon, authenticated;

create or replace function public.register_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_user_agent text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  insert into public.push_subscriptions (profile_id, endpoint, p256dh, auth_key, user_agent)
  values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_user_agent, 300))
  on conflict (endpoint) do update
    set profile_id = auth.uid(), p256dh = excluded.p256dh, auth_key = excluded.auth_key,
        user_agent = excluded.user_agent, revoked_at = null, last_error = null;
  insert into public.notification_prefs (profile_id, push_enabled) values (auth.uid(), true)
  on conflict (profile_id) do update set push_enabled = true;
end $$;

create or replace function public.unregister_push_subscription(p_endpoint text)
returns void language sql security definer set search_path = public, pg_temp as $$
  update public.push_subscriptions set revoked_at = now() where endpoint = p_endpoint and profile_id = auth.uid();
$$;

create or replace function public.set_push_enabled(p_enabled boolean)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.notification_prefs (profile_id, push_enabled) values (auth.uid(), p_enabled)
  on conflict (profile_id) do update set push_enabled = excluded.push_enabled;
$$;

create or replace function public.my_push_status()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'enabled', coalesce((select push_enabled from public.notification_prefs where profile_id = auth.uid()), true),
    'devices', (select count(*) from public.push_subscriptions where profile_id = auth.uid() and revoked_at is null));
$$;

-- F. Access (block 08 is default-deny) ----------------------------------------
revoke all on function
  public.admin_apply_template(uuid,text),
  public.chit_create_group(text,integer,integer,bigint,integer,smallint,smallint,text,boolean,smallint,date),
  public.chit_enroll_member(uuid,uuid,integer),
  public.chit_schedule_cycles(uuid),
  public.my_chit_dues(),
  public.chit_daily_job(),
  public.chit_notify_group(uuid,text,text,text),
  public.chit_eligible_members(uuid),
  public.chit_group_detail(uuid),
  public.chit_spin_internal(uuid,text),
  public.chit_run_spin(uuid,text),
  public.chit_confirm_draw(uuid),
  public.chit_redraw(uuid,text,text),
  public.chit_select_receiver_manual(uuid,uuid,text,boolean),
  public.register_push_subscription(text,text,text,text),
  public.unregister_push_subscription(text),
  public.set_push_enabled(boolean),
  public.my_push_status()
  from public, anon, authenticated;

grant execute on function
  public.admin_apply_template(uuid,text),
  public.chit_create_group(text,integer,integer,bigint,integer,smallint,smallint,text,boolean,smallint,date),
  public.chit_enroll_member(uuid,uuid,integer),
  public.chit_schedule_cycles(uuid),
  public.my_chit_dues(),
  public.chit_eligible_members(uuid),
  public.chit_group_detail(uuid),
  public.chit_run_spin(uuid,text),
  public.chit_confirm_draw(uuid),
  public.chit_redraw(uuid,text,text),
  public.chit_select_receiver_manual(uuid,uuid,text,boolean),
  public.register_push_subscription(text,text,text,text),
  public.unregister_push_subscription(text),
  public.set_push_enabled(boolean),
  public.my_push_status()
  to authenticated;

notify pgrst, 'reload schema';
