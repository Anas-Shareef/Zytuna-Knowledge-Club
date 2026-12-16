# Phase 00 — Complete System Audit & Baseline Inventory (v2 Upgrade)

**Date:** 2026-12-16  
**Baseline Git Commit SHA:** `edcfb48c0eb2763d9411564ed845e25daa401b16` (`main`)  
**Scope:** Full read-only inventory of routes, UI dialogs, RPCs, SQL blocks (`01`–`17`), permission catalog, and exact root-cause findings for reported chit/finance defects.

---

## 1. Baseline Quality Gate Results (Observed)

| Check | Command | Outcome | Notes |
| --- | --- | --- | --- |
| Typecheck | `npx tsc --noEmit` | **PASS** (exit 0) | Clean TypeScript compilation |
| Unit Tests | `npm run test` | **PASS** (7 files, 84/84 tests) | Vitest 4.1.12 |
| Lint | `npm run lint` | **PASS** (exit 0) | ESLint clean |
| Build | `npm run build` | **BLOCKED (sandbox ACL)** | `EPERM` removing pre-existing `.vercel/output/static/assets/index-CTvMryqu.js` |
| Remote Git / Live DB | `git ls-remote`, Supabase SQL | **OFFLINE / NOT CONFIGURED** | No `.env.local`; sandbox blocks outbound network and `.git/refs/heads` writes |

---

## 2. Inventory of All 16 Super Admin Routes & Current Gaps

All 16 routes share `src/routes/super-admin.tsx` + `src/routes/super-admin/$module.tsx` (plus `/superadmin/*` redirects and `/super-admin/zythuna` → `/super-admin/zytuna` redirect) rendered via `DashboardModulePage` (`src/components/finance-dashboard.tsx`).

| # | Route | Component (`src/components/...`) | Current RPCs / Queries | Precise Delta Required |
| --- | --- | --- | --- | --- |
| 1 | `/super-admin` | `SuperAdminRedesign` (`super-admin-dashboard.tsx`) | `super_admin_overview`, `transactions`, `approvals` | Add dashboard period/fund preference panel, reconciled-pool status, quick drill-downs |
| 2 | `/super-admin/analytics` | `AnalyticsPage` (`system-pages.tsx`) | `analytics_overview` | Add saved analytics view management (edit/delete) and richer CSV export; keep metrics read-only |
| 3 | `/super-admin/members` | `MembersPage` (`members-page.tsx`) | `member_stats`, `member_list`, `member_review`, `member_set_status`, `member_update_notes`, `member_detail_bundle`, `member_import_batch` | Migrate 3 centered dialogs (`rejectTarget`, `statusAction`, `importOpen`) to `SidePanel`; add non-financial edit, activate/inactivate, archive/restore (blocked on obligations/balances, disables linked profile), safe unused hard-delete with typed confirmation, bulk edit/archive/restore/remind/export with preflight |
| 4 | `/super-admin/admins` | `AdminsPage` (`admins-page.tsx`) | `admin_list`, `admin_stats`, `admin_permission_catalog`, `admin_recent_activity`, `admin_member_candidates`, `admin_create_account`, `admin_grant`, `admin_set_permissions`, `admin_set_status`, `admin_remove`, `admin_apply_template` | Migrate `Dialog` (`AddAdminDialog`, `PermissionsDialog`, `ConfirmAdminAction`, `PromoteMemberDialog`) to `SidePanel`; add edit non-privileged fields, password reset, revoke sessions, template assignment with permission diff preview, bulk suspend/reactivate/remove/apply-template with self & last-super-admin concurrency protection |
| 5 | `/super-admin/roles` | `RolesPage` (`roles-page.tsx`) | `roles_overview`, `role_set_permissions` | Add custom role templates CRUD (create/edit/clone/archive/bulk-archive), usage counts, permission diff, assign template to admins; keep `profiles.role` fixed to `super_admin`/`admin`/`reviewer`/`member` |
| 6 | `/super-admin/chit` | `LiveMoneyModulePage("chit")` + `ChitGroupDetailPanel` + `CreateChitGroupDialog` | `kpi_chit`, `chit_groups`, `chit_group_detail`, `chit_create_group`, `chit_enroll_member`, `chit_schedule_cycles`, `chit_generate_cycle_dues`, `chit_record_installment`, `chit_eligible_members`, `chit_run_spin`, `chit_confirm_draw`, `chit_redraw`, `chit_select_receiver_manual`, `chit_settle_cycle` | Remove commission/auction for new groups; 4-section `SidePanel` creation with auto-calc; tabbed workspace (`Overview`, `Members`, `Cycles & Collections`, `Draw`, `Payouts`, `History`); hybrid selection; provisional manual selection + shared confirmation; zero-eligible diagnostics; redraw wheel animation; shareable revocable `/chit-draw/$token` viewer; payout lifecycle separated from confirmation & settlement; bulk enroll/remove/archive/reminders |
| 7 | `/super-admin/emergency` | `LiveMoneyModulePage("emergency")` | `kpi_emergency`, `emergency_requests`, `emergency_decide`, `emergency_disburse` | Add eligibility/proof detail side panel, draft/cancel requests, bulk cancel/remind/export |
| 8 | `/super-admin/zytuna` | `LiveMoneyModulePage("zythuna")` | `kpi_zythuna`, `zf_contributions`, `zf_preview_distribution`, `zf_run_distribution` | Keep `zythuna` internal permission/module key; add contribution/distribution detail side panel, cancel pending/draft, bulk reminders/export |
| 9 | `/super-admin/wallets` | `LiveMoneyModulePage("wallets")` | `kpi_wallets`, `wallet_accounts`, `wallet_toggle_freeze`, `adjust_wallet_balance`, `wallet_statement` | Migrate `adjustTarget` centered modal to `SidePanel`; add wallet statement detail side panel; add bulk freeze/unfreeze with mandatory reason & export (no bulk debit/credit) |
| 10 | `/super-admin/transactions` | `LiveMoneyModulePage("transactions")` | `kpi_transactions`, `transaction_meta`, `record_money_event`, `reclassify_transaction`, `void_transaction`, `bulk_transaction_action`, `saved_views` | Migrate `TransactionEntryDialog`, `reclassifyTarget`, `voiding` to `SidePanel`; add `ManageCategoriesPanel` & inline `+ Add category` keeping draft state; add `TransactionDetailPanel` (legs, receipt, attachments); safe cancel pending; bulk tag/note/cancel-pending/reject/export |
| 11 | `/super-admin/approvals` | `LiveMoneyModulePage("approvals")` | `kpi_approvals`, `approval_queue`, `approve_money_event`, `reject_money_event`, `approve_member`, `reject_member` | Add approval detail/proof `SidePanel` (requester vs approver, threshold, actual payout state); bulk reject with per-request validation + reason; bulk approve OFF by default |
| 12 | `/super-admin/reports` | `ReportsPage` (`system-pages.tsx`) | `reports_catalog`, `run_report`, `reconcile_ledger`, `reconciliation_runs` | Add fund/module filter, saved report definitions (create/edit/archive), bulk export CSV/print; keep source records read-only |
| 13 | `/super-admin/expenses` | `LiveMoneyModulePage("expenses")` | `kpi_expenses`, `expenses`, `expense_budget_overview`, `expense_decide`, `expense_pay` | Add create/edit draft expense `SidePanel`, submit draft, cancel submitted, voucher view, bulk edit/delete unsubmitted drafts, bulk cancel submitted, export |
| 14 | `/super-admin/audit` | `AuditLogPage` (`system-pages.tsx`) | `audit_log_list` | Migrate detail drawer to shared `SidePanel`; add actor & correlation/batch ID filters and bulk export; remain strictly append-only |
| 15 | `/super-admin/notifications` | `NotificationsPage` (`system-pages.tsx`) | `notifications_inbox`, `notification_mark_read`, `notification_broadcast`, `notification_templates` | Add compose/draft/schedule `SidePanel`, template preview, retry/delivery status, bulk edit/delete unsent drafts, cancel scheduled, mark read, export; sent history immutable |
| 16 | `/super-admin/settings` | `SettingsPage` (`system-pages.tsx`) | `settings_list`, `settings_update` | Organize into 9 tabs (`general`, `membership`, `finance`, `chit`, `payment`, `approval`, `receipt`, `notifications`, `security`), add version/effective date & reset-to-defaults panel |

---

## 3. Centered Application Modals Found (Target for Stage 1 Migration)

| File | Component / State | Line(s) |
| --- | --- | --- |
| `src/components/admins-page.tsx` | `Dialog` (`AddAdminDialog`, `PermissionsDialog`, `ConfirmAdminAction`, `PromoteMemberDialog`) | `101–151` |
| `src/components/chit-spin-panel.tsx` | `CreateChitGroupDialog` | `133–249` |
| `src/components/live-money-pages.tsx` | `TransactionEntryDialog`, `reclassifyTarget`, `adjustTarget`, `voiding` | `286–422`, `727–762`, `957–989`, `1552–1580` |
| `src/components/members-page.tsx` | `rejectTarget`, `statusAction`, `importOpen` (`drawerMember` already right-side) | `863–1009` |
| `src/components/member-portal.tsx` | `PayChitDialog` | `187–273` |

*(Exemptions per UI-002: `src/components/supabase-session-gate.tsx` full-screen `alertdialog` session-switch notice and `drawFullscreen` full-screen draw meeting mode.)*

---

## 4. Exact Root-Cause Findings for Reported Chit & Finance Issues

1. **Spin / Redraw Failures & "Provisional Receiver alongside 0 Eligible Members":**
   - **Zero-eligible discrepancy:** In `13_chit_schedule_draws_push.sql`, `chit_eligible_members(p_cycle_id)` checks `not cm.is_prized and (not g.require_paid_up or coalesce(u.unpaid,0) = 0)` where `u.unpaid` counts `chit_installments` with `status in ('pending','overdue')` for `cycle_no <= current`. If a spin ran *before* `chit_generate_cycle_dues` was clicked (`u.unpaid = 0`), a provisional draw (`status = 'drawn'`) was created; generating dues afterward sets all installments to `pending`, dropping live eligibility to **0** while the provisional `active_draw` remains open. Similarly, if an installment payment is rejected/reversed or all enrolled members already won (`is_prized = true`), eligibility becomes 0.
   - **Idempotency lookup bug (`chit_run_spin`, line 501):** `select * into v_prev from public.chit_draws where idempotency_key = p_idempotency_key` does not scope by `cycle_id` or `drawn_by`, does not exclude `voided` draws, and omits `winner_name` and `ticket_no` from the replay JSON payload.
   - **Method lock (`chit_run_spin`, line 508):** Rejects any group where `receiver_method <> 'spin'`, blocking `'hybrid'`.
   - **Redraw UX & search_path (`chit_redraw` & `chit-spin-panel.tsx`):** `chit_redraw` calls `chit_spin_internal` (requires `max_redraws` headroom); frontend `redrawMutation` never triggers the wheel spin animation.
   - **Permission mismatch on confirmation (`chit_confirm_draw`, line 520 vs `chit_declare_winner`, line 377):** `chit_confirm_draw` checks `chit.draw`, but delegates to `chit_declare_winner` which requires `chit.approve`.
   - **Manual selection skips provisional state & allows unsafe overrides (`chit_select_receiver_manual`, lines 565–573):** Immediately inserts `status = 'confirmed'` and calls `chit_declare_winner` instead of creating a provisional `'drawn'` row for shared confirmation, and permits `p_override = true` even when `cm.is_prized = true` (already received a pot).
   - **Premature cycle settlement (`chit_settle_cycle`, `05_rls_reads_domain_actions.sql` lines 243–253):** Marks `chit_cycles.status = 'settled'` and `chit_groups.status = 'completed'` immediately when creating a *pending* `CHIT_PRIZE_PAYOUT` transaction, without waiting for approval or verifying cycle collection parity.
2. **Commission Input & Default 500 bp:** `chit_create_group` defaults `p_commission_bp = 500`, and `CreateChitGroupDialog` renders a `Commission (%)` input defaulted to `5%` plus an `auction` option.
3. **Finance Categories Gap:** `transaction_categories` lacks `custom_finance` and `description` columns; no UI exists to stage/manage custom Finance categories or add one inline without losing the money-event form draft.

---

## 5. Migration Plan (`docs/db/supabase-sql/`)

Following `AGENTS.md` (do not edit `supabase/migrations/` or `drizzle/`) and `docs/db/supabase-sql/README.md`, all database upgrades will be delivered as idempotent, forward-only numbered SQL files:
- `00_read_only_preflight.sql` — Read-only metadata & invariant check
- `18_upgrade_foundation.sql` — Integrated starter: zero-commission trigger guard, `chit_cycles.scheduled_draw_at`, custom Finance categories schema + staged create/bulk deactivate with shared lock discipline
- `19_people_roles_bulk.sql` — Expanded `permission_catalog`, custom role templates CRUD, member edit/archive/restore/safe-delete + bulk preflight/execute, admin edit/password-reset/session-revoke + bulk with concurrent last-super-admin protection
- `20_finance_categories_transactions.sql` — Full custom category lifecycle, shared advisory locks in money engine (`record_money_event`, `approve_money_event`, `reject_money_event`, `void_transaction`), `cancel_pending_transaction`, `transaction_detail`, upgraded `bulk_transaction_action`
- `21_chit_upgrade_draws.sql` — Zero-commission `chit_create_group`, `hybrid` method, group edit/activate/archive/member-remove/bulk, fixed `chit_run_spin` / `chit_redraw` / provisional `chit_select_receiver_manual` / hardened `chit_confirm_draw` / separate `chit_request_payout` & settlement on approval, `chit_draw_links` & sanitized `chit_public_draw_view`
- `22_remaining_modules_bulk.sql` — Drafts/cancellations/bulk actions for Emergency, Zytuna, Wallets, Approvals, Expenses, Notifications, Reports saved definitions, and Settings metadata
- `23_verify_all.sql` — Non-destructive post-migration verification queries
