# Zytuna Knowledge Club — Backup, Verification & Safe Rollback Runbook

## 1. Pre-Migration Backup (Mandatory)
Before executing migrations `18` through `22` on staging or production Supabase:
1. Run `docs/db/supabase-sql/00_read_only_preflight.sql` in the authorized Supabase SQL Editor and store the JSON/CSV snapshot (ledger balance sum, chit groups by commission_bp/status, unbalanced count = 0).
2. Trigger a Supabase project backup (Dashboard -> Database -> Backups) or take a logical `pg_dump --format=custom --no-owner --no-privileges` stored in encrypted access-controlled storage. Never commit backups or connection strings into git.
3. Verify the staging backup restores cleanly before touching production.

## 2. Migration Execution Order
Run each full file sequentially inside the **Supabase SQL Editor** (or authorized Supabase CLI) on **staging first**, verify, then run on production:
1. `18_upgrade_foundation.sql`
2. `19_people_roles_bulk.sql`
3. `20_finance_categories_transactions.sql`
4. `21_chit_upgrade_draws.sql`
5. `22_remaining_modules_bulk.sql`
6. `23_verify_all.sql` (read-only verification — confirm zero `anon` privileges, RLS enabled on all new tables, and 0 unbalanced ledger transactions).

## 3. Additive Rollback Policy
Never reset the database, disable RLS, rerun blanket grant block `07`, or drop historical tables/ledger rows during rollback.

### Frontend Rollback (Fastest, Zero Data Risk)
- In the existing Vercel dashboard (`https://vercel.com/zytuna-knowledge-club/~/deployments`), select the previous healthy deployment SHA (`edcfb48c0eb2763d9411564ed845e25daa401b16` prior to this upgrade) and click **Instant Rollback** / **Promote to Production**.
- Because migrations `18`–`22` keep existing RPC signatures (`chit_groups`, `transactions`, `record_money_event`, `settings_list`, `admin_dashboard`) backward-compatible and default `chit_commission_bp` cleanly, the previous frontend continues to operate on additive tables/columns.

### Database Function Rollback (Only if a new RPC has a defect)
- `bulk_operation_batches`, `chit_draw_links`, and `notification_campaigns` are strictly additive and safe to leave in place with zero grants to `anon`/`authenticated`.
- To disable a specific new RPC without dropping data:
  ```sql
  REVOKE EXECUTE ON FUNCTION public.<function_name>(<args>) FROM authenticated;
  ```
- To disable new chit draw links immediately without dropping the table:
  ```sql
  UPDATE public.chit_draw_links SET revoked_at = now() WHERE revoked_at IS NULL;
  ```

## 4. Production Smoke Checklist
After production SQL + Vercel release:
1. Sign in as Super Admin and verified Member accounts.
2. Verify all 16 `/super-admin/*` routes render without console or unhandled errors (`320px` mobile and desktop).
3. Verify `/transactions` category selector loads built-in + custom Finance categories cleanly, and `+ Add category` keeps form input values.
4. Create a new test chit group: verify zero commission (`0%`), automatic cycle/pot calculation, spin/manual/hybrid selection, draw wheel replay animation, and `/chit-draw/<token>` read-only privacy projection (no phone/email/notes exposed).
5. Run `SELECT public.reconcile_ledger();` and compare fund totals against the pre-migration snapshot from `00_read_only_preflight.sql`.
