# Super Admin › Admins — implementation notes

Route: `/super-admin/admins` · PRD: “Dynamic Super Admin › Admins Page” v1.0 (13 Dec 2026)

The PRD was reconciled against the schema that is already installed by
`docs/db/supabase-sql/01`–`08`, not copied. This file records what was built,
where each requirement is enforced, and every deliberate deviation.

## 1. What runs where

| Layer | File | Role |
| --- | --- | --- |
| Schema + RPCs | `docs/db/supabase-sql/09_admins_dynamic.sql` | Tables, permission catalog, RLS, 13 security-definer RPCs, last-Super-Admin trigger |
| RPC contract | `src/lib/admins-repositories.ts` | Typed wrappers, page size, catalog helpers |
| Page | `src/components/admins-page.tsx` | KPIs, tabs, search/filter/pagination, dialogs, activity panel |
| Routing | `src/components/finance-dashboard.tsx` | `DashboardModulePage` renders `AdminsPage` for `super-admin` + module `admins` |
| Invite claim | `src/components/supabase-session-gate.tsx` | Calls `accept_admin_invitation()` once per sign-in, then refreshes the profile |

Install order is in `docs/db/supabase-sql/README.md`: block `09` runs last, and
`08` → `09` must be re-run together whenever `08` is re-run.

## 2. Requirement coverage

| ID | PRD requirement | Status | Where |
| --- | --- | --- | --- |
| F1 | Summary cards | Done | `admin_stats()` |
| F2 | Admins table (name, email, role, status, permissions, last sign-in, created) | Done | `admin_list()` + `last_sign_in_at` from `auth.users` |
| F3 | Search by name/email, status filter, server-side pagination 25/page | Done | `admin_list(p_search, p_status, p_limit, p_offset)`, `total_count` window column |
| F4 | Invite admin with permission checkboxes | Done, **no email** | `admin_invite()` + invite dialog |
| F5 | Accept invitation after email verification | Done | `accept_admin_invitation()`, called by the session gate |
| F6 | Pending invitations with revoke/resend | Done | `admin_pending_invitations()`, `admin_revoke_invitation()`, `admin_resend_invitation()` |
| F7 | Edit permissions | Done | `admin_set_permissions()` + permissions dialog |
| F8 | Suspend / reactivate with confirmation | Done | `admin_set_status()` + confirm dialog with mandatory reason |
| F9 | Remove admin rights, keep the person | Done | `admin_remove()` → role `member`, permissions deleted |
| F10 | Promote an existing member | Done | `admin_grant()`, `admin_member_candidates()` + promote dialog |
| F11 | Audit log viewer | Done | `admin_recent_activity()` + “Recent admin activity” panel; full log stays in `audit_logs` / SQL |
| F12 | Realtime updates | **Deferred (P2)** | No subscription; the page invalidates after each mutation and has a Refresh button |
| F13 | CSV export | **Deferred (P2)** | Not shipped — see §6 |

## 3. Business rules and where they are enforced

| Rule | Enforced by |
| --- | --- |
| Only a Super Admin can read or change admins | `assert_super_admin()` inside every RPC; `42501` for anyone else. RLS also hides the three new tables |
| A Super Admin cannot suspend, remove or demote themselves | explicit self-checks in `admin_set_status`, `admin_remove`, `admin_set_permissions` |
| A Super Admin cannot be suspended or removed at all | `admin_set_status` / `admin_remove` refuse role `super_admin` |
| The last Super Admin survives | `protect_last_super_admin` trigger on `profiles` (delete and demote) |
| One pending invite per email | partial unique index `admin_invitations_pending_email_key` on `lower(email) where status = 'pending'` |
| Invites expire after 7 days | `expires_at default now() + interval '7 days'`; acceptance requires `expires_at > now()`; the UI marks expired rows |
| Suspended admins lose access immediately | `current_role_name()` returns `member` unless `profiles.status = 'active'`, so every existing RLS policy closes on the next request |
| Acceptance needs a verified, matching email | `accept_admin_invitation()` matches `lower(auth.users.email)` and raises `42501` while `email_confirmed_at` is null |
| Every action writes one audit row | each write RPC calls `write_audit(...)` exactly once |
| Direct table writes are impossible | RLS enabled with select-only policies; `insert`/`update`/`delete` revoked from `authenticated` |
| `anon` has nothing | block 8's default-deny plus block 9's explicit grants to `authenticated` only |

## 4. Deliberate deviations from the PRD

1. **`profiles.role` stays the only role store — no `user_roles` table.**
   Every policy in blocks 4, 5 and 7 reads roles through `current_role_name()`,
   which reads `profiles.role`. A second table would create two sources of truth
   that can disagree, and privilege escalation is exactly what the PRD wants to
   avoid. The unique-pair property the PRD wanted is structural here: one row per
   user, one role per row, constrained by `profiles_role_check`.

2. **Permission keys follow the existing catalog**, not the PRD's
   `members.view` / `funds.manage` list. The installed app already names modules
   `transactions`, `wallets`, `approvals`, `chit`, `emergency`, `zythuna`,
   `expenses`, plus `members`, `reports`, `audit`, `admins`, `roles`, `settings`,
   `notifications`. Using the real module names means `has_permission()` can be
   used by the money pages without a translation layer.

3. **Per-admin permissions are authoritative and fixed roles are kept.**
   The PRD left this open (open question 2). `has_permission()` now answers
   `role = 'admin'` from `admin_permissions` only, so the checkboxes really decide
   access. `role_permissions` is still used for other roles and provides the
   default template for invites and promotions. Super Admins are implicit and
   cannot be edited.

4. **Invitation acceptance needs no secret.** The PRD's token-in-link flow needs
   an email sender. Acceptance therefore matches the verified email address,
   which the database already trusts. The token is still stored and returned, so
   a token link can be added later without a schema change.

5. **No Edge Function is shipped.** `send-admin-invite` and `set-user-ban` need
   the service-role key and a deploy step this repo cannot perform. Both are
   documented in `docs/edge-functions/send-admin-invite.md` and are optional: the
   page works without them.

6. **Expired invites are shown, not silently deleted.** `admin_pending_invitations()`
   returns pending rows including expired ones with `is_expired = true`, so the
   Super Admin can resend instead of wondering where the invite went. Resend
   pushes `expires_at` forward by 7 days and rotates the token.

7. **The UI gate is convenience; the database is the gate.** `DashboardModulePage`
   renders the page for the `super-admin` route only, but a signed-in member who
   opens the URL anyway still gets `42501` and the page shows a
   permission-denied state instead of data.

## 5. Manual acceptance test

Run block `09` after `08`, create the first Super Admin (§ README “First Super
Admin”), then:

1. **Non-Super-Admin is refused.** Sign in as an `admin` (with any permissions)
   and open `/super-admin/admins`, or run `select * from public.admin_list();`
   in the SQL editor → `42501`.
2. **Invite round-trip.** Invite `someone@example.com` with only
   `members.view` + `reports.view`. A pending row appears in the second tab with
   those two chips. Have that person sign up with the same address, confirm the
   email, sign in → the session gate claims the invite, the profile becomes
   `admin / active`, and `select * from public.admin_permissions where user_id = auth.uid()`
   returns exactly two rows.
3. **Suspend blocks immediately.** Suspend the new admin with a reason. Their
   next request in the app fails every money read; `select public.current_role_name()`
   returns `member` for them. Reactivate → access returns.
4. **Self-protection.** As the Super Admin, try to suspend or remove yourself and
   try to demote the last Super Admin → clear errors, no rows change.
5. **Audit.** After steps 2–4,
   `select action, actor_id, entity_type, created_at from public.audit_logs where action like 'admin.%' order by created_at desc;`
   shows one row per action (`admin.invite`, `admin.accept_invite`,
   `admin.set_status`, `admin.set_permissions`, `admin.grant`, `admin.remove`,
   `admin.revoke_invite`, `admin.resend_invite`).
6. **Nothing hard-coded.** Rename a profile or change a permission in SQL; press
   Refresh and the table/cards follow.

## 6. Deferred, and why

- **Realtime (F12):** would need a publication plus client subscription and
  re-render rules for three tables. Low value next to a Refresh button and
  post-mutation invalidation; revisit after the page has real traffic.
- **CSV export (F13):** exporting only the visible page would be misleading, and
  a full export needs a separate streaming RPC. Deferred rather than shipped wrong.
- **Group / chapter scoping** (PRD open question 3): needs a `scope` column and a
  change to `admin_list`, `has_permission` and each domain table's policy. Not
  worth guessing at without the real org structure.
- **Email invitation and Auth ban:** see `docs/edge-functions/send-admin-invite.md`.

## 7. Known limits

- Search uses `ilike '%term%'`, so it is a sequential scan. At the PRD's 1,000-admin
  ceiling that is still sub-50 ms on Supabase; add `pg_trgm` indexes only if the
  roster grows by an order of magnitude.
- `admin_list` includes role `reviewer` rows (they are staff, not members). Counts
  in `admin_stats` treat `admin` and `reviewer` as admins and report Super Admins
  separately.
- Suspending a profile does not disable the Supabase Auth user, so the password
  still works; the person just gets `member`-level access to everything.
- The activity panel shows the last 8 admin-domain audit rows, not the full log.
