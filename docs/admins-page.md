# Super Admin › Admins — implementation notes

Route: `/super-admin/admins` · PRD: “Dynamic Super Admin › Admins Page” v1.0 (13 Dec 2026)

The PRD was reconciled against the schema that is already installed by
`docs/db/supabase-sql/01`–`08`, not copied. This file records what was built,
where each requirement is enforced, and every deliberate deviation.

## 1. What runs where

| Layer | File | Role |
| --- | --- | --- |
| Schema + RPCs | `docs/db/supabase-sql/09_admins_dynamic.sql` | Tables, permission catalog, RLS, admin RPCs, last-Super-Admin trigger |
| Account creation | `docs/db/supabase-sql/10_admin_accounts.sql` | `admin_create_account()` writes the Auth user, profile and permissions in one transaction; retires the invitation RPCs |
| RPC contract | `src/lib/admins-repositories.ts` | Typed wrappers, page size, catalog helpers |
| Page | `src/components/admins-page.tsx` | KPIs, roster, search/filter/pagination, dialogs, activity panel |
| Routing | `src/components/finance-dashboard.tsx` | `DashboardModulePage` renders `AdminsPage` for `super-admin` + module `admins` |

Install order is in `docs/db/supabase-sql/README.md`: block `09` then `10`, and
`08` → `09` → `10` must be re-run in that order whenever `08` is re-run.

## 2. Requirement coverage

| ID | PRD requirement | Status | Where |
| --- | --- | --- | --- |
| F1 | Summary cards | Done | `admin_stats()` |
| F2 | Admins table (name, email, role, status, permissions, last sign-in, created) | Done | `admin_list()` + `last_sign_in_at` from `auth.users` |
| F3 | Search by name/email, status filter, server-side pagination 25/page | Done | `admin_list(p_search, p_status, p_limit, p_offset)`, `total_count` window column |
| F4 | Add an admin with permission checkboxes | **Done, no email** | `admin_create_account()` + “Add admin” dialog with a generated temporary password |
| F5 | Invited user verifies email and accepts | **Replaced** | Accounts are created confirmed and active; there is no acceptance step |
| F6 | Pending invitations with revoke/resend | **Removed** | Invitation RPCs are revoked in block 10; the tables stay for a future email flow |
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
| Only a Super Admin can read or change admins | `assert_super_admin()` inside every RPC; `42501` for anyone else. RLS also hides the three new tables plus `admin_create_account` |
| A Super Admin cannot suspend, remove or demote themselves | explicit self-checks in `admin_set_status`, `admin_remove`, `admin_set_permissions` |
| A Super Admin cannot be suspended or removed at all | `admin_set_status` / `admin_remove` refuse role `super_admin` |
| The last Super Admin survives | `protect_last_super_admin` trigger on `profiles` (delete and demote) |
| One account per email | `admin_create_account()` refuses an email that already exists in `auth.users` and points at “Promote member” |
| Suspended admins lose access immediately | `current_role_name()` returns `member` unless `profiles.status = 'active'`, so every existing RLS policy closes on the next request |
| New accounts are usable at once | email is inserted confirmed and the profile is `active`; no verification round-trip |
| Every action writes one audit row | each write RPC calls `write_audit(...)` exactly once |
| Direct table writes are impossible | RLS enabled with select-only policies; `insert`/`update`/`delete` revoked from `authenticated` |
| `anon` has nothing | block 8's default-deny plus explicit grants to `authenticated` only |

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

4. **Accounts are created, not invited.** You asked for “just add the account”, so
   block 10 inserts the `auth.users` row directly, inside a Super Admin-only
   security-definer function. This keeps the service-role key out of the browser
   and needs no deploy step. The cost is that the write uses GoTrue's storage
   directly rather than the Admin API; if a future GoTrue version rejects it, the
   function fails loudly and rolls back, and the Admin API path in
   `docs/edge-functions/optional-functions.md` is the fallback.

5. **The temporary password is shown once.** No email is sent, so the Super Admin
   shares it out of band. It is generated client-side (20 characters, no
   look-alikes) and can be regenerated before saving. There is no self-service
   password change in this app yet: reset it from Supabase → Authentication →
   Users, or remove the admin and add them again.

6. **The invitation flow is retired, not deleted.** Block 10 revokes
   `admin_invite`, `admin_revoke_invitation`, `admin_resend_invitation`,
   `admin_pending_invitations` and `accept_admin_invitation` so no unused write
   path stays reachable, but the `admin_invitations` table and its indexes remain
   for a future email flow.

7. **Expired invites are gone with the flow.** There is no pending state to show:
   a new account is `active` from the moment it is created, and suspending is the
   only way to close access.

8. **The UI gate is convenience; the database is the gate.** `DashboardModulePage`
   renders the page for the `super-admin` route only, but a signed-in member who
   opens the URL anyway still gets `42501` and the page shows a
   permission-denied state instead of data.

## 5. Manual acceptance test

Run block `09` then block `10` after `08`, create the first Super Admin (§ README
“First Super Admin”), then:

1. **Non-Super-Admin is refused.** Sign in as an `admin` (with any permissions)
   and open `/super-admin/admins`, or run `select * from public.admin_list();`
   in the SQL editor → `42501`. `admin_create_account()` must also refuse with
   `42501`.
2. **Add an admin.** Press “Add admin”, enter `someone@example.com`, a name, keep
   the generated password and select only `members.view` + `reports.view`.
   The dialog then shows the password once with a copy button. Signing in as that
   email with that password works immediately, and
   `select * from public.admin_permissions where user_id = auth.uid()` returns
   exactly two rows. The profile is `admin` / `active`, `email_confirmed_at` is set.
3. **Add the same email twice.** The second attempt fails with
   “An account already exists … Use "Promote member" instead.” and no duplicate
   Auth user is created.
4. **Suspend blocks immediately.** Suspend the new admin with a reason. Their next
   request in the app fails every money read; `select public.current_role_name()`
   returns `member` for them. Reactivate → access returns.
5. **Self-protection.** As the Super Admin, try to suspend or remove yourself and
   try to demote the last Super Admin → clear errors, no rows change.
6. **Audit.** After steps 2–5,
   `select action, actor_id, entity_type, created_at from public.audit_logs where action like 'admin.%' order by created_at desc;`
   shows one row per action (`admin.create_account`, `admin.set_status`,
   `admin.set_permissions`, `admin.grant`, `admin.remove`).
7. **Nothing hard-coded.** Rename a profile or change a permission in SQL; press
   Refresh and the table/cards follow.

## 6. Deferred, and why

- **Realtime (F12):** would need a publication plus client subscription and
  re-render rules for three tables. Low value next to a Refresh button and
  post-mutation invalidation; revisit after the page has real traffic.
- **CSV export (F13):** exporting only the visible page would be misleading, and
  a full export needs a separate streaming RPC. Deferred rather than shipped wrong.
- **Email delivery (not needed):** accounts are created with a temporary password,
  so nothing has to be sent. The Admin API alternative is documented in
  `docs/edge-functions/optional-functions.md`.
- **Group / chapter scoping** (PRD open question 3): needs a `scope` column and a
  change to `admin_list`, `has_permission` and each domain table's policy. Not
  worth guessing at without the real org structure.

## 7. Known limits

- Search uses `ilike '%term%'`, so it is a sequential scan. At the PRD's 1,000-admin
  ceiling that is still sub-50 ms on Supabase; add `pg_trgm` indexes only if the
  roster grows by an order of magnitude.
- `admin_list` includes role `reviewer` rows (they are staff, not members). Counts
  in `admin_stats` treat `admin` and `reviewer` as admins and report Super Admins
  separately.
- Suspending a profile does not disable the Supabase Auth user, so the password
  still works; the person just gets `member`-level access to everything.
- There is no self-service password change. A forgotten temporary password is
  reset from Supabase → Authentication → Users, or by removing and re-adding the
  admin. Adding a “set password” RPC is the natural next step.
- The temporary password is shown once in the dialog and is never stored in the
  app; if the Super Admin closes the dialog too early, reset it from the dashboard.
- The activity panel shows the last 8 admin-domain audit rows, not the full log.
- Deleting the Auth user (`delete from auth.users where …`) cascades to
  `profiles` and `admin_permissions`, and the last-Super-Admin trigger still
  protects the final Super Admin row.
