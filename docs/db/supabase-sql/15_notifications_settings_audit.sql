-- =============================================================================
-- 15_notifications_settings_audit.sql
-- Run after 01-14.
-- Covers: Notifications inbox/templates/broadcast, versioned & audited settings,
--         Audit log explorer, Member detail drawer bundle, CSV import_jobs,
--         Wallet freeze/unfreeze, Expense budgets.
-- =============================================================================

-- A. Notification templates & inbox / broadcast RPCs ---------------------------
create table if not exists public.notification_templates (
  code       text primary key,
  name       text not null,
  title      text not null,
  body       text not null,
  kind       text not null default 'info' check (kind in ('info','warning','success','error')),
  channel    text not null default 'in_app_and_push',
  updated_at timestamptz not null default now()
);
alter table public.notification_templates enable row level security;
drop policy if exists ref_read_notif_templates on public.notification_templates;
create policy ref_read_notif_templates on public.notification_templates
  for select to authenticated using (true);
revoke all on public.notification_templates from public, anon, authenticated;
grant select on public.notification_templates to authenticated;

insert into public.notification_templates (code, name, title, body, kind) values
  ('chit_d3',         'Chit due in 3 days',   'Chit payment reminder',     'Your monthly chit installment is due in 3 days.', 'info'),
  ('chit_d0',         'Chit due today',       'Chit payment due today',    'Your monthly chit installment is due today before midnight IST.', 'warning'),
  ('chit_expired',    'Chit expired',         'Chit payment expired',      'Your chit installment passed the due date and is marked expired.', 'error'),
  ('payment_verified','Payment verified',     'Payment verified',          'Your payment has been verified and credited.', 'success'),
  ('member_approved', 'Membership approved',  'Membership approved',       'Your Zytuna Knowledge Club membership is now active.', 'success')
on conflict (code) do nothing;

-- Fix notifications update policy so members can mark member_id notifications as read
drop policy if exists own_notifications_update on public.notifications;
create policy own_notifications_update on public.notifications
  for update to authenticated
  using (profile_id = auth.uid() or member_id = public.current_member_id() or public.current_role_name() in ('super_admin','admin'))
  with check (profile_id = auth.uid() or member_id = public.current_member_id() or public.current_role_name() in ('super_admin','admin'));

create or replace function public.notifications_inbox(
  p_limit       integer default 50,
  p_offset      integer default 0,
  p_unread_only boolean default false
)
returns table (
  id uuid,
  title text,
  body text,
  kind text,
  read_at timestamptz,
  created_at timestamptz,
  member_id uuid,
  member_name text,
  total_count bigint,
  unread_count bigint
)
language sql stable security definer set search_path = public, pg_temp
as $$
  with scoped as (
    select n.*, m.full_name as member_name
      from public.notifications n
      left join public.members m on m.id = n.member_id
     where (
       public.current_role_name() in ('super_admin', 'admin')
       or n.profile_id = auth.uid()
       or n.member_id = public.current_member_id()
     )
  )
  select s.id, s.title, s.body, s.kind, s.read_at, s.created_at, s.member_id, s.member_name,
         count(*) over () as total_count,
         (select count(*) from scoped u where u.read_at is null) as unread_count
    from scoped s
   where (not p_unread_only or s.read_at is null)
   order by s.created_at desc
   limit greatest(1, least(coalesce(p_limit, 50), 100))
   offset greatest(coalesce(p_offset, 0), 0);
$$;

create or replace function public.notification_mark_read(p_id uuid default null)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_n integer;
begin
  if auth.uid() is null then raise exception 'Not signed in' using errcode = '42501'; end if;
  update public.notifications
     set read_at = now()
   where read_at is null
     and (p_id is null or id = p_id)
     and (
       profile_id = auth.uid()
       or member_id = public.current_member_id()
       or public.current_role_name() in ('super_admin', 'admin')
     );
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function public.notification_broadcast(
  p_title      text,
  p_body       text,
  p_kind       text default 'info',
  p_audience   text default 'all_members',
  p_member_ids uuid[] default null
)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_n integer := 0;
begin
  perform public.assert_permission('notifications', 'view');
  if coalesce(trim(p_title), '') = '' then raise exception 'Title is required'; end if;
  if p_kind not in ('info','warning','success','error') then raise exception 'Invalid kind'; end if;

  if p_audience = 'selected' and coalesce(array_length(p_member_ids, 1), 0) > 0 then
    insert into public.notifications (member_id, title, body, kind)
    select m.id, trim(p_title), nullif(trim(p_body), ''), p_kind
      from public.members m
     where m.id = any(p_member_ids) and m.deleted_at is null;
    get diagnostics v_n = row_count;
  elsif p_audience = 'staff' then
    insert into public.notifications (profile_id, title, body, kind)
    select p.id, trim(p_title), nullif(trim(p_body), ''), p_kind
      from public.profiles p
     where p.role in ('super_admin','admin','reviewer') and p.status = 'active';
    get diagnostics v_n = row_count;
  else
    insert into public.notifications (member_id, title, body, kind)
    select m.id, trim(p_title), nullif(trim(p_body), ''), p_kind
      from public.members m
     where m.deleted_at is null and m.approval_status = 'approved' and m.status = 'active';
    get diagnostics v_n = row_count;
  end if;

  perform public.write_audit('notification.broadcast', 'notification', null, null,
    jsonb_build_object('title', trim(p_title), 'audience', p_audience, 'recipients', v_n));
  return v_n;
end $$;

-- B. Settings (versioned & audited) --------------------------------------------
create or replace function public.settings_list()
returns table (key text, value text, description text, updated_at timestamptz)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('settings', 'view');
  return query
  select s.key, s.value, s.description, s.updated_at
    from public.platform_settings s
   order by s.key;
end $$;

create or replace function public.settings_update(p_updates jsonb)
returns integer language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_kv     record;
  v_before jsonb;
  v_count  integer := 0;
begin
  perform public.assert_permission('settings', 'edit');
  if p_updates is null or jsonb_typeof(p_updates) <> 'object' then
    raise exception 'Updates must be a JSON object' using errcode = '22023';
  end if;

  select jsonb_object_agg(key, value) into v_before from public.platform_settings;

  for v_kv in select key, value from jsonb_each_text(p_updates) loop
    insert into public.platform_settings (key, value, updated_at)
    values (v_kv.key, v_kv.value, now())
    on conflict (key) do update set value = excluded.value, updated_at = now();
    v_count := v_count + 1;
  end loop;

  perform public.write_audit('settings.updated', 'platform_settings', null, v_before, p_updates);
  return v_count;
end $$;

-- C. Audit log explorer --------------------------------------------------------
create or replace function public.audit_log_list(
  p_action      text default null,
  p_entity_type text default null,
  p_search      text default null,
  p_from        date default null,
  p_to          date default null,
  p_limit       integer default 25,
  p_offset      integer default 0
)
returns table (
  id          uuid,
  actor_id    uuid,
  actor_name  text,
  actor_email text,
  action      text,
  entity_type text,
  entity_id   uuid,
  before      jsonb,
  after       jsonb,
  created_at  timestamptz,
  total_count bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare v_q text := nullif(trim(coalesce(p_search, '')), '');
begin
  perform public.assert_permission('audit', 'view');
  return query
  select a.id,
         a.actor_id,
         coalesce(p.full_name, 'System') as actor_name,
         p.email as actor_email,
         a.action,
         a.entity_type,
         a.entity_id,
         a.before,
         a.after,
         a.created_at,
         count(*) over () as total_count
    from public.audit_logs a
    left join public.profiles p on p.id = a.actor_id
   where (p_action is null or p_action = '' or a.action ilike '%' || p_action || '%')
     and (p_entity_type is null or p_entity_type = '' or a.entity_type = p_entity_type)
     and (p_from is null or a.created_at >= p_from::timestamptz)
     and (p_to is null or a.created_at < (p_to + 1)::timestamptz)
     and (
       v_q is null
       or a.action ilike '%' || v_q || '%'
       or coalesce(a.entity_type, '') ilike '%' || v_q || '%'
       or coalesce(p.full_name, '') ilike '%' || v_q || '%'
       or coalesce(p.email, '') ilike '%' || v_q || '%'
     )
   order by a.created_at desc
   limit greatest(1, least(coalesce(p_limit, 25), 100))
   offset greatest(coalesce(p_offset, 0), 0);
end $$;

-- D. Member detail drawer bundle & CSV import ----------------------------------
create or replace function public.member_detail_bundle(p_member_id uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp
as $$
declare
  v_wallet jsonb;
begin
  if p_member_id is distinct from public.current_member_id() then
    perform public.assert_permission('members', 'view');
  end if;

  select to_jsonb(w.*) into v_wallet from public.wallet_accounts w where w.member_id = p_member_id;

  return jsonb_build_object(
    'wallet', coalesce(v_wallet, jsonb_build_object('available_paise', 0, 'pending_paise', 0, 'locked_paise', 0, 'withdrawn_paise', 0, 'wallet_status', 'active')),
    'chit_groups', coalesce((
      select jsonb_agg(jsonb_build_object(
        'group_id', g.id, 'group_name', g.name, 'ticket_no', cm.ticket_no,
        'is_prized', cm.is_prized, 'prize_cycle_no', cm.prize_cycle_no, 'status', cm.status
      ))
      from public.chit_members cm join public.chit_groups g on g.id = cm.group_id
      where cm.member_id = p_member_id
    ), '[]'::jsonb),
    'emergency_loans', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', l.id, 'principal_paise', l.principal_paise, 'outstanding_paise', l.outstanding_paise,
        'status', l.status, 'due_date', l.due_date
      ) order by l.created_at desc)
      from public.emergency_loans l where l.member_id = p_member_id
    ), '[]'::jsonb),
    'zythuna_total_paise', coalesce((
      select sum(amount_paise) from public.zf_contributions where member_id = p_member_id and status = 'verified'
    ), 0),
    'transactions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'transaction_id', tm.transaction_id, 'reference', lt.reference, 'category', c.name,
        'direction', tm.direction, 'amount_paise', tm.amount_paise, 'status', tm.status,
        'created_at', tm.created_at
      ) order by tm.created_at desc)
      from public.transaction_meta tm
      join public.ledger_transactions lt on lt.id = tm.transaction_id
      join public.transaction_categories c on c.id = tm.category_id
      where tm.member_id = p_member_id
      limit 25
    ), '[]'::jsonb),
    'bank_accounts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', b.id, 'bank_name', b.bank_name, 'account_last4', b.account_last4,
        'ifsc', b.ifsc, 'is_primary', b.is_primary, 'verified', b.verified
      ) order by b.is_primary desc, b.created_at desc)
      from public.member_bank_accounts b where b.member_id = p_member_id and b.deleted_at is null
    ), '[]'::jsonb),
    'activity', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id, 'action', a.action, 'created_at', a.created_at, 'after', a.after
      ) order by a.created_at desc)
      from public.audit_logs a where a.entity_id = p_member_id
      limit 20
    ), '[]'::jsonb)
  );
end $$;

create or replace function public.member_import_batch(p_file_name text, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_row    jsonb;
  v_ok     integer := 0;
  v_fail   integer := 0;
  v_total  integer := 0;
  v_errors jsonb := '[]'::jsonb;
  v_name   text;
  v_email  text;
  v_phone  text;
  v_job_id uuid;
begin
  perform public.assert_permission('members', 'edit');
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'Rows must be a JSON array' using errcode = '22023';
  end if;

  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_total := v_total + 1;
    v_name  := nullif(trim(coalesce(v_row ->> 'full_name', '')), '');
    v_email := nullif(lower(trim(coalesce(v_row ->> 'email', ''))), '');
    v_phone := nullif(trim(coalesce(v_row ->> 'phone', '')), '');

    if v_name is null then
      v_fail := v_fail + 1;
      v_errors := v_errors || jsonb_build_object('row', v_total, 'error', 'Missing full_name');
      continue;
    end if;

    begin
      insert into public.members (full_name, email, phone, status, approval_status, member_number, approved_by, approved_at)
      values (v_name, v_email, v_phone, 'active', 'approved', 'ZKC-' || nextval('public.member_number_seq'), auth.uid(), now());
      v_ok := v_ok + 1;
    exception when others then
      v_fail := v_fail + 1;
      v_errors := v_errors || jsonb_build_object('row', v_total, 'email', v_email, 'error', SQLERRM);
    end;
  end loop;

  insert into public.import_jobs (file_name, status, rows_total, rows_ok, rows_failed, errors, created_by)
  values (coalesce(nullif(trim(p_file_name), ''), 'members.csv'),
          case when v_ok > 0 then 'committed' else 'failed' end,
          v_total, v_ok, v_fail, v_errors, auth.uid())
  returning id into v_job_id;

  perform public.write_audit('member.csv_imported', 'import_job', v_job_id, null,
    jsonb_build_object('file', p_file_name, 'total', v_total, 'ok', v_ok, 'failed', v_fail));

  return jsonb_build_object('job_id', v_job_id, 'total', v_total, 'ok', v_ok, 'failed', v_fail, 'errors', v_errors);
end $$;

-- E. Wallet freeze/unfreeze & Expense budgets ----------------------------------
create or replace function public.wallet_toggle_freeze(
  p_member_id uuid,
  p_freeze    boolean,
  p_reason    text default null
)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
declare v_status text := case when p_freeze then 'frozen' else 'active' end;
begin
  perform public.assert_permission('wallets', 'approve');
  insert into public.wallet_status (member_id, status, reason, updated_by, updated_at)
  values (p_member_id, v_status, p_reason, auth.uid(), now())
  on conflict (member_id) do update
    set status = excluded.status, reason = excluded.reason, updated_by = auth.uid(), updated_at = now();

  perform public.write_audit(case when p_freeze then 'wallet.frozen' else 'wallet.unfrozen' end,
    'member', p_member_id, null, jsonb_build_object('reason', p_reason));
end $$;

create or replace function public.expense_budget_overview(p_month date default date_trunc('month', current_date)::date)
returns table (
  category_id   uuid,
  code          text,
  name          text,
  budget_paise  bigint,
  actual_paise  bigint
)
language plpgsql stable security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('expenses', 'view');
  return query
  select ec.id,
         ec.code,
         ec.name,
         coalesce(eb.budget_paise, 0) as budget_paise,
         coalesce(sum(e.amount_paise) filter (where e.status in ('approved','paid') and date_trunc('month', e.expense_date)::date = date_trunc('month', p_month)::date), 0)::bigint as actual_paise
    from public.expense_categories ec
    left join public.expense_budgets eb on eb.category_id = ec.id and eb.period_month = date_trunc('month', p_month)::date
    left join public.expenses e on e.category_id = ec.id and e.deleted_at is null
   where ec.is_active
   group by ec.id, ec.code, ec.name, eb.budget_paise
   order by ec.name;
end $$;

create or replace function public.expense_budget_upsert(
  p_category_id  uuid,
  p_period_month date,
  p_budget_paise bigint
)
returns void language plpgsql security definer set search_path = public, pg_temp
as $$
begin
  perform public.assert_permission('expenses', 'approve');
  insert into public.expense_budgets (category_id, period_month, budget_paise)
  values (p_category_id, date_trunc('month', p_period_month)::date, p_budget_paise)
  on conflict (category_id, period_month) do update set budget_paise = excluded.budget_paise;
end $$;

-- Grants -----------------------------------------------------------------------
revoke all on function
  public.notifications_inbox(integer, integer, boolean),
  public.notification_mark_read(uuid),
  public.notification_broadcast(text, text, text, text, uuid[]),
  public.settings_list(),
  public.settings_update(jsonb),
  public.audit_log_list(text, text, text, date, date, integer, integer),
  public.member_detail_bundle(uuid),
  public.member_import_batch(text, jsonb),
  public.wallet_toggle_freeze(uuid, boolean, text),
  public.expense_budget_overview(date),
  public.expense_budget_upsert(uuid, date, bigint)
  from public, anon, authenticated;

grant execute on function
  public.notifications_inbox(integer, integer, boolean),
  public.notification_mark_read(uuid),
  public.notification_broadcast(text, text, text, text, uuid[]),
  public.settings_list(),
  public.settings_update(jsonb),
  public.audit_log_list(text, text, text, date, date, integer, integer),
  public.member_detail_bundle(uuid),
  public.member_import_batch(text, jsonb),
  public.wallet_toggle_freeze(uuid, boolean, text),
  public.expense_budget_overview(date),
  public.expense_budget_upsert(uuid, date, bigint)
  to authenticated;

notify pgrst, 'reload schema';
