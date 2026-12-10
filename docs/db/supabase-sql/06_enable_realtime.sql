-- ZYTHUNA FINANCE - REALTIME
-- Run this once after installation blocks 01 through 05.
-- It keeps the sidebar approval badge and queued transaction screens current.

do $$
begin
  alter publication supabase_realtime add table public.transaction_meta;
exception
  when duplicate_object then null;
end;
$$;

do $$
begin
  alter publication supabase_realtime add table public.approvals;
exception
  when duplicate_object then null;
end;
$$;
