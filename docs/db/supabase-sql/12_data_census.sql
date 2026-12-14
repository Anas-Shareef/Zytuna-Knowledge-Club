-- =============================================================================
-- 12_data_census.sql  READ-ONLY. Shows how many rows each table holds.
-- =============================================================================

select table_name,
       (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from public.%I', table_name), false, true, '')))[1]::text::int as row_count
from information_schema.tables
where table_schema = 'public' and table_type = 'BASE TABLE'
order by row_count desc, table_name;

-- Does money reconcile? (should return balanced = true, delta_paise = 0)
select public.reconcile_ledger();

-- Who can sign in, and as what?
select p.email, p.role, p.status, m.approval_status, m.member_number
from public.profiles p
left join public.members m on m.id = p.member_id
order by p.created_at;

-- Auth users with NO profile (these cannot pass the login gate)
select u.id, u.email
from auth.users u
left join public.profiles p on p.id = u.id
where p.id is null;
