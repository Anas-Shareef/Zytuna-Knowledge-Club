# Phase 0 audit — findings and remediation

Date: 2026-12-11
Scope: Zythuna Finance (repo `D:\zytuna web`), Supabase project `tlocyfjeesiaswatthdi`, deployed at `https://zytuna-knowledge-club-7fbx.vercel.app`.
Method: static audit of `docs/db/supabase-sql/*.sql`, repository code read, git history, and build/test runs. No live database access was available (no local Postgres, and the Supabase project is not reachable from this environment), so anything requiring a signed-in session is labelled **Reported** or **Unknown**.

## Evidence convention

| Label | Meaning |
| --- | --- |
| Observed | Verified in this repo: file content, code path, command output |
| Reported | Stated in an earlier Lovable/console summary, not independently re-verified |
| Unknown | Cannot be seen from outside; needs the live checklist at the end |

## Summary

| Measure | Result |
| --- | --- |
| Tables in schema | 42 |
| Tables with RLS enabled | 42 (100%) |
| Tables with at least one policy | 42 (100%) |
| Views | 1 (`wallet_accounts`), `security_invoker = true` |
| Functions | 58 |
| `SECURITY DEFINER` functions | 41 |
| `SECURITY DEFINER` functions with no caller check (before fix) | 14 |
| Blanket grants for signed-in users (before fix) | `select` on all tables, `execute` on all functions |
| Unit tests | 49 / 49 pass |
| Typecheck / production build | clean / passes |

The schema side is in much better shape than the PRD assumed: every table already has RLS and a policy. The real Phase 0 problem is **not missing RLS — it is over-broad API grants combined with unguarded `SECURITY DEFINER` functions**, plus the fact that all of this lives in hand-run SQL files instead of migrations.

## Findings

### F1 — Blanket grants expose every table (Critical, fixed in block 8)

Block 7 fixed the 403 by running:

```sql
grant select on all tables in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
alter default privileges in schema public grant select on tables to authenticated;
```

That is safe only if every policy is correct forever, and it makes every **future** table readable by default. It directly contradicts the PRD rule “default deny: new table = RLS on + no grants until a policy is written and tested”.

Status: replaced. `08_access_hardening.sql` revokes the blanket grant and re-grants `select` one table at a time, each line naming the table, who reads it and the policy that filters rows.

### F2 — Fourteen `SECURITY DEFINER` functions had no caller check (Critical, fixed in block 8)

Static scan of all 58 function bodies for `assert_permission`, `has_permission` or `auth.uid()`:

| Function | Exposure before fix | Remediation |
| --- | --- | --- |
| `post_leg` | Any signed-in user could write one ledger leg — i.e. mint money | execute revoked |
| `post_routed_legs` | Internal posting helper, callable from the browser | execute revoked |
| `ensure_member_wallet` | Created accounts for an arbitrary member | execute revoked |
| `wallet_account` | Returned another member's account id | execute revoked |
| `account_for_kind` | Resolved internal accounts | execute revoked |
| `account_balance` | Read any account's balance | execute revoked |
| `next_reference` | Allocated transaction references | execute revoked |
| `setting` | Read platform settings directly | execute revoked |
| `required_approvals_for` | Revealed the four-eyes threshold | execute revoked |
| `approval_queue` | Any user could read the whole pending queue, including member names and amounts | `assert_permission('approvals','view')` added |
| `series_inflow_outflow` | Any user could read aggregate money flow | staff-only guard + per-module `view` check added |
| `wallet_statement` | Any user could read **any** member's statement by passing their id | self-or-`wallets`/`view` check added |
| `check_emergency_eligibility` | Any user could read another member's eligibility, contribution total and pool balance | self-or-`emergency`/`view` check added |
| `void_transaction` | No direct check | **Delegates**: calls `reverse_transaction`, which calls `assert_permission(module,'reverse')`. Verified by reading the body; no change needed |
| `reconcile_ledger` | Any signed-in user could run whole-book reconciliation and read total debits/credits | Super Admin guard added (service-key calls still allowed: `auth.uid() is null`) |
| `write_audit` | Any signed-in user could insert audit rows, attributed to themselves | execute revoked; called only from inside definer functions |

Reading `void_transaction` and `reconcile_ledger` by hand matters: the first regex pass over the SQL labelled `reconcile_ledger` as "checked" because its body contains `auth.uid()` (to stamp `run_by`), which is an identity read, not a permission check. Nineteen definer functions were re-reviewed by hand; `apply_domain_approval` (called only by `approve_money_event`) and `write_audit` are internal and are now revoked, and `current_member_id()` deliberately returns only the caller's own id.

Status: fixed in `08_access_hardening.sql`; the internal helpers are revoked from `authenticated` and the four read RPCs now check the caller.

### F3 — Default privileges were open (High, fixed in block 8)

`alter default privileges … grant select on tables to authenticated` meant every table added by a future migration became world-readable to signed-in users with no policy review. PostgreSQL also grants `EXECUTE` on new functions to `PUBLIC` by default, so new functions were callable by `anon` unless someone remembered to revoke.

Status: block 8 revokes default `select`, default table/sequence privileges, and default `EXECUTE` to `public`, `anon` and `authenticated`. New objects are now dark until granted on purpose.

### F4 — Permission-name constraint mismatch (High, open)

`role_permissions.action` allows `view, create, edit, approve, delete, export, reverse`. Seeded modules are `transactions, wallets, approvals, chit, emergency, zythuna, expenses`. There is **no** `role_permissions` row for `members`, `admins`, `roles`, `reports`, `audit`, `notifications` or `settings`, and `module` has no foreign key or check constraint at all.

Consequences: a typo in a module name silently yields `false` from `has_permission` (fail-closed, but invisible), and staff cannot be granted the people/settings pages that the PRD lists.

Status: open. Belongs to Phase 4 (People and governance) — needs a `permission_modules` reference table plus a foreign key from `role_permissions.module`, and a backfill for the missing modules.

### F5 — Verification was manual and undocumented (High, partially fixed)

`README.md` listed the run order and a few verification queries, but nothing asserted that the grants matched the policies, and there was no CI.

Status: `README.md` now documents the eight-block order, the block 8 re-run rule, and grant-count checks. Block 8 emits a `WARNING` naming any table without a read grant. CI is added in `.github/workflows/ci.yml` (typecheck, unit tests, production build). RLS role tests are still missing — Phase 1 exit criterion.

### F6 — Sample data still lives outside `seed.sql` (High, partially fixed)

The seven money pages now read through `src/lib/finance-repositories.ts`. Remaining hard-coded data:

| File | Content | Used by |
| --- | --- | --- |
| `src/lib/finance-demo-data.ts` | Named members (`Asha Nair`, `Ravi Menon`, `Meera Das`, `Arjun Rao`), transaction references, KPIs, wallet totals | Super Admin dashboard/overview cards and sparkline series |
| `src/lib/page-specs.ts` | Full row/KPI specs for the non-live pages | Members, Admins, Roles, Reports, Audit, Notifications, Settings, Expenses detail, and the Admin/Member panels |

Status: open, tracked per phase. The rule already in `AGENTS.md` stands: role dashboards stay presentation-only mocks until authenticated data and server-enforced permissions exist, so the demo never implies that financial writes are secure.

### F7 — No migration discipline (High, open, blocked by project rule)

The PRD asks for timestamped `supabase/migrations/`. This repo is Lovable-managed, and the project rule says not to add or edit `supabase/migrations/` or `drizzle/` — schema changes go through Lovable.

Status: deliberate deviation, recorded here. The install blocks in `docs/db/supabase-sql/` are the forward-only, ordered equivalent: `01`–`08`, each idempotent, each re-runnable, with a documented run order and a `WARNING` when the grant list and the table list drift apart. This should be revisited if the project ever moves off Lovable-managed migrations.

### F8 — Brand spelling is inconsistent (Medium, open)

The logo reads “ZYTUNA Knowledge Club”; the finance app and every SQL comment say “Zythuna”. This is PRD open decision 1 and blocks final copy, email templates and document headers.

### F9 — Analytics provenance (Unknown)

Dashboard and Analytics totals are still demo constants (`finance-demo-data.ts`). Whether the live KPI RPCs (`kpi_transactions`, `kpi_wallets`, `kpi_approvals`, `kpi_chit`, `kpi_emergency`, `kpi_zythuna`, `kpi_expenses`) reconcile with the ledger cannot be confirmed without a database.

### F10 — Live behaviour after the access fix (Reported/Unknown)

Reported: the 403s are gone after block 7, and the session gate now shows a timeout instead of hanging. Unknown: whether a signed-in Super Admin actually sees populated pages, because the project needs `.env.local` / Vercel env vars plus a first Auth user with a `public.profiles` row.

## Invariant coverage

| PRD invariant | Where it is enforced | Tested? |
| --- | --- | --- |
| Debits = credits per transaction | `assert_balanced()` called by `post_leg`; `reconcile_ledger()` counts unbalanced transactions | No RLS/ledger test yet |
| Displayed balance = sum of ledger entries | `wallet_accounts` view and `account_balance()` both read `ledger_entries` | No |
| Sidebar badge = approvals count | UI only (`kpi_approvals` vs `approval_queue` rows) | No |
| Fund total = pool account balance | `kpi_*` functions read pool accounts | No |
| No negative available balance | `wallet_withdraw` / `adjust_wallet_balance` guards | No |
| Every state change audited + idempotent | `write_audit()` and `p_idempotency_key` unique indexes | No |

Phase 1 must turn this table into executable tests; right now it is a reading exercise.

## Live checklist (needs a signed-in session)

Run after blocks `01`–`08`, once env vars and the first Super Admin exist.

1. `select public.reconcile_ledger();` → `status = 'balanced'`, `delta_paise = 0`.
2. `select public.kpi_transactions('today');` → parses, non-error.
3. `select public.kpi_wallets();` and `select public.kpi_approvals();` → non-error.
4. `select count(*) from public.chit_groups;` as Super Admin → `200`, not `403`.
5. As a **member** session: `select * from public.approval_queue();` → `42501`.
6. As a **member** session: `select public.wallet_statement('<other-member-uuid>');` → `42501`.
7. As a **member** session: `select * from public.chit_groups;` → only groups they belong to.
8. Network tab on Dashboard: no 4xx, no request to `service_role`.
9. Change one row through the app, then re-run `reconcile_ledger()` → still balanced.
10. Confirm `audit_logs` gained a row for that change.

## Phase 1 work items opened by this audit

1. RLS role tests over the REST API for `super_admin`, `admin`, `member` (definition of done item 2).
2. Ledger reconciliation + idempotency + reversal tests (Phase 2 exit criterion, pulled forward).
3. `permission_modules` reference table and module foreign key (F4).
4. CI must run `npx tsc --noEmit`, `npm run test`, `npm run build` on every merge.
5. Delete `finance-demo-data.ts` KPIs as each live page lands; keep only labelled demo data for the mock role panels.
6. Resolve the seven PRD open decisions (brand spelling, chit rules, four-eyes threshold, void window, month-end locking, notification channels, staging budget).
